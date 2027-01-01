#pragma once

#include <Arduino.h>
#include <RTClib.h>
#include <TinyGPSPlus.h>
#include <HardwareSerial.h>
#include <Preferences.h>
#include "config.h"

// Precision time engine. Sources, best first: GPS, the server time that comes with every cloud
// check-in, the DS3231 RTC (survives power loss), or a time entered by hand. Until one of them
// has given a real time, isTimeValid() is false and nothing may ring.
// Call begin() once, update() every loop iteration (non-blocking).
class TimeManager {
public:
  bool begin();
  void update();

  // Local time = UTC + timezoneOffsetMinutes, derived from whichever source is authoritative.
  DateTime now() const;

  // False until a real time is known (e.g. just booted, no GPS, RTC battery dead, offline).
  bool isTimeValid() const;
  // "GPS", "Internet", "RTC" (also covers a time set by hand) or "none".
  const char *sourceName() const;
  // Server time from a cloud check-in: UTC in ms, as it was at millis() == atMs.
  void setFromNetwork(int64_t utcMs, unsigned long atMs);

  bool isGpsLocked() const;
  bool isGpsReceivingData() const; // any NMEA bytes recently (false = wiring/baud/power issue)
  uint8_t satelliteCount() const;
  float gpsHdop() const;
  bool isRtcPresent() const { return rtcPresent_; } // set once in begin(), never written after

  int16_t timezoneOffsetMinutes() const;
  void setTimezoneOffsetMinutes(int16_t minutes); // persists to NVS immediately

  bool use12HourFormat() const;
  void setUse12HourFormat(bool v); // persists to NVS immediately

  // Manual set (local time as entered by the user); stored to the RTC if there is one.
  void setManualDateTime(const DateTime &localDt);

  // Formats "HH:MM:SS" or "HH:MM:SS AM/PM" per use12HourFormat().
  void formatTime(char *out, size_t outLen) const;
  // Formats "MON SEP 15, 2026"
  void formatDate(char *out, size_t outLen) const;
  // Splits time into a big "HH:MM" (no seconds) piece and a separate "AM"/"PM" piece (empty
  // string in 24h mode) — used for large-font clock displays too narrow to fit both together.
  void formatTimeParts(char *hm, size_t hmLen, char *ampm, size_t ampmLen) const;

  uint8_t dayOfWeek() const; // 0=Sun ... 6=Sat, local time

private:
  // mutable: TinyGPSPlus/RTC_DS3231 accessors (value()/hour()/now()/...) are non-const in
  // their libraries even though reading GPS/RTC state doesn't logically mutate this class's
  // observable state from a caller's point of view.
  mutable RTC_DS3231 rtc_;
  mutable TinyGPSPlus gps_;
  HardwareSerial gpsSerial_{1};
  Preferences prefs_;

  bool rtcPresent_ = false;
  bool gpsLocked_ = false;
  int16_t tzOffsetMinutes_ = DEFAULT_UTC_OFFSET_MINUTES;
  bool use12h_ = DEFAULT_USE_12H_FORMAT;

  unsigned long lastRtcSyncMs_ = 0; // last time a better source corrected the RTC
  bool rtcSynced_ = false;
  bool rtcTrusted_ = false; // stored in flash; see writeRtc()

  // The clock itself: a known UTC time, advanced with millis(). Every source sets it.
  bool timeValid_ = false;
  uint32_t anchorUnix_ = 0;
  unsigned long anchorMs_ = 0;
  unsigned long lastRtcReadMs_ = 0;
  bool networkSeen_ = false;
  unsigned long lastNetworkMs_ = 0;

  // When the last RMC sentence with a fix arrived; GPS counts as locked while they keep coming.
  bool gpsAnchorValid_ = false;
  unsigned long gpsAnchorMs_ = 0;
  unsigned long lastGpsByteMs_ = 0;
  bool gpsEverReceived_ = false;

  // Baud/pin auto-detect (see GPS_PROBE_BAUDS).
  uint8_t gpsProbeIdx_ = 0;
  bool gpsLinkFound_ = false;
  unsigned long gpsProbeStartMs_ = 0;
  uint32_t gpsProbeChecksumBase_ = 0;
  uint32_t lastPassedChecksum_ = 0;
  unsigned long lastValidSentenceMs_ = 0;
  unsigned long lastGpsLogMs_ = 0;
  int8_t gpsRxPin_ = PIN_GPS_RX;
  uint32_t gpsBaud_ = GPS_BAUD;

  // Guards gps_/rtc_/gpsLocked_/tzOffsetMinutes_/use12h_: Core 0's timeAlarmTask calls
  // update() (writes gps_ via encode(), occasionally writes rtc_ via adjust()) every loop
  // tick while Core 1's uiDisplayTask/UiMenu concurrently call now()/formatTimeParts()/etc.
  // (read gps_/rtc_) for the clock screen and settings menu, and can also write tzOffsetMinutes_/
  // use12h_/rtc_ via the Time & Date menu. Without this, encode()'s progressive parse into
  // TinyGPSPlus's internal structs races the format*() calls reading it, and RTC I2C
  // transactions from update()/setManualDateTime() could interleave. Recursive because
  // formatTime()/formatDate()/formatTimeParts()/dayOfWeek() all call the also-locking now()
  // internally.
  mutable SemaphoreHandle_t mutex_ = nullptr;

  // Assumes the caller already holds mutex_.
  void setAnchor(uint32_t utc, unsigned long atMs);
  uint32_t utcNow() const;
  bool networkRecent() const;
  bool readRtc(uint32_t &utc) const;
  void correctRtc(uint32_t utc);
  void writeRtc(uint32_t utc);
  void maintainAnchor();
  DateTime utcFromGps() const;
  void onGpsSentence();
  void applyGpsProbe(uint8_t idx);
  void serviceGpsLink();
};
