#include "cloud_sync.h"
#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <stdarg.h>

static const char *kFirmwareVersion = "2.1.0";

// Field-by-field compare (memcmp would also compare padding and bytes after the label's NUL).
static bool sameAlarm(const Alarm &a, const Alarm &b) {
  return a.used == b.used && a.enabled == b.enabled && a.pending == b.pending &&
         a.hour == b.hour &&
         a.minute == b.minute && a.dayMask == b.dayMask && a.durationSec == b.durationSec &&
         a.chime == b.chime && strncmp(a.label, b.label, ALARM_LABEL_MAX_LEN) == 0 &&
         strncmp(a.editedBy, b.editedBy, sizeof(a.editedBy)) == 0;
}

void CloudSync::begin(AlarmManager *alarms, TimeManager *time, LabName *labName,
                      BuzzerManager *buzzers, DisplayManager *display, WifiLink *network) {
  alarms_ = alarms;
  time_ = time;
  labName_ = labName;
  buzzers_ = buzzers;
  display_ = display;
  network_ = network;
  mutex_ = xSemaphoreCreateMutex();

  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  // Keys renamed from the two-lab firmware's (64-bit mask over both labs, lab-aware schedule
  // revision), and the revision from before holidays ("cloudrev1"): drop those so the first
  // sync re-uploads/re-downloads cleanly.
  for (const char *old : {"clouddirty", "cloudrev", "cloudseed", "cloudrev1"}) {
    if (prefs.isKey(old)) prefs.remove(old);
  }
  dirty_ = prefs.getULong("cloudmask", 0);
  rev_ = prefs.getLong64("cloudrev2", 0);
  settingsRev_ = prefs.getLong64("cloudsetrev", 0);
  // First boot with cloud sync: upload the alarms already on the clock (set up with the
  // buttons or older firmware) instead of letting the empty cloud schedule erase them.
  if (!prefs.getBool("cloudseed1", false)) {
    for (uint8_t i = 0; i < MAX_ALARMS; i++) {
      if (alarms_->getAlarm(i).used) dirty_ |= (1UL << i);
    }
    prefs.putULong("cloudmask", dirty_);
    prefs.putBool("cloudseed1", true);
  }
  prefs.end();

  // HTTPS (mbedTLS) needs a deep stack for the handshake.
  xTaskCreatePinnedToCore(taskEntry, "CloudTask", 12288, this, 1, nullptr, 0);
}

void CloudSync::taskEntry(void *self) { static_cast<CloudSync *>(self)->run(); }

uint32_t CloudSync::utcNow() const {
  DateTime now = time_->now();
  if (!time_->isTimeValid()) return 0;
  return now.unixtime() - (int32_t)time_->timezoneOffsetMinutes() * 60;
}

int32_t CloudSync::secondsSinceSync() const {
  if (!everOk_) return -1;
  return (int32_t)((millis() - lastOkMs_) / 1000);
}

void CloudSync::addEvent(const char *user, const char *fmt, ...) {
  Event e;
  e.utc = utcNow();
  strlcpy(e.user, user, sizeof(e.user));
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(e.action, sizeof(e.action), fmt, ap);
  va_end(ap);

  xSemaphoreTake(mutex_, portMAX_DELAY);
  e.id = nextEventId_++;
  uint8_t idx = (evHead_ + evCount_) % CLOUD_EVENT_QUEUE_LEN;
  if (evCount_ == CLOUD_EVENT_QUEUE_LEN) evHead_ = (evHead_ + 1) % CLOUD_EVENT_QUEUE_LEN;
  else evCount_++;
  events_[idx] = e;
  syncSoon_ = true;
  xSemaphoreGive(mutex_);
}

void CloudSync::notePanelAlarmEdit(uint8_t index) {
  if (index >= MAX_ALARMS) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_ |= (1UL << index);
  editSeq_[index]++;
  syncSoon_ = true;
  xSemaphoreGive(mutex_);
  persistDirty();
}

void CloudSync::persistDirty() {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  uint32_t d = dirty_;
  xSemaphoreGive(mutex_);
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  prefs.putULong("cloudmask", d);
  prefs.end();
}

void CloudSync::run() {
  unsigned long lastAttemptMs = 0;
  bool attempted = false;
  for (;;) {
    network_->loop();

    if (!network_->isConnected()) {
      state_ = CLOUD_NO_WIFI;
    } else {
      if (state_ == CLOUD_NO_WIFI) state_ = CLOUD_CONNECTING;
      unsigned long now = millis();
      // A queued change goes out after a short pause (so several quick panel edits share
      // one request), and errors back off to the normal interval.
      bool due = !attempted || now - lastAttemptMs >= CLOUD_SYNC_INTERVAL_MS ||
                 (syncSoon_ && state_ != CLOUD_ERROR && now - lastAttemptMs >= 2000);
      if (due) {
        attempted = true;
        lastAttemptMs = now;
        syncSoon_ = false;
        syncOnce();
      }
    }
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

bool CloudSync::syncOnce() {
  // ---- Snapshot what to upload ----
  uint32_t dirtySnap;
  uint8_t seqSnap[MAX_ALARMS];
  uint32_t lastEventId = 0;
  JsonDocument req;
  req["p_device_id"] = CHRONOS_DEVICE_ID;
  req["p_key"] = CHRONOS_DEVICE_KEY;
  req["p_rev"] = rev_;

  JsonArray evs = req["p_events"].to<JsonArray>();
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirtySnap = dirty_;
  memcpy(seqSnap, editSeq_, sizeof(seqSnap));
  for (uint8_t i = 0; i < evCount_; i++) {
    const Event &e = events_[(evHead_ + i) % CLOUD_EVENT_QUEUE_LEN];
    JsonObject o = evs.add<JsonObject>();
    o["t"] = e.utc;
    o["u"] = e.user;
    o["a"] = e.action;
    lastEventId = e.id;
  }
  xSemaphoreGive(mutex_);

  JsonArray alarmsOut = req["p_alarms"].to<JsonArray>();
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    if (!(dirtySnap & (1UL << i))) continue;
    Alarm a = alarms_->getAlarm(i);
    JsonObject o = alarmsOut.add<JsonObject>();
    o["s"] = i + 1;
    o["u"] = a.used;
    if (!a.used) continue;
    // Editing a slot makes it ALARM_WAITING, so this one was only switched on/off: tell the
    // cloud, or the change waiting there would be replaced by this approved version.
    if (a.pending == ALARM_CHANGE_WAITING) o["t"] = true;
    a.label[ALARM_LABEL_MAX_LEN - 1] = '\0';
    // Match the database's rules so one odd panel value can't block every later sync.
    o["e"] = a.enabled && (a.dayMask & DAYMASK_DAILY) != 0;
    o["h"] = a.hour % 24;
    o["m"] = a.minute % 60;
    o["d"] = a.dayMask & DAYMASK_DAILY;
    o["dur"] = a.durationSec;
    o["c"] = a.chime < CHIME_STYLE_COUNT ? (uint8_t)a.chime : 0;
    o["lb"] = a.label[0] ? a.label : "ALARM";
  }

  // ---- Status shown in the app's Device screen ----
  {
    JsonObject st = req["p_status"].to<JsonObject>();
    DateTime now = time_->now();
    char buf[24], ssid[33], ip[16];
    if (!time_->isTimeValid()) strlcpy(buf, "Not set", sizeof(buf));
    else snprintf(buf, sizeof(buf), "%04u-%02u-%02u %02u:%02u:%02u", now.year(), now.month(), now.day(),
             now.hour(), now.minute(), now.second());
    network_->ssid(ssid, sizeof(ssid));
    network_->ipString(ip, sizeof(ip));
    bool locked = time_->isGpsLocked();
    st["time"] = buf;
    st["source"] = time_->sourceName();
    st["gps"] = locked ? "LOCKED" : (time_->isGpsReceivingData() ? "NO FIX" : "NO DATA");
    st["sats"] = time_->satelliteCount();
    st["rtc"] = time_->isRtcPresent();
    st["brightness"] = display_->getBrightness();
    st["volume"] = buzzers_->volume();
    st["tz"] = time_->timezoneOffsetMinutes();
    st["h12"] = time_->use12HourFormat();
    st["ssid"] = ssid;
    st["ip"] = ip;
    st["rssi"] = network_->rssi();
    st["fw"] = kFirmwareVersion;
    st["uptime"] = (uint32_t)(millis() / 1000);
    st["heap"] = ESP.getFreeHeap();
  }

  String body;
  serializeJson(req, body);
  req.clear();

  // ---- One HTTPS call ----
  WiFiClientSecure tls;
#ifdef SUPABASE_ROOT_CA
  tls.setCACert(SUPABASE_ROOT_CA);
#else
  // Without root_ca.h traffic is encrypted but the server certificate isn't verified.
  tls.setInsecure();
#endif
  HTTPClient http;
  http.setTimeout(10000);
  http.setConnectTimeout(8000);
  if (!http.begin(tls, String(SUPABASE_URL) + "/rest/v1/rpc/device_sync")) {
    state_ = CLOUD_ERROR;
    return false;
  }
  http.addHeader("Content-Type", "application/json");
  http.addHeader("apikey", SUPABASE_ANON_KEY);
  http.addHeader("Authorization", String("Bearer ") + SUPABASE_ANON_KEY);
  const unsigned long sentMs = millis();
  int code = http.POST(body);
  const unsigned long repliedMs = millis();
  body = String(); // free before the response arrives
  String resp = code > 0 ? http.getString() : String();
  http.end();

  if (code != 200) {
    Serial.printf("[Cloud] Sync failed: HTTP %d %s\n", code,
                  code > 0 ? resp.substring(0, 160).c_str() : http.errorToString(code).c_str());
    if (code == 401 || code == 403) {
      state_ = CLOUD_AUTH_ERROR;
    } else {
      state_ = CLOUD_ERROR;
      // The server answered but refused the data itself (4xx) several times in a row: drop the
      // pending uploads rather than retrying them forever and never getting schedule updates.
      if (code >= 400 && code < 500 && ++rejectedInARow_ >= 3) {
        Serial.println("[Cloud] Dropping rejected panel edits/events");
        xSemaphoreTake(mutex_, portMAX_DELAY);
        dirty_ = 0;
        evHead_ = evCount_ = 0;
        xSemaphoreGive(mutex_);
        persistDirty();
        rejectedInARow_ = 0;
      }
    }
    return false;
  }
  rejectedInARow_ = 0;

  JsonDocument doc;
  DeserializationError err = deserializeJson(doc, resp);
  resp = String();
  if (err) {
    Serial.printf("[Cloud] Bad response: %s\n", err.c_str());
    state_ = CLOUD_ERROR;
    return false;
  }

  // ---- Time: as good as the reply was quick, so a slow one is skipped ----
  int64_t serverMs = doc["now"] | (int64_t)0;
  if (serverMs > 0 && repliedMs - sentMs < 8000) time_->setFromNetwork(serverMs, repliedMs);

  // ---- Upload accepted: drop what was sent (unless edited again meanwhile) ----
  xSemaphoreTake(mutex_, portMAX_DELAY);
  while (evCount_ && events_[evHead_].id <= lastEventId) {
    evHead_ = (evHead_ + 1) % CLOUD_EVENT_QUEUE_LEN;
    evCount_--;
  }
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    if ((dirtySnap & (1UL << i)) && editSeq_[i] == seqSnap[i]) dirty_ &= ~(1UL << i);
  }
  uint32_t stillDirty = dirty_;
  xSemaphoreGive(mutex_);
  if (dirtySnap) persistDirty();

  // ---- Schedule (sent only when it changed) ----
  JsonArrayConst cloudAlarms = doc["alarms"].as<JsonArrayConst>();
  if (!cloudAlarms.isNull()) {
    Alarm want[MAX_ALARMS];
    for (uint8_t i = 0; i < MAX_ALARMS; i++) {
      want[i].used = false;
      want[i].enabled = false;
    }
    for (JsonObjectConst o : cloudAlarms) {
      int slot = o["s"] | 0;
      if (slot < 1 || slot > MAX_ALARMS) continue;
      int idx = slot - 1;
      Alarm &a = want[idx];
      a.used = true;
      a.enabled = o["e"] | false;
      a.pending = !(o["ap"] | true) ? ALARM_WAITING
                  : (o["chg"] | false) ? ALARM_CHANGE_WAITING : ALARM_APPROVED;
      a.hour = o["h"] | 0;
      a.minute = o["m"] | 0;
      a.dayMask = o["d"] | 0;
      a.durationSec = o["dur"] | 10;
      uint8_t c = o["c"] | 2;
      a.chime = (ChimeStyle)(c < CHIME_STYLE_COUNT ? c : 2);
      strlcpy(a.label, o["lb"] | "ALARM", sizeof(a.label));
      strlcpy(a.editedBy, o["by"] | "", sizeof(a.editedBy));
    }
    uint8_t changed = 0;
    for (uint8_t i = 0; i < MAX_ALARMS; i++) {
      if (stillDirty & (1UL << i)) continue; // a newer panel edit is still waiting to upload
      if (!sameAlarm(alarms_->getAlarm(i), want[i]) || alarms_->hasKeptVersion(i)) {
        alarms_->saveAlarm(i, want[i]);
        changed++;
      }
    }
    HolidayRange hol[MAX_HOLIDAYS];
    uint8_t holCount = 0;
    for (JsonArrayConst r : doc["hol"].as<JsonArrayConst>()) {
      if (holCount >= MAX_HOLIDAYS) break;
      hol[holCount++] = {r[0] | 0UL, r[1] | 0UL};
    }
    alarms_->setQuiet(doc["paused"] | false, hol, holCount);

    const char *name = doc["lab"] | "";
    char cur[LAB_NAME_MAX_LEN + 1];
    labName_->get(cur, sizeof(cur));
    if (name[0] && strcmp(cur, name) != 0) labName_->set(name);
    rev_ = doc["rev"] | (int64_t)0;
    Preferences prefs;
    prefs.begin(NVS_NAMESPACE, false);
    prefs.putLong64("cloudrev2", rev_);
    prefs.end();
    Serial.printf("[Cloud] Schedule rev %lld applied (%u slot(s) changed)\n", (long long)rev_,
                  changed);
  }

  // ---- Device settings (applied only when an admin changed them in the app) ----
  JsonObjectConst set = doc["settings"].as<JsonObjectConst>();
  int64_t setRev = set["rev"] | (int64_t)0;
  if (!set.isNull() && setRev != settingsRev_) {
    int tz = set["tz"] | (int)time_->timezoneOffsetMinutes();
    if (tz != time_->timezoneOffsetMinutes()) time_->setTimezoneOffsetMinutes(tz);
    bool h12 = set["h12"] | time_->use12HourFormat();
    if (h12 != time_->use12HourFormat()) time_->setUse12HourFormat(h12);
    int br = set["br"] | (int)display_->getBrightness();
    if (br >= 1 && br <= 255 && br != display_->getBrightness()) display_->requestBrightness(br);
    int vol = set["vol"] | (int)buzzers_->volume();
    if (vol >= 0 && vol <= 100 && vol != buzzers_->volume()) buzzers_->setVolume(vol);
    settingsRev_ = setRev;
    Preferences prefs;
    prefs.begin(NVS_NAMESPACE, false);
    prefs.putLong64("cloudsetrev", settingsRev_);
    prefs.end();
    Serial.println("[Cloud] Device settings applied");
  }

  // ---- Commands ----
  for (JsonObjectConst c : doc["cmds"].as<JsonArrayConst>()) {
    const char *cmd = c["c"] | "";
    JsonObjectConst args = c["a"].as<JsonObjectConst>();
    if (strcmp(cmd, "beep") == 0) {
      buzzers_->requestTestBeep();
    } else if (strcmp(cmd, "wifisetup") == 0) {
      network_->requestSetup();
    } else if (strcmp(cmd, "settime") == 0) {
      int y = args["y"] | 0, mo = args["mo"] | 0, d = args["d"] | 0;
      int h = args["h"] | -1, mi = args["mi"] | -1, s = args["s"] | 0;
      if (y >= 2024 && y <= 2099 && mo >= 1 && mo <= 12 && d >= 1 && d <= 31 && h >= 0 &&
          h <= 23 && mi >= 0 && mi <= 59 && s >= 0 && s <= 59) {
        time_->setManualDateTime(DateTime(y, mo, d, h, mi, s));
        Serial.printf("[Cloud] Clock set to %04d-%02d-%02d %02d:%02d:%02d\n", y, mo, d, h, mi, s);
      }
    }
  }

  state_ = CLOUD_OK;
  lastOkMs_ = millis();
  everOk_ = true;
  return true;
}
