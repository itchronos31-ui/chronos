#include "wifi_link.h"
#include <ArduinoJson.h>
#include <Preferences.h>

// Retry the hotspot this often while disconnected (the driver's auto-reconnect sometimes
// gives up after the hotspot was switched off and on again).
static const unsigned long kRetryIntervalMs = 15000UL;
// How long a newly entered network gets to connect, and how long a setup network opened from
// the app waits for a phone.
static const unsigned long kJoinTimeoutSec = 20;
static const unsigned long kRequestedSetupSec = 180;

void WifiLink::begin() {
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  String s = prefs.isKey("wifissid") ? prefs.getString("wifissid", "") : String();
  String p = prefs.isKey("wifipass") ? prefs.getString("wifipass", "") : String();
  prefs.end();
  strlcpy(ssid_, s.length() ? s.c_str() : WIFI_DEFAULT_SSID, sizeof(ssid_));
  strlcpy(password_, s.length() ? p.c_str() : WIFI_DEFAULT_PASSWORD, sizeof(password_));

  WiFi.onEvent([](WiFiEvent_t event, WiFiEventInfo_t info) {
    switch (event) {
      case ARDUINO_EVENT_WIFI_STA_GOT_IP:
        Serial.printf("[WiFi] Connected, IP %s\n",
                      IPAddress(info.got_ip.ip_info.ip.addr).toString().c_str());
        break;
      case ARDUINO_EVENT_WIFI_STA_DISCONNECTED:
        Serial.printf("[WiFi] Disconnected (reason %u)\n", info.wifi_sta_disconnected.reason);
        break;
      case ARDUINO_EVENT_WIFI_AP_STACONNECTED:
        Serial.println("[WiFi] Device joined the setup network");
        break;
      default: break;
    }
  });

  // Don't reuse Wi-Fi config cached in NVS by the ESP-IDF; ours lives under NVS_NAMESPACE.
  WiFi.persistent(false);
  WiFi.disconnect(true, true);
  WiFi.mode(WIFI_STA);
  WiFi.setHostname(WIFI_HOSTNAME);
  WiFi.setAutoReconnect(true);

  wm_.setDebugOutput(false); // its debug log would print Wi-Fi passwords
  wm_.setConfigPortalBlocking(false);
  wm_.setSaveConnectTimeout(kJoinTimeoutSec);
  wm_.setAPClientCheck(true); // no timeout while a phone is on the setup network
  wm_.setTitle("Chronos");
  std::vector<const char *> menu = {"wifi", "exit"};
  wm_.setMenu(menu);
  wm_.setWebServerCallback([this]() { addAppRoutes(); });
  wm_.setPreSaveConfigCallback([this]() {
    saveTried_ = true;
    saveWorked_ = false;
    lastTryFailed_ = false;
  });
  wm_.setSaveConfigCallback([this]() {
    saveWorked_ = true;
    storeJoinedNetwork();
  });

  joinSaved();
  disconnectedSinceMs_ = millis();
  Serial.printf("[WiFi] Joining \"%s\"...\n", ssid_);
}

void WifiLink::joinSaved() {
  lastRetryMs_ = millis();
  WiFi.begin(ssid_, strlen(password_) ? password_ : nullptr);
  // Full TX power draws ~300 mA spikes; on the same 5 V rail as two HUB75 panels that sags
  // the 3.3 V supply and the radio stops working reliably.
  WiFi.setTxPower(WIFI_TX_POWER);
}

void WifiLink::ssid(char *out, size_t outLen) const { strlcpy(out, ssid_, outLen); }

void WifiLink::ipString(char *out, size_t outLen) const {
  IPAddress ip = isConnected() ? WiFi.localIP() : IPAddress(0, 0, 0, 0);
  snprintf(out, outLen, "%u.%u.%u.%u", ip[0], ip[1], ip[2], ip[3]);
}

// Extra pages on WiFiManager's web server, registered before its own (the first match wins).
void WifiLink::addAppRoutes() {
  // For the Android app: is this the clock, and did the last network it sent work?
  wm_.server->on("/chronos/status", HTTP_GET, [this]() {
    JsonDocument doc;
    doc["clock"] = CHRONOS_DEVICE_ID;
    doc["ssid"] = ssid_;
    doc["connected"] = isConnected();
    doc["failed"] = lastTryFailed_;
    String out;
    serializeJson(doc, out);
    wm_.server->send(200, "application/json", out);
  });
  // Networks in range, strongest first (takes 2-3 s).
  wm_.server->on("/chronos/networks", HTTP_GET, [this]() {
    int n = WiFi.scanNetworks();
    JsonDocument doc;
    JsonArray list = doc["networks"].to<JsonArray>();
    for (int i = 0; i < n && i < 25; i++) {
      if (WiFi.SSID(i).isEmpty()) continue;
      JsonObject o = list.add<JsonObject>();
      o["ssid"] = WiFi.SSID(i);
      o["rssi"] = WiFi.RSSI(i);
      o["open"] = WiFi.encryptionType(i) == WIFI_AUTH_OPEN;
    }
    WiFi.scanDelete();
    String out;
    serializeJson(doc, out);
    wm_.server->send(200, "application/json", out);
  });
  // WiFiManager can also flash firmware and erase settings from a browser; the clock is only
  // flashed over USB, so those are refused.
  auto refuse = [this]() { wm_.server->send(403, "text/plain", "Disabled"); };
  wm_.server->on("/update", refuse);
  wm_.server->on("/u", HTTP_POST, refuse, []() {});
  wm_.server->on("/erase", refuse);
}

void WifiLink::openSetup(bool onRequest) {
  lastTryFailed_ = false;
  openedOnRequest_ = onRequest;
  wm_.setConfigPortalTimeout(onRequest ? kRequestedSetupSec : 0);
  wm_.startConfigPortal(WIFI_SETUP_AP_SSID, WIFI_SETUP_AP_PASSWORD);
  setupApActive_ = wm_.getConfigPortalActive();
  WiFi.setTxPower(WIFI_TX_POWER);
  lastRetryMs_ = millis();
  if (setupApActive_) {
    Serial.printf("[WiFi] Setup network \"%s\" open (%s)\n", WIFI_SETUP_AP_SSID,
                  onRequest ? "asked for in the app" : "can't join the hotspot");
  } else {
    Serial.println("[WiFi] Setup network failed: is WIFI_SETUP_AP_PASSWORD 8-63 characters?");
  }
}

// Called by WiFiManager once the clock has joined the network it was given.
void WifiLink::storeJoinedNetwork() {
  strlcpy(ssid_, WiFi.SSID().c_str(), sizeof(ssid_));
  strlcpy(password_, WiFi.psk().c_str(), sizeof(password_));
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  prefs.putString("wifissid", ssid_);
  prefs.putString("wifipass", password_);
  prefs.end();
  Serial.printf("[WiFi] New network \"%s\" joined and saved\n", ssid_);
}

void WifiLink::processSetup() {
  wm_.process(); // also tries a submitted network, for up to kJoinTimeoutSec
  if (saveTried_) {
    saveTried_ = false;
    if (!saveWorked_) {
      lastTryFailed_ = true;
      // Stop trying it, so the setup network stays steady for another attempt. The saved
      // network is retried once the phone leaves.
      WiFi.setAutoReconnect(false);
      WiFi.disconnect(false, false);
      pausedForSetup_ = true;
      Serial.println("[WiFi] Couldn't join the new network; keeping the saved one");
    }
  }
  setupApActive_ = wm_.getConfigPortalActive();
  if (!setupApActive_) {
    openedOnRequest_ = false;
    pausedForSetup_ = false;
    WiFi.setAutoReconnect(true);
    WiFi.setTxPower(WIFI_TX_POWER);
    disconnectedSinceMs_ = millis();
    Serial.println("[WiFi] Setup network closed");
  }
}

void WifiLink::loop() {
  if (setupApActive_) processSetup();

  bool connected = isConnected();
  unsigned long now = millis();
  if (!connected && wasConnected_) disconnectedSinceMs_ = now;
  wasConnected_ = connected;

  if (setupRequested_) {
    setupRequested_ = false;
    if (!setupApActive_) openSetup(true);
    return;
  }

  bool phoneOnSetup = setupApActive_ && WiFi.softAPgetStationNum() > 0;
  if (connected) {
    // The hotspot is back: close a setup network that opened by itself, unless it's in use.
    if (setupApActive_ && !openedOnRequest_ && !phoneOnSetup) {
      wm_.stopConfigPortal();
      processSetup(); // notices it closed
    }
    return;
  }

  if (!setupApActive_ && now - disconnectedSinceMs_ >= WIFI_CONNECT_TIMEOUT_MS) {
    openSetup(false);
    return;
  }
  // While a phone is on the setup network, stop trying the hotspot: each attempt scans
  // channels, which moves the setup network too and drops the phone's connection.
  if (phoneOnSetup != pausedForSetup_) {
    pausedForSetup_ = phoneOnSetup;
    WiFi.setAutoReconnect(!phoneOnSetup);
    if (phoneOnSetup) WiFi.disconnect(false, false);
    lastRetryMs_ = now;
  }
  if (!phoneOnSetup && now - lastRetryMs_ >= kRetryIntervalMs) {
    WiFi.disconnect(false, false);
    joinSaved();
  }
}
