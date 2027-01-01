#include <Arduino.h>
#include "config.h"
#include "time_manager.h"
#include "alarm_manager.h"
#include "buzzer_manager.h"
#include "button_manager.h"
#include "display_manager.h"
#include "ui_menu.h"
#include "lab_name.h"
#include "wifi_link.h"
#include "cloud_sync.h"

// Dual-core split:
//   Core 0 ("TimeAlarmTask"): GPS/RTC time engine, alarm scheduling, buzzer state machines.
//                             This is the time-critical path and must never block on display I/O.
//   Core 1 ("UiDisplayTask"): Button polling, menu navigation, HUB75 DMA rendering.
// Shared state (alarm-active flag + its label) is protected by a mutex.

TimeManager timeManager;
AlarmManager alarmManager;
BuzzerManager buzzerManager;
ButtonManager buttonManager;
DisplayManager displayManager;
UiMenu uiMenu;
LabName labName;
WifiLink wifiLink;
CloudSync cloudSync;

static SemaphoreHandle_t stateMutex;

struct SharedState {
  bool alarmActive = false;
  char activeLabel[ALARM_LABEL_MAX_LEN] = "";
  // Set by uiDisplayTask (Core 1) on BACK/STOP, consumed by timeAlarmTask (Core 0). This is
  // the only cross-core link into buzzerManager: the Buzzer state machines (ringing_,
  // melody_, noteIndex_, ...) are owned by Core 0 and are not themselves mutex-protected, so
  // Core 1 must never call buzzerManager methods directly — doing so races Core 0's own
  // update()/startLabN() calls on the same unguarded fields.
  bool dismissRequested = false;
} shared;

// Adds an "alarm rang" entry to the cloud history.
static void logAlarmRang(const Alarm &a, const DateTime &now) {
  cloudSync.addEvent("system", "Alarm rang %02u:%02u \"%s\"", now.hour(), now.minute(), a.label);
}

// -----------------------------------------------------------------------------------------
// Core 0: Time engine + alarm scheduler + buzzers
// -----------------------------------------------------------------------------------------
void timeAlarmTask(void *pvParameters) {
  uint32_t lastCheckedMinute = 0;

  for (;;) {
    timeManager.update();
    buzzerManager.update();
    // Serial console test hook: send '1' to play the speaker test tone.
    while (Serial.available()) {
      if (Serial.read() == '1') buzzerManager.requestTestBeep();
    }
    buzzerManager.serviceRequests();

    DateTime nowLocal = timeManager.now();
    const uint32_t minuteToken = nowLocal.unixtime() / 60;

    // Without a real time nothing may ring: a made-up time would set off the wrong alarms.
    if (timeManager.isTimeValid() && minuteToken != lastCheckedMinute) {
      lastCheckedMinute = minuteToken;

      Alarm due;
      DueResult result = alarmManager.checkDue(nowLocal, due);
      if (result == DUE_QUIET_DAY) {
        Serial.printf("[Alarm] Not rung (holiday or paused): %s\n", due.label);
        cloudSync.addEvent("system", "Not rung (holiday or paused) %02u:%02u \"%s\"",
                           nowLocal.hour(), nowLocal.minute(), due.label);
      } else if (result == DUE_RING) {
        buzzerManager.start(due.chime, due.durationSec);
        xSemaphoreTake(stateMutex, portMAX_DELAY);
        shared.alarmActive = true;
        strlcpy(shared.activeLabel, due.label, ALARM_LABEL_MAX_LEN);
        xSemaphoreGive(stateMutex);
        Serial.printf("[Alarm] FIRE: %s (chime=%u dur=%us)\n", due.label, due.chime,
                      due.durationSec);
        logAlarmRang(due, nowLocal);
      }
    }

    xSemaphoreTake(stateMutex, portMAX_DELAY);
    bool doDismiss = shared.dismissRequested;
    shared.dismissRequested = false;
    xSemaphoreGive(stateMutex);
    if (doDismiss) {
      buzzerManager.stop();
      Serial.println("[Alarm] Dismissed via BACK/STOP button");
      cloudSync.addEvent("panel", "Stopped a ringing alarm with the BACK button");
    }

    static unsigned long lastStatusLogMs = 0;
    if (millis() - lastStatusLogMs >= 10000) {
      lastStatusLogMs = millis();
      Serial.printf("[Status] %02d:%02d:%02d  GPS=%s sats=%u  RTC=%s  DMA free=%u min=%u\n",
                    nowLocal.hour(), nowLocal.minute(), nowLocal.second(),
                    timeManager.isGpsLocked() ? "LOCK" : timeManager.sourceName(),
                    timeManager.satelliteCount(),
                    timeManager.isRtcPresent() ? "ok" : "MISSING",
                    heap_caps_get_free_size(MALLOC_CAP_DMA),
                    heap_caps_get_minimum_free_size(MALLOC_CAP_DMA));
    }

    // Clear the "active" banner once the speaker finishes ringing (either timed out or was
    // dismissed via BTN_BACK on the UI task).
    xSemaphoreTake(stateMutex, portMAX_DELAY);
    if (shared.alarmActive && !buzzerManager.isRinging()) shared.alarmActive = false;
    xSemaphoreGive(stateMutex);

    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

// -----------------------------------------------------------------------------------------
// Core 1: Buttons + menu + HUB75 rendering
// -----------------------------------------------------------------------------------------
void uiDisplayTask(void *pvParameters) {
  for (;;) {
    ButtonEvent evt = buttonManager.poll();

    xSemaphoreTake(stateMutex, portMAX_DELAY);
    bool anyActive = shared.alarmActive;
    xSemaphoreGive(stateMutex);

    if (anyActive) {
      if (evt == BTN_EVENT_BACK) {
        // Only request the dismiss here; buzzerManager itself is Core-0-owned and must only
        // be touched from timeAlarmTask (see SharedState::dismissRequested).
        xSemaphoreTake(stateMutex, portMAX_DELAY);
        shared.dismissRequested = true;
        xSemaphoreGive(stateMutex);
      }
      // All other button events are ignored while an alarm is actively ringing.
    } else {
      uiMenu.handleEvent(evt, buttonManager.lastEventWasRepeat());
    }

    if (uiMenu.isOnClockScreen()) {
      displayManager.clear();

      // AM/PM is intentionally not shown on the clock screen; formatTimeParts() is still
      // used (not formatTime()) because its "hm" output already respects the 12h/24h
      // format setting (e.g. "7:30" vs "19:30") without the seconds that don't fit at size 4.
      char hmBuf[8], ampmBuf[4];
      timeManager.formatTimeParts(hmBuf, sizeof(hmBuf), ampmBuf, sizeof(ampmBuf));
      bool gpsLocked = timeManager.isGpsLocked();
      bool rtcPresent = timeManager.isRtcPresent();

      char name[LAB_NAME_MAX_LEN + 1];
      labName.get(name, sizeof(name));
      if (!timeManager.isTimeValid()) {
        strlcpy(hmBuf, "--:--", sizeof(hmBuf));
      } else {
        // On holidays and while paused, the footer alternates with "NO BELLS".
        DateTime d = timeManager.now();
        if ((millis() / 3000) % 2 &&
            alarmManager.isQuiet(d.year() * 10000UL + d.month() * 100UL + d.day())) {
          strlcpy(name, "NO BELLS", sizeof(name));
        }
      }
      LabScreenData data;
      data.footerText = name;
      data.timeHM = hmBuf;
      data.gpsLocked = gpsLocked;
      data.rtcPresent = rtcPresent;
      displayManager.drawClockScreen(data);

      bool flashOn = (millis() / 300) % 2 == 0;
      xSemaphoreTake(stateMutex, portMAX_DELAY);
      bool active = shared.alarmActive;
      char label[ALARM_LABEL_MAX_LEN];
      strlcpy(label, shared.activeLabel, sizeof(label));
      xSemaphoreGive(stateMutex);
      if (active) displayManager.drawAlarmActive(label, flashOn);

      displayManager.show();
    } else {
      displayManager.clear();
      uiMenu.render();
      displayManager.show();
    }

    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

void setup() {
  Serial.begin(115200);

  Serial.println();
  Serial.println("=== Comlab Matrix Alarm System ===");

  stateMutex = xSemaphoreCreateMutex();

  bool rtcOk = timeManager.begin();
  Serial.printf("[TimeManager] DS3231 RTC: %s\n", rtcOk ? "FOUND" : "NOT FOUND");

  labName.begin();

  alarmManager.begin();
  Serial.println("[AlarmManager] Alarms loaded from NVS");

  buzzerManager.begin();
  Serial.println("[BuzzerManager] Buzzer PWM channels initialized");

  buttonManager.begin();
  Serial.println("[ButtonManager] Buttons initialized");

  bool dispOk = displayManager.begin();
  Serial.printf("[DisplayManager] HUB75 DMA init: %s\n", dispOk ? "OK" : "FAILED");

  uiMenu.begin(&alarmManager, &timeManager, &buzzerManager, &displayManager, &labName,
               &wifiLink, &cloudSync);

  // After the display so the HUB75 DMA buffers get first pick of internal RAM.
  wifiLink.begin();
  cloudSync.begin(&alarmManager, &timeManager, &labName, &buzzerManager, &displayManager,
                  &wifiLink);
  Serial.printf("[Setup] Free heap: %u bytes\n", ESP.getFreeHeap());

  xTaskCreatePinnedToCore(timeAlarmTask, "TimeAlarmTask", 4096, nullptr, 2, nullptr, 0);
  xTaskCreatePinnedToCore(uiDisplayTask, "UiDisplayTask", 8192, nullptr, 1, nullptr, 1);

  Serial.println("[Setup] Ready.");
}

void loop() {
  // All work happens in the two pinned FreeRTOS tasks above.
  vTaskDelay(pdMS_TO_TICKS(1000));
}
