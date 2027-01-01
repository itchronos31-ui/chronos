#pragma once

#include <Arduino.h>
#include <WiFi.h>
#include <WebServer.h>
#include <DNSServer.h>
#include "config.h"

// Wi-Fi client link to a hotspot/router, plus a fallback setup network.
//
// - Joins the saved network (WIFI_DEFAULT_SSID until changed) in station mode; the clock needs
//   internet through it to sync with Supabase.
// - If it can't connect within WIFI_CONNECT_TIMEOUT_MS, also opens WIFI_SETUP_AP_SSID with a
//   one-page form at http://192.168.4.1 for entering a different hotspot name/password. That
//   network closes again once the hotspot is joined.
//
// begin() runs once from setup(); loop() runs from the cloud task. The status getters are
// safe from any task (the UI shows them on the Wi-Fi screen).
class WifiLink {
public:
  void begin();
  void loop();

  bool isConnected() const { return WiFi.status() == WL_CONNECTED; }
  bool isSetupApActive() const { return setupApActive_; }
  void ssid(char *out, size_t outLen) const;
  // Station IP if connected, else "0.0.0.0".
  void ipString(char *out, size_t outLen) const;
  int8_t rssi() const { return isConnected() ? WiFi.RSSI() : 0; }

private:
  char ssid_[33] = "";
  char password_[65] = "";
  volatile bool setupApActive_ = false;
  bool wasConnected_ = false;
  bool pausedForSetup_ = false;
  unsigned long disconnectedSinceMs_ = 0;
  unsigned long lastRetryMs_ = 0;
  unsigned long rebootAtMs_ = 0;

  WebServer portal_{80};
  DNSServer dns_;
  bool portalStarted_ = false;

  void startSetupAp();
  void stopSetupAp();
  void handlePortalPage();
  void handlePortalSave();
  bool saveCredentials(const char *ssid, const char *password);
};
