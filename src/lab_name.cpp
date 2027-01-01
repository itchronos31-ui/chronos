#include "lab_name.h"

// Same NVS key the two-lab firmware used for Comlab 1, so a saved name carries over.
static const char *kLabNameKey = "lab1name";

void LabName::begin() {
  mutex_ = xSemaphoreCreateMutex();
  prefs_.begin(NVS_NAMESPACE, false);
  String s = prefs_.getString(kLabNameKey, LAB_FOOTER_TEXT);
  strlcpy(name_, s.length() ? s.c_str() : LAB_FOOTER_TEXT, sizeof(name_));
  prefs_.remove("lab2name"); // left over from the two-lab firmware
  prefs_.end();
}

void LabName::get(char *out, size_t outLen) const {
  if (outLen == 0) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  strlcpy(out, name_, outLen);
  xSemaphoreGive(mutex_);
}

bool LabName::set(const char *name) {
  if (!name) return false;

  // Trim surrounding whitespace and drop non-printable characters (the panel font is ASCII).
  char clean[LAB_NAME_MAX_LEN + 1];
  size_t n = 0;
  while (*name == ' ') name++;
  for (; *name && n < LAB_NAME_MAX_LEN; name++) {
    if (*name >= 0x20 && *name < 0x7F) clean[n++] = *name;
  }
  while (n > 0 && clean[n - 1] == ' ') n--;
  clean[n] = '\0';
  if (n == 0) return false;

  xSemaphoreTake(mutex_, portMAX_DELAY);
  strlcpy(name_, clean, sizeof(name_));
  xSemaphoreGive(mutex_);

  prefs_.begin(NVS_NAMESPACE, false);
  prefs_.putString(kLabNameKey, clean);
  prefs_.end();
  return true;
}
