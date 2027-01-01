#pragma once

#include <Arduino.h>
#include <Preferences.h>
#include "config.h"
#include "alarm_manager.h"
#include "time_manager.h"
#include "lab_name.h"
#include "buzzer_manager.h"
#include "display_manager.h"
#include "wifi_link.h"

enum CloudState : uint8_t {
  CLOUD_NO_WIFI = 0,  // not on the hotspot yet
  CLOUD_CONNECTING,   // on Wi-Fi, no successful check-in yet
  CLOUD_OK,           // last check-in succeeded
  CLOUD_ERROR,        // last check-in failed (no internet, Supabase down...)
  CLOUD_AUTH_ERROR,   // Supabase rejected the device id/key or the anon key
};

// Keeps the clock in step with Supabase (see supabase/migrations: public.device_sync()).
//
// Every CLOUD_SYNC_INTERVAL_MS (or sooner after a panel edit / alarm ring) it makes ONE HTTPS
// call that uploads queued events and alarms edited on the button panel, reports the clock's
// status, picks up commands (test beep, set time) and, only when the cloud schedule changed,
// downloads all alarms + the lab name and writes the differences to NVS. The schedule is kept in
// NVS, so the clock rings normally with no internet; panel edits made offline upload later.
//
// begin() creates the "CloudTask" on Core 0, which also runs WifiLink::loop(). The
// public methods below are safe to call from any task.
class CloudSync {
public:
  void begin(AlarmManager *alarms, TimeManager *time, LabName *labName, BuzzerManager *buzzers,
             DisplayManager *display, WifiLink *network);

  // Queues a history entry (user = "panel" or "system") for upload.
  void addEvent(const char *user, const char *fmt, ...) __attribute__((format(printf, 3, 4)));

  // Call after an alarm slot (index 0..MAX_ALARMS-1) was changed on the button panel, so
  // it's uploaded.
  void notePanelAlarmEdit(uint8_t index);

  CloudState state() const { return state_; }
  // Seconds since the last successful check-in, or -1 if none yet.
  int32_t secondsSinceSync() const;

private:
  struct Event {
    uint32_t id;
    uint32_t utc; // 0 = clock time unknown, server uses its own
    char user[8];
    char action[CLOUD_EVENT_MAX_LEN];
  };

  AlarmManager *alarms_ = nullptr;
  TimeManager *time_ = nullptr;
  LabName *labName_ = nullptr;
  BuzzerManager *buzzers_ = nullptr;
  DisplayManager *display_ = nullptr;
  WifiLink *network_ = nullptr;

  SemaphoreHandle_t mutex_ = nullptr;
  Event events_[CLOUD_EVENT_QUEUE_LEN];
  uint8_t evHead_ = 0, evCount_ = 0;
  uint32_t nextEventId_ = 1;
  uint32_t dirty_ = 0;                // panel-edited slots awaiting upload (bit = index)
  uint8_t editSeq_[MAX_ALARMS] = {};  // bumped per edit, to spot edits mid-upload
  volatile bool syncSoon_ = false;

  volatile CloudState state_ = CLOUD_NO_WIFI;
  volatile unsigned long lastOkMs_ = 0;
  bool everOk_ = false;
  int64_t rev_ = 0;         // cloud schedule revision last applied
  int64_t settingsRev_ = 0; // cloud settings revision last applied
  uint8_t rejectedInARow_ = 0;

  static void taskEntry(void *self);
  void run();
  bool syncOnce();
  void persistDirty();
  uint32_t utcNow() const;
};
