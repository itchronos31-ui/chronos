#pragma once

#include <Arduino.h>
#include <Preferences.h>
#include "config.h"

// Runtime-editable display name of the lab ("COMLAB 1" by default), shown in the clock
// footer and the button menu, and editable from the Android app (synced from Supabase).
// Thread-safe: the cloud sync task writes while the Core-1 UI task reads every frame.
class LabName {
public:
  void begin();

  // Copies the name into out (always NUL-terminated).
  void get(char *out, size_t outLen) const;

  // Trims and stores the name (persists to NVS). Returns false if it ends up empty.
  bool set(const char *name);

private:
  char name_[LAB_NAME_MAX_LEN + 1];
  Preferences prefs_;
  mutable SemaphoreHandle_t mutex_ = nullptr;
};
