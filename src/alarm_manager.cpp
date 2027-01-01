#include "alarm_manager.h"

// Alarms are stored under "a0_<index>": the key format of the two-lab firmware's Comlab 1,
// so alarms set up before the change load unchanged.
static void alarmKey(uint8_t index, char *key, size_t keyLen) {
  snprintf(key, keyLen, "a0_%u", index);
}

// The approved version that keeps ringing while a panel edit waits (see savePanelAlarm()).
static void keptKey(uint8_t index, char *key, size_t keyLen) {
  snprintf(key, keyLen, "k0_%u", index);
}

// Older firmware stored 10 slots per lab under flat keys "al<lab*10+slot>"; Comlab 1's were
// al0..al9.
#define LEGACY_ALARMS 10

// Alarm layout saved by firmware before the app (no used/editedBy fields). A slot saved in
// this layout migrates as used if it was switched on.
struct AlarmV1 {
  bool enabled;
  uint8_t target;
  uint8_t hour;
  uint8_t minute;
  uint8_t dayMask;
  uint16_t durationSec;
  ChimeStyle chime;
  char label[ALARM_LABEL_MAX_LEN];
};

// Reads a saved alarm in either layout. Returns false if the key is missing or unreadable.
static bool readStoredAlarm(Preferences &prefs, const char *key, Alarm &out) {
  if (!prefs.isKey(key)) return false;
  size_t len = prefs.getBytesLength(key);
  if (len == sizeof(Alarm)) {
    if (prefs.getBytes(key, &out, sizeof(Alarm)) != sizeof(Alarm)) return false;
    if (out.pending > ALARM_CHANGE_WAITING) out.pending = ALARM_APPROVED;
    return true;
  }
  if (len == sizeof(AlarmV1)) {
    AlarmV1 v;
    if (prefs.getBytes(key, &v, sizeof(v)) != sizeof(v)) return false;
    out = Alarm();
    out.enabled = v.enabled;
    out.hour = v.hour;
    out.minute = v.minute;
    out.dayMask = v.dayMask;
    out.durationSec = v.durationSec;
    out.chime = v.chime;
    memcpy(out.label, v.label, sizeof(out.label));
    out.label[ALARM_LABEL_MAX_LEN - 1] = '\0';
    out.used = v.enabled; // an old switched-off slot is treated as free
    strlcpy(out.editedBy, "panel", sizeof(out.editedBy));
    return true;
  }
  return false;
}

void AlarmManager::begin() {
  mutex_ = xSemaphoreCreateMutex();
  for (auto &m : lastFiredMinuteToken_) m = UINT32_MAX;

  // Opened read-write (not read-only) so a fresh board's nonexistent namespace is silently
  // created instead of logging an error on every first boot.
  prefs_.begin(NVS_NAMESPACE, false);
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    char key[16];
    alarmKey(i, key, sizeof(key));
    Alarm a;
    bool loaded = readStoredAlarm(prefs_, key, a);
    if (loaded) {
      // Re-save a migrated (older-layout) alarm in the current layout.
      if (prefs_.getBytesLength(key) != sizeof(Alarm)) prefs_.putBytes(key, &a, sizeof(Alarm));
      alarms_[i] = a;
    }
    // One-time migration: move an alarm saved by much older firmware to its new key.
    if (!loaded && i < LEGACY_ALARMS) {
      char legacyKey[16];
      snprintf(legacyKey, sizeof(legacyKey), "al%u", i);
      if (readStoredAlarm(prefs_, legacyKey, a)) {
        alarms_[i] = a;
        loaded = true;
        prefs_.putBytes(key, &a, sizeof(Alarm));
        prefs_.remove(legacyKey);
      }
    }
    if (!loaded) {
      alarms_[i] = Alarm();
      alarms_[i].used = false;
    }

    keptKey(i, key, sizeof(key));
    Alarm kept;
    if (readStoredAlarm(prefs_, key, kept)) kept_[i] = kept;

    // Drop Comlab 2's alarms left over from the two-lab firmware (frees NVS space).
    char oldLab2Key[16];
    snprintf(oldLab2Key, sizeof(oldLab2Key), "a1_%u", i);
    if (prefs_.isKey(oldLab2Key)) prefs_.remove(oldLab2Key);
    if (i < LEGACY_ALARMS) {
      snprintf(oldLab2Key, sizeof(oldLab2Key), "al%u", LEGACY_ALARMS + i);
      if (prefs_.isKey(oldLab2Key)) prefs_.remove(oldLab2Key);
    }
  }
  Quiet q;
  if (prefs_.isKey("quiet") && prefs_.getBytesLength("quiet") == sizeof(q) &&
      prefs_.getBytes("quiet", &q, sizeof(q)) == sizeof(q) && q.count <= MAX_HOLIDAYS) {
    quiet_ = q;
  }
  prefs_.end();
}

Alarm AlarmManager::getAlarm(uint8_t index) const {
  if (index >= MAX_ALARMS) return Alarm();
  xSemaphoreTake(mutex_, portMAX_DELAY);
  Alarm a = alarms_[index];
  xSemaphoreGive(mutex_);
  return a;
}

void AlarmManager::saveAlarm(uint8_t index, const Alarm &alarm) {
  if (index < MAX_ALARMS) store(index, alarm, Alarm());
}

void AlarmManager::savePanelAlarm(uint8_t index, const Alarm &alarm) {
  if (index >= MAX_ALARMS) return;
  Alarm kept;
  if (alarm.pending == ALARM_WAITING) {
    xSemaphoreTake(mutex_, portMAX_DELAY);
    const Alarm &before = alarms_[index];
    // A second edit before the cloud answered keeps the version from before the first one.
    kept = before.used && before.pending != ALARM_WAITING ? before : kept_[index];
    xSemaphoreGive(mutex_);
  }
  store(index, alarm, kept);
}

bool AlarmManager::hasKeptVersion(uint8_t index) const {
  if (index >= MAX_ALARMS) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool v = kept_[index].used;
  xSemaphoreGive(mutex_);
  return v;
}

void AlarmManager::store(uint8_t index, const Alarm &alarm, const Alarm &kept) {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  alarms_[index] = alarm;
  kept_[index] = kept;
  xSemaphoreGive(mutex_);

  // Local Preferences (not prefs_) and the callers' copies (not the arrays): this runs in both
  // the UI task and the cloud sync task, which must not share one handle or read the live
  // arrays outside the lock.
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  char key[16];
  keptKey(index, key, sizeof(key));
  if (kept.used) prefs.putBytes(key, &kept, sizeof(Alarm));
  else if (prefs.isKey(key)) prefs.remove(key);
  alarmKey(index, key, sizeof(key));
  prefs.putBytes(key, &alarm, sizeof(Alarm));
  prefs.end();
}

void AlarmManager::setQuiet(bool paused, const HolidayRange *ranges, uint8_t count) {
  Quiet q;
  q.paused = paused;
  q.count = count > MAX_HOLIDAYS ? MAX_HOLIDAYS : count;
  for (uint8_t i = 0; i < q.count; i++) q.ranges[i] = ranges[i];

  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool same = quiet_.paused == q.paused && quiet_.count == q.count &&
              memcmp(quiet_.ranges, q.ranges, sizeof(q.ranges)) == 0;
  quiet_ = q;
  xSemaphoreGive(mutex_);
  if (same) return; // spare the flash

  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  prefs.putBytes("quiet", &q, sizeof(q));
  prefs.end();
}

bool AlarmManager::isQuietLocked(uint32_t yyyymmdd) const {
  if (quiet_.paused) return true;
  for (uint8_t i = 0; i < quiet_.count; i++) {
    if (yyyymmdd >= quiet_.ranges[i].start && yyyymmdd <= quiet_.ranges[i].end) return true;
  }
  return false;
}

bool AlarmManager::isQuiet(uint32_t yyyymmdd) const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool v = isQuietLocked(yyyymmdd);
  xSemaphoreGive(mutex_);
  return v;
}

void AlarmManager::deleteAlarm(uint8_t index) {
  if (index >= MAX_ALARMS) return;
  Alarm empty;
  empty.enabled = false;
  empty.used = false;
  saveAlarm(index, empty);
}

int AlarmManager::findFreeSlot() const {
  int found = -1;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    if (!alarms_[i].used) { found = i; break; }
  }
  xSemaphoreGive(mutex_);
  return found;
}

int AlarmManager::findConflict(uint8_t index, const Alarm &alarm) const {
  if (index >= MAX_ALARMS) return -1;
  int found = -1;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    const Alarm &o = alarms_[i];
    if (i == index || !o.used) continue;
    if (o.hour == alarm.hour && o.minute == alarm.minute && (o.dayMask & alarm.dayMask) != 0) {
      found = i;
      break;
    }
  }
  xSemaphoreGive(mutex_);
  return found;
}

DueResult AlarmManager::checkDue(const DateTime &now, Alarm &out) {
  // Absolute, so a daily alarm fires again the next day.
  const uint32_t minuteToken = now.unixtime() / 60;
  const uint8_t dayBit = 1 << now.dayOfTheWeek();
  bool any = false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    // While a panel edit waits for approval, the version approved before it rings. The on/off
    // switch always applies.
    const Alarm &slot = alarms_[i];
    const bool useKept = slot.pending == ALARM_WAITING && kept_[i].used;
    if (!slot.used || !slot.enabled || (slot.pending == ALARM_WAITING && !useKept)) continue;
    const Alarm &a = useKept ? kept_[i] : slot;
    if (a.hour != now.hour() || a.minute != now.minute()) continue;
    if ((a.dayMask & dayBit) == 0) continue;
    if (lastFiredMinuteToken_[i] == minuteToken) continue; // already fired this exact minute

    lastFiredMinuteToken_[i] = minuteToken;
    // Duplicate schedules are refused when saving, so normally only one matches; if more
    // ever did, the first one's chime/label is used.
    if (!any) out = a;
    any = true;
  }
  const bool quiet = isQuietLocked(now.year() * 10000UL + now.month() * 100UL + now.day());
  xSemaphoreGive(mutex_);
  return !any ? DUE_NONE : quiet ? DUE_QUIET_DAY : DUE_RING;
}
