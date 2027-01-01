#include "ui_menu.h"

// Item 0 is a placeholder: renderMainMenu() replaces it with "<lab name> Alarms" using the
// name set from the Android app.
static const char *const kMainMenuItems[] = {
  "Alarms", "Time & Date", "Diagnostics", "Back to Clock"
};
#define MAIN_MENU_COUNT 4

static const char *const kTimeMenuItems[] = {
  "Timezone Offset", "12h / 24h Format", "Manual Set Time", "Back"
};
#define TIME_MENU_COUNT 4

static const char *const kDiagMenuItems[] = {
  "Test Speaker", "GPS Signal Monitor", "Brightness", "Volume", "Wi-Fi & Cloud", "Back"
};
#define DIAG_MENU_COUNT 6

static const char *const kLabelPresets[] = {
  "CLASS START", "CLASS END", "RECESS", "LUNCH", "DISMISSAL",
  "PERIOD 1", "PERIOD 2", "PERIOD 3", "PERIOD 4", "PERIOD 5",
  "PERIOD 6", "PERIOD 7", "PERIOD 8"
};
#define LABEL_PRESET_COUNT 13

static const char *const kChimeNames[] = {
  "Westminster", "High-Freq Bell", "Standard Pulse", "Double Chime"
};

static const uint16_t kDurationOptions[] = ALARM_DURATION_OPTIONS_SEC;

void UiMenu::begin(AlarmManager *alarms, TimeManager *time, BuzzerManager *buzzers,
                    DisplayManager *display, LabName *labName, WifiLink *network,
                    CloudSync *cloud) {
  alarms_ = alarms;
  time_ = time;
  buzzers_ = buzzers;
  display_ = display;
  labName_ = labName;
  network_ = network;
  cloud_ = cloud;
}

void UiMenu::handleEvent(ButtonEvent evt, bool isRepeat) {
  if (evt == BTN_EVENT_NONE) return;
  if (messageShowing()) {
    if (!isRepeat) messageUntilMs_ = 0; // first press only dismisses the notice
    return;
  }

  if (isRepeat) {
    switch (screen_) {
      case SCR_CLOCK:
      case SCR_MAIN_MENU:
      case SCR_ALARM_SLOT:
      case SCR_ALARM_EDIT_DAYS:
      case SCR_ALARM_EDIT_LABEL:
      case SCR_TIME_MENU:
      case SCR_TIME_FORMAT:
      case SCR_DIAG_MENU:
      case SCR_DIAG_GPS:
      case SCR_DIAG_WIFI:
        return; // menus/toggles: one step per press, never auto-scroll
      default: break;
    }
  }

  switch (screen_) {
    case SCR_CLOCK:
      if (evt == BTN_EVENT_SELECT) goTo(SCR_MAIN_MENU);
      break;
    case SCR_MAIN_MENU: handleMainMenu(evt); break;
    case SCR_ALARM_SLOT: handleAlarmSlot(evt); break;
    case SCR_ALARM_EDIT: handleAlarmEdit(evt); break;
    case SCR_ALARM_EDIT_DAYS: handleAlarmEditDays(evt); break;
    case SCR_ALARM_EDIT_LABEL: handleAlarmEditLabel(evt); break;
    case SCR_TIME_MENU: handleTimeMenu(evt); break;
    case SCR_TIME_TZ: handleTimeTz(evt); break;
    case SCR_TIME_FORMAT: handleTimeFormat(evt); break;
    case SCR_TIME_MANUAL: handleTimeManual(evt); break;
    case SCR_DIAG_MENU: handleDiagMenu(evt); break;
    case SCR_DIAG_GPS: handleDiagGps(evt); break;
    case SCR_DIAG_BRIGHTNESS: handleDiagBrightness(evt); break;
    case SCR_DIAG_VOLUME: handleDiagVolume(evt); break;
    case SCR_DIAG_WIFI: handleDiagWifi(evt); break;
  }
}

void UiMenu::render() {
  if (messageShowing() && screen_ != SCR_CLOCK) {
    const char *ptrs[2] = {message_[0], message_[1]};
    display_->drawMenuLines("NOT SAVED", ptrs, 2, -1);
    return;
  }
  switch (screen_) {
    case SCR_CLOCK: return; // handled by main loop's clock drawing path
    case SCR_MAIN_MENU: renderMainMenu(); break;
    case SCR_ALARM_SLOT: renderAlarmSlot(); break;
    case SCR_ALARM_EDIT: renderAlarmEdit(); break;
    case SCR_ALARM_EDIT_DAYS: renderAlarmEditDays(); break;
    case SCR_ALARM_EDIT_LABEL: renderAlarmEditLabel(); break;
    case SCR_TIME_MENU: renderTimeMenu(); break;
    case SCR_TIME_TZ: renderTimeTz(); break;
    case SCR_TIME_FORMAT: renderTimeFormat(); break;
    case SCR_TIME_MANUAL: renderTimeManual(); break;
    case SCR_DIAG_MENU: renderDiagMenu(); break;
    case SCR_DIAG_GPS: renderDiagGps(); break;
    case SCR_DIAG_BRIGHTNESS: renderDiagBrightness(); break;
    case SCR_DIAG_VOLUME: renderDiagVolume(); break;
    case SCR_DIAG_WIFI: renderDiagWifi(); break;
  }
}

// ---------------------------------------------------------------------------------------
// Main menu
// ---------------------------------------------------------------------------------------
void UiMenu::renderMainMenu() {
  char alarmsLine[LAB_NAME_MAX_LEN + 8], name[LAB_NAME_MAX_LEN + 1];
  const char *items[MAIN_MENU_COUNT];
  for (uint8_t i = 0; i < MAIN_MENU_COUNT; i++) items[i] = kMainMenuItems[i];
  labName_->get(name, sizeof(name));
  snprintf(alarmsLine, sizeof(alarmsLine), "%s Alarms", name);
  items[0] = alarmsLine;
  display_->drawMenuLines("MAIN MENU", items, MAIN_MENU_COUNT, cursor_);
}

void UiMenu::handleMainMenu(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: cursor_ = (cursor_ + MAIN_MENU_COUNT - 1) % MAIN_MENU_COUNT; break;
    case BTN_EVENT_DOWN: cursor_ = (cursor_ + 1) % MAIN_MENU_COUNT; break;
    case BTN_EVENT_BACK: goTo(SCR_CLOCK); break;
    case BTN_EVENT_SELECT:
      switch (cursor_) {
        case 0: goTo(SCR_ALARM_SLOT); break;
        case 1: goTo(SCR_TIME_MENU); break;
        case 2: goTo(SCR_DIAG_MENU); break;
        case 3: goTo(SCR_CLOCK); break;
      }
      break;
    default: break;
  }
}

// ---------------------------------------------------------------------------------------
// Alarm slot -> edit wizard
// ---------------------------------------------------------------------------------------
static void slotScreenTitle(LabName *labName, char *out, size_t outLen) {
  char name[LAB_NAME_MAX_LEN + 1];
  labName->get(name, sizeof(name));
  snprintf(out, outLen, "%s SLOT", name);
}

void UiMenu::renderAlarmSlot() {
  char lines[MAX_ALARMS][24];
  const char *ptrs[MAX_ALARMS];
  for (uint8_t i = 0; i < MAX_ALARMS; i++) {
    int idx = i;
    Alarm a = alarms_->getAlarm(idx);
    if (!a.used) {
      snprintf(lines[i], sizeof(lines[i]), "%2d --:-- (free)", i + 1);
    } else {
      snprintf(lines[i], sizeof(lines[i]), "%2d %02d:%02d %s%s", i + 1, a.hour, a.minute,
               a.pending == ALARM_WAITING ? "(wait) "
               : !a.enabled ? "(off) " : a.pending == ALARM_CHANGE_WAITING ? "(chg) " : "", a.label);
    }
    ptrs[i] = lines[i];
  }
  char title[LAB_NAME_MAX_LEN + 8];
  slotScreenTitle(labName_, title, sizeof(title));
  display_->drawMenuLines(title, ptrs, MAX_ALARMS, cursor_);
}

void UiMenu::handleAlarmSlot(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: cursor_ = (cursor_ + MAX_ALARMS - 1) % MAX_ALARMS; break;
    case BTN_EVENT_DOWN: cursor_ = (cursor_ + 1) % MAX_ALARMS; break;
    case BTN_EVENT_BACK: goTo(SCR_MAIN_MENU); break;
    case BTN_EVENT_SELECT: {
      editSlotUi_ = cursor_ + 1;
      editBuffer_ = alarms_->getAlarm(editSlotUi_ - 1);
      editField_ = FIELD_STATUS;
      // Find preset label index (defaults to 0 if custom/unmatched).
      editLabelIndex_ = 0;
      for (uint8_t i = 0; i < LABEL_PRESET_COUNT; i++) {
        if (strncmp(editBuffer_.label, kLabelPresets[i], ALARM_LABEL_MAX_LEN) == 0) {
          editLabelIndex_ = i;
          break;
        }
      }
      goTo(SCR_ALARM_EDIT);
      break;
    }
    default: break;
  }
}

void UiMenu::renderAlarmEdit() {
  char lines[7][24];
  const char *ptrs[7];
  snprintf(lines[0], sizeof(lines[0]), "Status: %s", editBuffer_.enabled ? "ON" : "OFF");
  snprintf(lines[1], sizeof(lines[1]), "Hour:   %02d", editBuffer_.hour);
  snprintf(lines[2], sizeof(lines[2]), "Minute: %02d", editBuffer_.minute);
  const char *daysDesc = (editBuffer_.dayMask == DAYMASK_DAILY) ? "Daily"
                        : (editBuffer_.dayMask == DAYMASK_WEEKDAYS) ? "Weekdays"
                        : "Custom";
  snprintf(lines[3], sizeof(lines[3]), "Days:   %s", daysDesc);
  if (editBuffer_.durationSec == 0) {
    snprintf(lines[4], sizeof(lines[4]), "Dur:    Until stop");
  } else {
    snprintf(lines[4], sizeof(lines[4]), "Dur:    %us", editBuffer_.durationSec);
  }
  snprintf(lines[5], sizeof(lines[5]), "Chime:  %s", kChimeNames[editBuffer_.chime]);
  snprintf(lines[6], sizeof(lines[6]), "Label:  %s", editBuffer_.label);
  for (uint8_t i = 0; i < 7; i++) ptrs[i] = lines[i];

  char title[20];
  snprintf(title, sizeof(title), "EDIT ALARM %u", editSlotUi_);
  display_->drawMenuLines(title, ptrs, 7, editField_ <= FIELD_LABEL ? editField_ : -1);
}

void UiMenu::handleAlarmEdit(ButtonEvent evt) {
  if (evt == BTN_EVENT_BACK) {
    goTo(SCR_ALARM_SLOT);
    return;
  }

  switch (editField_) {
    case FIELD_STATUS:
      if (evt == BTN_EVENT_UP || evt == BTN_EVENT_DOWN) editBuffer_.enabled = !editBuffer_.enabled;
      break;
    case FIELD_HOUR:
      if (evt == BTN_EVENT_UP) editBuffer_.hour = (editBuffer_.hour + 1) % 24;
      if (evt == BTN_EVENT_DOWN) editBuffer_.hour = (editBuffer_.hour + 23) % 24;
      break;
    case FIELD_MINUTE:
      if (evt == BTN_EVENT_UP) editBuffer_.minute = (editBuffer_.minute + 1) % 60;
      if (evt == BTN_EVENT_DOWN) editBuffer_.minute = (editBuffer_.minute + 59) % 60;
      break;
    case FIELD_DAYS:
      if (evt == BTN_EVENT_SELECT) {
        editDayCursor_ = 0;
        goTo(SCR_ALARM_EDIT_DAYS);
        return;
      }
      if (evt == BTN_EVENT_UP || evt == BTN_EVENT_DOWN) {
        // Cycle quick presets; use SELECT to enter full custom toggle screen instead.
        editBuffer_.dayMask = (editBuffer_.dayMask == DAYMASK_WEEKDAYS) ? DAYMASK_DAILY
                              : DAYMASK_WEEKDAYS;
      }
      break;
    case FIELD_DURATION:
      if (evt == BTN_EVENT_UP || evt == BTN_EVENT_DOWN) {
        int8_t curIdx = 0;
        for (uint8_t i = 0; i < ALARM_DURATION_OPTIONS_COUNT; i++) {
          if (kDurationOptions[i] == editBuffer_.durationSec) { curIdx = i; break; }
        }
        curIdx = (evt == BTN_EVENT_UP)
          ? (curIdx + 1) % ALARM_DURATION_OPTIONS_COUNT
          : (curIdx + ALARM_DURATION_OPTIONS_COUNT - 1) % ALARM_DURATION_OPTIONS_COUNT;
        editBuffer_.durationSec = kDurationOptions[curIdx];
      }
      break;
    case FIELD_CHIME:
      if (evt == BTN_EVENT_UP) editBuffer_.chime = (ChimeStyle)((editBuffer_.chime + 1) % CHIME_STYLE_COUNT);
      if (evt == BTN_EVENT_DOWN) editBuffer_.chime = (ChimeStyle)((editBuffer_.chime + CHIME_STYLE_COUNT - 1) % CHIME_STYLE_COUNT);
      break;
    case FIELD_LABEL:
      if (evt == BTN_EVENT_SELECT) {
        goTo(SCR_ALARM_EDIT_LABEL);
        return;
      }
      break;
    default: break;
  }

  if (evt == BTN_EVENT_SELECT && editField_ != FIELD_DAYS && editField_ != FIELD_LABEL) {
    editField_ = (AlarmEditField)(editField_ + 1);
    if (editField_ == FIELD_DONE) {
      if (savePanelAlarm()) goTo(SCR_ALARM_SLOT);
    }
  }
}

bool UiMenu::savePanelAlarm() {
  int idx = editSlotUi_ - 1;
  if (idx < 0 || idx >= MAX_ALARMS) return true;
  Alarm before = alarms_->getAlarm(idx);
  // Walking through a free slot and leaving it OFF doesn't create an alarm.
  if (!before.used && !editBuffer_.enabled) return true;

  int clash = alarms_->findConflict(idx, editBuffer_);
  if (clash >= 0) {
    // Back to the editor on the hour so the time can be changed right away.
    snprintf(message_[0], sizeof(message_[0]), "Same time as #%d", clash % MAX_ALARMS + 1);
    snprintf(message_[1], sizeof(message_[1]), "%02u:%02u on same day", editBuffer_.hour,
             editBuffer_.minute);
    messageUntilMs_ = millis() + 3000;
    goTo(SCR_ALARM_EDIT);
    editField_ = FIELD_HOUR;
    return false;
  }
  editBuffer_.used = true;
  // Panel edits need a superintendent's approval in the app before they ring, like any edit
  // made by someone who can't approve. Shown as "(wait)" in the slot list until then. Only
  // switching an approved alarm on/off keeps its approval (the database does the same).
  const bool sameSchedule = before.used && before.hour == editBuffer_.hour &&
                            before.minute == editBuffer_.minute &&
                            before.dayMask == editBuffer_.dayMask &&
                            before.durationSec == editBuffer_.durationSec &&
                            before.chime == editBuffer_.chime &&
                            strncmp(before.label, editBuffer_.label, ALARM_LABEL_MAX_LEN) == 0;
  editBuffer_.pending = sameSchedule ? before.pending : ALARM_WAITING;
  strlcpy(editBuffer_.editedBy, "panel", sizeof(editBuffer_.editedBy));
  alarms_->savePanelAlarm(idx, editBuffer_);
  if (cloud_) cloud_->notePanelAlarmEdit(idx); // the cloud records it in the history
  return true;
}

void UiMenu::renderAlarmEditDays() {
  static const char *dayLetters[7] = { "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT" };
  char lines[7][12];
  const char *ptrs[7];
  for (uint8_t i = 0; i < 7; i++) {
    bool on = editBuffer_.dayMask & (1 << i);
    snprintf(lines[i], sizeof(lines[i]), "[%s] %s", on ? "X" : " ", dayLetters[i]);
    ptrs[i] = lines[i];
  }
  display_->drawMenuLines("TOGGLE DAYS", ptrs, 7, editDayCursor_);
}

void UiMenu::handleAlarmEditDays(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: editDayCursor_ = (editDayCursor_ + 6) % 7; break;
    case BTN_EVENT_DOWN: editDayCursor_ = (editDayCursor_ + 1) % 7; break;
    case BTN_EVENT_SELECT: editBuffer_.dayMask ^= (1 << editDayCursor_); break;
    case BTN_EVENT_BACK: goTo(SCR_ALARM_EDIT); editField_ = (AlarmEditField)(FIELD_DAYS + 1); break;
    default: break;
  }
}

void UiMenu::renderAlarmEditLabel() {
  const char *ptrs[LABEL_PRESET_COUNT];
  for (uint8_t i = 0; i < LABEL_PRESET_COUNT; i++) ptrs[i] = kLabelPresets[i];
  display_->drawMenuLines("SELECT LABEL", ptrs, LABEL_PRESET_COUNT, editLabelIndex_);
}

void UiMenu::handleAlarmEditLabel(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: editLabelIndex_ = (editLabelIndex_ + LABEL_PRESET_COUNT - 1) % LABEL_PRESET_COUNT; break;
    case BTN_EVENT_DOWN: editLabelIndex_ = (editLabelIndex_ + 1) % LABEL_PRESET_COUNT; break;
    case BTN_EVENT_SELECT: {
      strncpy(editBuffer_.label, kLabelPresets[editLabelIndex_], ALARM_LABEL_MAX_LEN - 1);
      editBuffer_.label[ALARM_LABEL_MAX_LEN - 1] = '\0';
      editField_ = (AlarmEditField)(FIELD_LABEL + 1);
      if (savePanelAlarm()) goTo(SCR_ALARM_SLOT);
      break;
    }
    case BTN_EVENT_BACK:
      editField_ = (AlarmEditField)(FIELD_LABEL + 1);
      goTo(SCR_ALARM_EDIT);
      break;
    default: break;
  }
}

// ---------------------------------------------------------------------------------------
// Time & Date menu
// ---------------------------------------------------------------------------------------
void UiMenu::renderTimeMenu() {
  display_->drawMenuLines("TIME & DATE", kTimeMenuItems, TIME_MENU_COUNT, cursor_);
}

void UiMenu::handleTimeMenu(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: cursor_ = (cursor_ + TIME_MENU_COUNT - 1) % TIME_MENU_COUNT; break;
    case BTN_EVENT_DOWN: cursor_ = (cursor_ + 1) % TIME_MENU_COUNT; break;
    case BTN_EVENT_BACK: goTo(SCR_MAIN_MENU); break;
    case BTN_EVENT_SELECT:
      switch (cursor_) {
        case 0: goTo(SCR_TIME_TZ); break;
        case 1: goTo(SCR_TIME_FORMAT); break;
        case 2:
          manualEdit_ = time_->now();
          manualField_ = 0;
          goTo(SCR_TIME_MANUAL);
          break;
        case 3: goTo(SCR_MAIN_MENU); break;
      }
      break;
    default: break;
  }
}

void UiMenu::renderTimeTz() {
  char line[24];
  int16_t off = time_->timezoneOffsetMinutes();
  snprintf(line, sizeof(line), "UTC%+03d:%02d", off / 60, abs(off % 60));
  const char *ptrs[1] = { line };
  display_->drawMenuLines("TIMEZONE (SEL=OK)", ptrs, 1, 0);
}

void UiMenu::handleTimeTz(ButtonEvent evt) {
  int16_t off = time_->timezoneOffsetMinutes();
  switch (evt) {
    case BTN_EVENT_UP: time_->setTimezoneOffsetMinutes(off + 30); break;
    case BTN_EVENT_DOWN: time_->setTimezoneOffsetMinutes(off - 30); break;
    case BTN_EVENT_SELECT:
    case BTN_EVENT_BACK: goTo(SCR_TIME_MENU); break;
    default: break;
  }
}

void UiMenu::renderTimeFormat() {
  const char *line = time_->use12HourFormat() ? "12-Hour Format" : "24-Hour Format";
  const char *ptrs[1] = { line };
  display_->drawMenuLines("TIME FORMAT", ptrs, 1, 0);
}

void UiMenu::handleTimeFormat(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP:
    case BTN_EVENT_DOWN:
      time_->setUse12HourFormat(!time_->use12HourFormat());
      break;
    case BTN_EVENT_SELECT:
    case BTN_EVENT_BACK: goTo(SCR_TIME_MENU); break;
    default: break;
  }
}

void UiMenu::renderTimeManual() {
  char lines[5][20];
  const char *ptrs[5];
  snprintf(lines[0], sizeof(lines[0]), "Year:   %d", manualEdit_.year());
  snprintf(lines[1], sizeof(lines[1]), "Month:  %02d", manualEdit_.month());
  snprintf(lines[2], sizeof(lines[2]), "Day:    %02d", manualEdit_.day());
  snprintf(lines[3], sizeof(lines[3]), "Hour:   %02d", manualEdit_.hour());
  snprintf(lines[4], sizeof(lines[4]), "Minute: %02d", manualEdit_.minute());
  for (uint8_t i = 0; i < 5; i++) ptrs[i] = lines[i];
  display_->drawMenuLines("MANUAL SET TIME", ptrs, 5, manualField_);
}

static uint8_t daysInMonth(int year, int month) {
  static const uint8_t kDays[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
  bool leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
  if (month == 2 && leap) return 29;
  return kDays[month - 1];
}

void UiMenu::handleTimeManual(ButtonEvent evt) {
  int y = manualEdit_.year(), mo = manualEdit_.month(), d = manualEdit_.day();
  int h = manualEdit_.hour(), mi = manualEdit_.minute();

  if (evt == BTN_EVENT_BACK) { goTo(SCR_TIME_MENU); return; }

  if (evt == BTN_EVENT_UP || evt == BTN_EVENT_DOWN) {
    int delta = (evt == BTN_EVENT_UP) ? 1 : -1;
    switch (manualField_) {
      case 0: y += delta; break;
      case 1: mo = ((mo - 1 + delta + 12) % 12) + 1; break;
      case 3: h = (h + delta + 24) % 24; break;
      case 4: mi = (mi + delta + 60) % 60; break;
      case 2: {
        uint8_t maxDay = daysInMonth(y, mo);
        d = ((d - 1 + delta + maxDay) % maxDay) + 1;
        break;
      }
    }
    // Changing year/month can leave `d` past the new month's length (e.g. Mar 31 -> Feb).
    uint8_t maxDayForMonth = daysInMonth(y, mo);
    if (d > maxDayForMonth) d = maxDayForMonth;
    manualEdit_ = DateTime(y, mo, d, h, mi, 0);
  } else if (evt == BTN_EVENT_SELECT) {
    if (manualField_ < 4) {
      manualField_++;
    } else {
      time_->setManualDateTime(manualEdit_);
      goTo(SCR_TIME_MENU);
    }
  }
}

// ---------------------------------------------------------------------------------------
// Diagnostics menu
// ---------------------------------------------------------------------------------------
void UiMenu::renderDiagMenu() {
  display_->drawMenuLines("DIAGNOSTICS", kDiagMenuItems, DIAG_MENU_COUNT, cursor_);
}

void UiMenu::handleDiagMenu(ButtonEvent evt) {
  switch (evt) {
    case BTN_EVENT_UP: cursor_ = (cursor_ + DIAG_MENU_COUNT - 1) % DIAG_MENU_COUNT; break;
    case BTN_EVENT_DOWN: cursor_ = (cursor_ + 1) % DIAG_MENU_COUNT; break;
    case BTN_EVENT_BACK: goTo(SCR_MAIN_MENU); break;
    case BTN_EVENT_SELECT:
      switch (cursor_) {
        case 0: buzzers_->requestTestBeep(); break;
        case 1: goTo(SCR_DIAG_GPS); break;
        case 2: goTo(SCR_DIAG_BRIGHTNESS); break;
        case 3: goTo(SCR_DIAG_VOLUME); break;
        case 4: goTo(SCR_DIAG_WIFI); break;
        case 5: goTo(SCR_MAIN_MENU); break;
      }
      break;
    default: break;
  }
}

void UiMenu::renderDiagGps() {
  char lines[3][24];
  const char *ptrs[3];
  snprintf(lines[0], sizeof(lines[0]), "Fix: %s",
           time_->isGpsLocked() ? "LOCKED" : (time_->isGpsReceivingData() ? "NO FIX" : "NO DATA"));
  snprintf(lines[1], sizeof(lines[1]), "Sats: %u", time_->satelliteCount());
  float hdop = time_->gpsHdop();
  if (hdop >= 99.9f) {
    snprintf(lines[2], sizeof(lines[2]), "Signal: --");
  } else {
    snprintf(lines[2], sizeof(lines[2]), "Signal: %.1f HDOP", hdop);
  }
  ptrs[0] = lines[0]; ptrs[1] = lines[1]; ptrs[2] = lines[2];
  display_->drawMenuLines("GPS MONITOR (BACK)", ptrs, 3, -1);
}

void UiMenu::handleDiagGps(ButtonEvent evt) {
  if (evt == BTN_EVENT_BACK || evt == BTN_EVENT_SELECT) goTo(SCR_DIAG_MENU);
}

void UiMenu::renderDiagBrightness() {
  char line[24];
  snprintf(line, sizeof(line), "Brightness: %u", display_->getBrightness());
  const char *ptrs[1] = { line };
  display_->drawMenuLines("BRIGHTNESS", ptrs, 1, 0);
}

void UiMenu::handleDiagBrightness(ButtonEvent evt) {
  uint8_t b = display_->getBrightness();
  switch (evt) {
    case BTN_EVENT_UP:
      display_->setBrightness((b >= 250) ? 255 : b + 5);
      break;
    case BTN_EVENT_DOWN:
      display_->setBrightness((b <= 6) ? 1 : b - 5);
      break;
    case BTN_EVENT_SELECT:
    case BTN_EVENT_BACK:
      goTo(SCR_DIAG_MENU);
      break;
    default: break;
  }
}

void UiMenu::renderDiagVolume() {
  char line[24];
  snprintf(line, sizeof(line), "Volume: %u%%", buzzers_->volume());
  const char *ptrs[1] = { line };
  display_->drawMenuLines("VOLUME (SEL=TEST)", ptrs, 1, 0);
}

void UiMenu::handleDiagVolume(ButtonEvent evt) {
  uint8_t v = buzzers_->volume();
  switch (evt) {
    case BTN_EVENT_UP: buzzers_->setVolume(v >= 95 ? 100 : v + 5); break;
    case BTN_EVENT_DOWN: buzzers_->setVolume(v <= 5 ? 0 : v - 5); break;
    // SELECT plays a test tone at the current volume.
    case BTN_EVENT_SELECT: buzzers_->requestTestBeep(); break;
    case BTN_EVENT_BACK: goTo(SCR_DIAG_MENU); break;
    default: break;
  }
}

// Wi-Fi & Cloud status: which hotspot, the IP, and whether Supabase check-ins work.
void UiMenu::renderDiagWifi() {
  char lines[4][24];
  const char *ptrs[4];
  char ssid[33], ip[16];
  network_->ssid(ssid, sizeof(ssid));
  network_->ipString(ip, sizeof(ip));
  snprintf(lines[0], sizeof(lines[0]), "Net: %s", ssid);
  if (network_->isConnected()) snprintf(lines[1], sizeof(lines[1]), "IP: %s", ip);
  else snprintf(lines[1], sizeof(lines[1]), "Connecting...");
  switch (cloud_->state()) {
    case CLOUD_NO_WIFI: snprintf(lines[2], sizeof(lines[2]), "Cloud: no Wi-Fi"); break;
    case CLOUD_CONNECTING: snprintf(lines[2], sizeof(lines[2]), "Cloud: connecting"); break;
    case CLOUD_OK:
      snprintf(lines[2], sizeof(lines[2]), "Cloud: OK %lds", (long)cloud_->secondsSinceSync());
      break;
    case CLOUD_ERROR: snprintf(lines[2], sizeof(lines[2]), "Cloud: ERROR"); break;
    case CLOUD_AUTH_ERROR: snprintf(lines[2], sizeof(lines[2]), "Cloud: BAD KEY"); break;
  }
  snprintf(lines[3], sizeof(lines[3]), network_->isSetupApActive() ? "Setup: 192.168.4.1"
                                                                   : "Setup AP: off");
  for (uint8_t i = 0; i < 4; i++) ptrs[i] = lines[i];
  display_->drawMenuLines("WI-FI (BACK)", ptrs, 4, -1);
}

void UiMenu::handleDiagWifi(ButtonEvent evt) {
  if (evt == BTN_EVENT_BACK || evt == BTN_EVENT_SELECT) goTo(SCR_DIAG_MENU);
}
