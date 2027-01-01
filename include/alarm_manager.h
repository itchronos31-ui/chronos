#pragma once

#include <Arduino.h>
#include <Preferences.h>
#include "config.h"

// Slots are numbered 1..MAX_ALARMS on screen and in the cloud; arrays use index 0..MAX_ALARMS-1.
struct Alarm {
  bool enabled = false;      // rings when due (a used alarm can be switched off)
  uint8_t pending = 0;       // 1 = waiting for a superintendent's approval: shown on the
                             // panel but never rings. (This byte was the lab target in the
                             // two-lab firmware, where Comlab 1 saved 0, so old saves load
                             // as approved.)
  uint8_t hour = 7;
  uint8_t minute = 0;
  uint8_t dayMask = DAYMASK_WEEKDAYS;
  uint16_t durationSec = 10; // 0 = ring until dismissed
  ChimeStyle chime = CHIME_STANDARD_PULSE;
  char label[ALARM_LABEL_MAX_LEN] = "CLASS START";
  // Fields below were added for the app; older saves (AlarmV1 in alarm_manager.cpp) are
  // migrated on load.
  bool used = false; // false = free slot (deleted / never created); never rings
  char editedBy[USERNAME_MAX_LEN + 1] = ""; // last user to create/edit it ("panel" = buttons)
};

class AlarmManager {
public:
  void begin();

  // Thread-safe: returns a copy under the internal lock rather than a reference into
  // alarms_[], so the caller (typically the Core-1 UI menu) can't observe a torn struct
  // while Core 0's checkDue() or a concurrent saveAlarm() is mid-write.
  Alarm getAlarm(uint8_t index) const;

  void saveAlarm(uint8_t index, const Alarm &alarm);

  // Frees the slot (back to defaults, used = false) and persists it.
  void deleteAlarm(uint8_t index);

  // First free (unused) slot index, or -1 if all MAX_ALARMS are taken.
  int findFreeSlot() const;

  // Same rule as the database: another used alarm at the same hour:minute on at least one
  // shared day is a duplicate. Returns that alarm's index, or -1.
  int findConflict(uint8_t index, const Alarm &alarm) const;

  // Pending (unapproved) alarms never match.
  // Call once per minute-boundary from the scheduler task. `nowMinuteToken` must be an
  // absolute, non-wrapping minute counter (e.g. unixtime()/60) — using minute-of-day alone
  // for the "already fired" guard would make every alarm fire exactly once, ever, since
  // minute-of-day repeats every 24h. On a match, copies the alarm into `out` (a copy, not a
  // pointer into alarms_[], which saveAlarm() may change right after the lock is released).
  bool checkDue(uint8_t hour, uint8_t minute, uint8_t dayMask, uint32_t nowMinuteToken,
                Alarm &out);

private:
  Alarm alarms_[MAX_ALARMS];
  Preferences prefs_;

  // Absolute epoch-minute each slot last fired at (UINT32_MAX = never fired). Must be
  // absolute rather than minute-of-day so a daily alarm fires again on the next day.
  uint32_t lastFiredMinuteToken_[MAX_ALARMS];

  // Guards alarms_[] against concurrent access: Core 0's timeAlarmTask calls checkDue()
  // every loop tick while the UI menu and cloud sync call saveAlarm()/getAlarm(). Not held
  // across flash (Preferences) I/O in saveAlarm() — that would block Core 0's time-critical
  // loop for however long the NVS write takes.
  mutable SemaphoreHandle_t mutex_ = nullptr;
};
