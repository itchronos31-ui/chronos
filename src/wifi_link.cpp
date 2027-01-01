#include "wifi_link.h"
#include <Preferences.h>

static const IPAddress kSetupApIp(192, 168, 4, 1);
// Retry the hotspot this often while disconnected (the driver's auto-reconnect sometimes
// gives up after the hotspot was switched off and on again).
static const unsigned long kRetryIntervalMs = 15000UL;

static const char kPortalHead[] PROGMEM = R"HTML(<!DOCTYPE html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Chronos Wi-Fi</title>
<style>body{font-family:sans-serif;max-width:360px;margin:24px auto;padding:0 16px;color:#222}
h1{font-size:22px}label{display:block;margin-top:14px;font-size:14px}
input{width:100%;box-sizing:border-box;padding:10px;font-size:16px;margin-top:4px}
button{margin-top:20px;width:100%;padding:12px;font-size:16px;background:#3949ab;color:#fff;
border:0;border-radius:6px}.note{color:#666;font-size:13px}</style></head><body>
<h1>Chronos Wi-Fi setup</h1>)HTML";

static String htmlEscape(const String &in) {
  String out;
  for (size_t i = 0; i < in.length(); i++) {
    char c = in[i];
    if (c == '<') out += "&lt;";
    else if (c == '>') out += "&gt;";
    else if (c == '&') out += "&amp;";
    else if (c == '"') out += "&quot;";
    else out += c;
  }
  return out;
}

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
  WiFi.begin(ssid_, strlen(password_) ? password_ : nullptr);
  // Full TX power draws ~300 mA spikes; on the same 5 V rail as two HUB75 panels that sags
  // the 3.3 V supply and the radio stops working reliably.
  WiFi.setTxPower(WIFI_TX_POWER);
  disconnectedSinceMs_ = millis();
  lastRetryMs_ = millis();
  Serial.printf("[WiFi] Joining \"%s\"...\n", ssid_);
}

bool WifiLink::saveCredentials(const char *ssid, const char *password) {
  size_t sl = strlen(ssid), pl = strlen(password);
  if (sl < 1 || sl > 32) return false;
  if (pl != 0 && (pl < 8 || pl > 63)) return false; // WPA2 needs 8-63 chars; "" = open
  Preferences prefs;
  prefs.begin(NVS_NAMESPACE, false);
  prefs.putString("wifissid", ssid);
  prefs.putString("wifipass", password);
  prefs.end();
  return true;
}

void WifiLink::ssid(char *out, size_t outLen) const { strlcpy(out, ssid_, outLen); }

void WifiLink::ipString(char *out, size_t outLen) const {
  IPAddress ip = isConnected() ? WiFi.localIP() : IPAddress(0, 0, 0, 0);
  snprintf(out, outLen, "%u.%u.%u.%u", ip[0], ip[1], ip[2], ip[3]);
}

void WifiLink::startSetupAp() {
  if (setupApActive_) return;
  WiFi.mode(WIFI_AP_STA);
  WiFi.softAP(WIFI_SETUP_AP_SSID, WIFI_SETUP_AP_PASSWORD);
  delay(100); // the AP must be up before its IP is changed, or clients never get DHCP
  WiFi.softAPConfig(kSetupApIp, kSetupApIp, IPAddress(255, 255, 255, 0));
  setupApActive_ = true;

  if (!portalStarted_) {
    portal_.on("/", HTTP_GET, [this]() { handlePortalPage(); });
    portal_.on("/save", HTTP_POST, [this]() { handlePortalSave(); });
    // Captive portal: any other URL (phone connectivity checks) lands on the form.
    portal_.onNotFound([this]() {
      portal_.sendHeader("Location", String("http://") + kSetupApIp.toString() + "/");
      portal_.send(302, "text/plain", "");
    });
    portal_.begin();
    portalStarted_ = true;
  }
  dns_.start(53, "*", kSetupApIp);
  Serial.printf("[WiFi] Can't join \"%s\"; setup network \"%s\" open, page at http://%s\n",
                ssid_, WIFI_SETUP_AP_SSID, kSetupApIp.toString().c_str());
}

void WifiLink::stopSetupAp() {
  if (!setupApActive_) return;
  dns_.stop();
  WiFi.softAPdisconnect(true);
  WiFi.mode(WIFI_STA);
  setupApActive_ = false;
  Serial.println("[WiFi] Setup network closed");
}

void WifiLink::handlePortalPage() {
  String page = FPSTR(kPortalHead);
  page += "<p class=note>The clock could not join <b>";
  page += htmlEscape(ssid_);
  page += "</b>. Enter the hotspot it should use (it needs internet access).</p>"
          "<form method=post action=/save><label>Hotspot name (SSID)"
          "<input name=ssid maxlength=32 required value=\"";
  page += htmlEscape(ssid_);
  page += "\"></label><label>Password<input name=pass type=password maxlength=63></label>"
          "<p class=note>8-63 characters, or empty for an open network.</p>"
          "<button>Save and restart</button></form></body></html>";
  portal_.send(200, "text/html", page);
}

void WifiLink::handlePortalSave() {
  String ssid = portal_.arg("ssid"), pass = portal_.arg("pass");
  ssid.trim();
  String page = FPSTR(kPortalHead);
  if (!saveCredentials(ssid.c_str(), pass.c_str())) {
    page += "<p>Name must be 1-32 characters and the password 8-63 (or empty).</p>"
            "<p><a href=/>Back</a></p></body></html>";
    portal_.send(400, "text/html", page);
    return;
  }
  page += "<p>Saved. The clock is restarting and will join <b>";
  page += htmlEscape(ssid);
  page += "</b>.</p></body></html>";
  portal_.send(200, "text/html", page);
  Serial.printf("[WiFi] New hotspot \"%s\" saved from setup page\n", ssid.c_str());
  rebootAtMs_ = millis() + 1500; // let the reply go out first
}

void WifiLink::loop() {
  bool connected = isConnected();
  unsigned long now = millis();

  if (!connected && wasConnected_) disconnectedSinceMs_ = now;
  wasConnected_ = connected;

  if (connected) {
    // Close the setup network once the hotspot works, unless someone is still on it.
    if (setupApActive_ && WiFi.softAPgetStationNum() == 0) stopSetupAp();
  } else {
    if (!setupApActive_ && now - disconnectedSinceMs_ >= WIFI_CONNECT_TIMEOUT_MS) startSetupAp();
    // While a phone is on the setup network, stop trying the hotspot: each attempt scans
    // channels, which moves the setup network too and drops the phone's connection.
    bool phoneOnSetup = setupApActive_ && WiFi.softAPgetStationNum() > 0;
    if (phoneOnSetup != pausedForSetup_) {
      pausedForSetup_ = phoneOnSetup;
      WiFi.setAutoReconnect(!phoneOnSetup);
      if (phoneOnSetup) WiFi.disconnect(false, false);
      lastRetryMs_ = now;
    }
    if (!phoneOnSetup && now - lastRetryMs_ >= kRetryIntervalMs) {
      lastRetryMs_ = now;
      WiFi.disconnect(false, false);
      WiFi.begin(ssid_, strlen(password_) ? password_ : nullptr);
    }
  }

  if (setupApActive_) {
    dns_.processNextRequest();
    portal_.handleClient();
  }
  if (rebootAtMs_ && (long)(millis() - rebootAtMs_) >= 0) {
    Serial.println("[WiFi] Restarting to apply new Wi-Fi settings");
    delay(100);
    ESP.restart();
  }
}
