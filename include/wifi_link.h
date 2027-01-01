#pragma once

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiManager.h>
#include "config.h"

// Wi-Fi client link to a hotspot/router, with setup through the WiFiManager library.
//
// - Joins the saved network (WIFI_DEFAULT_SSID until changed); the clock needs internet
//   through it to sync with Supabase.
// - Opens WiFiManager's setup network (WIFI_SETUP_AP_SSID) when the hotspot can't be joined
//   within WIFI_CONNECT_TIMEOUT_MS, or when an administrator asks for it in the Android app
//   (requestSetup()). The app then joins it, lists the networks the clock sees and sends the
//   chosen one; any browser can do the same at http://192.168.4.1.
// - A new network is saved only once the clock has really joined it, so a mistyped password
//   can't lock the clock out of the network it was using.
//
// begin() runs once from setup(); loop() and requestSetup() run from the cloud task. The
// status getters are safe from any task (the UI shows them on the Wi-Fi screen).
class WifiLink {
public:
  void begin();
  void loop();
  void requestSetup() { setupRequested_ = true; }

  bool isConnected() const { return WiFi.status() == WL_CONNECTED; }
  bool isSetupApActive() const { return setupApActive_; }
  void ssid(char *out, size_t outLen) const;
  // Station IP if connected, else "0.0.0.0".
  void ipString(char *out, size_t outLen) const;
  int8_t rssi() const { return isConnected() ? WiFi.RSSI() : 0; }

private:
  WiFiManager wm_;
  char ssid_[33] = "";
  char password_[65] = "";
  volatile bool setupApActive_ = false;
  bool setupRequested_ = false; // asked for from the app
  bool openedOnRequest_ = false;
  bool saveTried_ = false;  // a network was submitted during this process() call
  bool saveWorked_ = false; // ...and the clock joined it
  bool lastTryFailed_ = false;
  bool wasConnected_ = false;
  bool pausedForSetup_ = false;
  unsigned long disconnectedSinceMs_ = 0;
  unsigned long lastRetryMs_ = 0;

  void joinSaved();
  void openSetup(bool onRequest);
  void processSetup();
  void addAppRoutes();
  void storeJoinedNetwork();
};
