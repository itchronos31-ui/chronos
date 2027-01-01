#pragma once

#include <Arduino.h>

// =====================================================================================
// PANEL TOPOLOGY
// =====================================================================================
// One display: either ONE native 128x64 panel (default), or TWO 64x64 panels side by side
// acting as one 128x64 display (set USE_64X64_DUAL_PANELS to 1).
#if USE_64X64_DUAL_PANELS
#define PANEL_RES_X 64
#define PANEL_CHAIN_LEN 2
#else
#define PANEL_RES_X 128
#define PANEL_CHAIN_LEN 1
#endif
#define PANEL_RES_Y 64

#define LAB_WIDTH (PANEL_RES_X * PANEL_CHAIN_LEN) // 128
#define LAB_HEIGHT PANEL_RES_Y                    // 64
#define TOTAL_WIDTH LAB_WIDTH
#define TOTAL_HEIGHT LAB_HEIGHT

// Clock screen text: a scrolling header and the lab name as the footer. The footer text is
// only the default; the name can be changed from the Android app (synced from Supabase,
// stored in NVS).
#define HEADER_MARQUEE_TEXT "INFORMATION TECHNOLOGY"
#define HEADER_MARQUEE_SPEED_PX_PER_SEC 25
#define LAB_FOOTER_TEXT "COMLAB 1"
// Size-2 footer font is 12px per char, so 10 chars fill a 128px panel; 8 or fewer keeps the
// name clear of the GPS/RTC status dots in the footer's top-right corner.
#define LAB_NAME_MAX_LEN 10

// =====================================================================================
// GPIO PINOUT — classic ESP32 WROOM-32 (NOT the S3 variant this project started
// on)
// =====================================================================================
// HUB75 pins below are this board's actual wiring, given as-is. Everything else
// (speakers/RTC/GPS/buttons) had to be fitted into whatever classic-ESP32 GPIOs
// remained, under real hardware constraints a WROOM-32 imposes that didn't
// apply to the S3 build:
//   - GPIO 6-11 are wired to the internal SPI flash and are never usable for
//   anything else.
//   - GPIO 1/3 are UART0 TX/RX (Serial + the programming port) — left free of
//   peripherals.
//   - GPIO 34/35/36/39 are INPUT-ONLY: no internal pull-up/pull-down at all,
//   and they
//     cannot drive an output (so they can't drive a speaker).
//   - GPIO 0/2/15 are boot-strapping pins (sampled for boot mode at reset).
// After placing the 14 HUB75 pins, only {0, 2, 16, 21, 22, 34, 35, 36, 39} were
// left, plus 17 (freed by moving GPS RX onto an input-only pin): enough for the speaker
// output + I2C + UART + 4 buttons, with GPIO16 now spare (it drove the removed second
// speaker) — see the IMPORTANT notes below.

// --- HUB75 Matrix ---
#define PIN_R1 25
#define PIN_G1 26
#define PIN_B1 27
#define PIN_R2 14
#define PIN_G2 12
#define PIN_B2 13
#define PIN_A 19
#define PIN_B 5
#define PIN_C 33
#define PIN_D 18
#define PIN_E 23 // needed for 64-row scan panels (1/32 scan)
#define PIN_LAT 15
#define PIN_OE 32
#define PIN_CLK 4

// --- Speaker (PAM8403 amplifier, one channel) ---
// The pin outputs a PWM tone. Wire it through a divider so the 3.3V signal doesn't clip the
// amp's input (it reaches full output at well under 1V):
//   GPIO --[10k]--+-- PAM8403 L input
//                 +--[1k]-- GND      (optional 10nF from input to GND smooths the tone)
// and tie the PAM8403's GND to ESP32 GND. The 1k to GND also holds GPIO2 (a boot-strapping
// pin) LOW at reset, which is the state it needs.
#define PIN_SPEAKER 2 // -> PAM8403 L input

// --- RTC (DS3231) I2C --- (ESP32's conventional default I2C pins, unused by
// anything else)
#define PIN_I2C_SDA 21
#define PIN_I2C_SCL 22

// --- GPS (UART1) ---
// RX is on an input-only pin (34) — that's fine, UART RX is pure input and the
// ESP32's GPIO matrix can route it there freely. TX must be a normal GPIO since
// it's an output.
#define PIN_GPS_RX 34 // ESP32 RX <- GPS TX (input-only pin, OK for RX)
#define PIN_GPS_TX 17 // ESP32 TX -> GPS RX
#define GPS_BAUD 9600
// If no checksum-valid NMEA arrives, TimeManager cycles through these bauds on
// PIN_GPS_RX, then on PIN_GPS_TX as RX (covers TX/RX swapped at the module),
// until one works.
#define GPS_PROBE_BAUDS {9600, 38400, 115200, 57600, 4800}
#define GPS_PROBE_DWELL_MS                                                     \
  2500UL // time to listen on each baud/pin before moving on
#define GPS_LINK_LOST_MS                                                       \
  10000UL // no valid sentence this long = restart probing

// --- Buttons (active LOW) ---
// IMPORTANT: UP/DOWN/SELECT sit on input-only GPIOs (34-39 have no internal
// pull resistor at all), so `INPUT_PULLUP` in button_manager.cpp has no effect
// on them — each of these three needs an EXTERNAL ~10kOhm pull-up resistor
// to 3.3V, or the button will float and trigger randomly. BACK is on GPIO0,
// which supports the internal pull-up normally (same pin/mechanism as this
// board's own BOOT button — holding BACK while powering on will enter download
// mode instead of booting normally, a minor, well-known quirk of using GPIO0
// this way).
#define PIN_BTN_UP 35     // needs external 10k pull-up to 3.3V
#define PIN_BTN_DOWN 36   // needs external 10k pull-up to 3.3V
#define PIN_BTN_SELECT 39 // needs external 10k pull-up to 3.3V
#define PIN_BTN_BACK 0    // internal pull-up works (same as BOOT button)

// =====================================================================================
// DISPLAY
// =====================================================================================
#define DEFAULT_BRIGHTNESS 255 // 1-255 (~70%)
#define MATRIX_COLOR_DEPTH_BITS 6

// =====================================================================================
// TIME / TIMEZONE
// =====================================================================================
#define DEFAULT_UTC_OFFSET_MINUTES (8 * 60) // UTC+8
#define DEFAULT_USE_12H_FORMAT true
#define RTC_RESYNC_FROM_GPS_INTERVAL_MS                                        \
  (5UL * 60UL * 1000UL) // resync RTC from GPS every 5 min when locked
// GPS counts as locked only while fixed RMC sentences keep arriving; after this
// long with none (antenna lost sky, cable unplugged) the clock falls back to
// the RTC.
#define GPS_LOCK_TIMEOUT_MS 3000UL
// No GPS bytes for this long = module not talking (wiring/baud), shown as "NO
// DATA".
#define GPS_DATA_TIMEOUT_MS 2000UL
// Rejects receiver-default dates some modules emit before they've decoded the
// almanac.
#define GPS_MIN_VALID_YEAR 2024

// =====================================================================================
// ALARMS
// =====================================================================================
#define MAX_ALARMS 20
#define MAX_HOLIDAYS 40 // upcoming date ranges without bells (same limit in the database)
#define ALARM_LABEL_MAX_LEN 16

enum AlarmDayMask : uint8_t {
  DAY_SUN = 1 << 0,
  DAY_MON = 1 << 1,
  DAY_TUE = 1 << 2,
  DAY_WED = 1 << 3,
  DAY_THU = 1 << 4,
  DAY_FRI = 1 << 5,
  DAY_SAT = 1 << 6
};

#define DAYMASK_DAILY                                                          \
  (DAY_SUN | DAY_MON | DAY_TUE | DAY_WED | DAY_THU | DAY_FRI | DAY_SAT)
#define DAYMASK_WEEKDAYS (DAY_MON | DAY_TUE | DAY_WED | DAY_THU | DAY_FRI)

enum ChimeStyle : uint8_t {
  CHIME_WESTMINSTER = 0,
  CHIME_HIGH_FREQ_BELL = 1,
  CHIME_STANDARD_PULSE = 2,
  CHIME_DOUBLE_CHIME = 3,
  CHIME_STYLE_COUNT = 4
};

// 0 = ring until dismissed
#define ALARM_DURATION_OPTIONS_SEC {0, 5, 10, 15, 30}
#define ALARM_DURATION_OPTIONS_COUNT 5

// =====================================================================================
// SPEAKERS (PAM8403)
// =====================================================================================
// Speaker tones are ESP32 LEDC PWM square waves at the note frequency, fed to the PAM8403.
// Volume is set by the PWM duty cycle (a narrower pulse carries less energy at the note's
// pitch); 50% duty is the loudest.
#define SPEAKER_LEDC_RESOLUTION_BITS 10 // fixed: ledcWriteTone() always uses 10 bits
#define SPEAKER_LEDC_CHANNEL 0
#define DEFAULT_VOLUME_PERCENT 60 // 0-100, changeable from Diagnostics (panel or app)

// =====================================================================================
// BUTTONS
// =====================================================================================
#define BUTTON_DEBOUNCE_MS 30
#define BUTTON_REPEAT_DELAY_MS 500
#define BUTTON_REPEAT_INTERVAL_MS 120
#define BUTTON_SCAN_INTERVAL_MS                                                \
  5 // background scan rate; must be well under a quick tap
#define BUTTON_EVENT_QUEUE_LEN 8

// =====================================================================================
// WI-FI (station mode: the clock joins an existing hotspot / router)
// =====================================================================================
// The board connects to this network as a normal client (it needs internet through it to
// reach Supabase). Turn on a phone hotspot (or use the lab router) with these credentials, or
// give the clock a different network from the Android app (stored in NVS).
#define WIFI_DEFAULT_SSID "Chronos-Hotspot"
// WIFI_DEFAULT_PASSWORD is in secrets.h.
#define WIFI_HOSTNAME "chronos"
#define WIFI_TX_POWER WIFI_POWER_11dBm // lower = less supply sag; raise for more range
// If the hotspot can't be joined for this long, the WiFiManager setup network opens. Set the
// new network in the Android app (Device > Change clock Wi-Fi) or a browser at
// http://192.168.4.1. The board keeps retrying the hotspot meanwhile and closes the setup
// network once it's connected. The app looks for this exact SSID (app/lib/clock_wifi.dart).
#define WIFI_CONNECT_TIMEOUT_MS 30000UL
#define WIFI_SETUP_AP_SSID "Chronos-Setup"
// WIFI_SETUP_AP_PASSWORD is in secrets.h.

// =====================================================================================
// SUPABASE (cloud backend: users, roles, alarms, history)
// =====================================================================================
// The Android app works only through Supabase; the clock syncs with it over the hotspot's
// internet connection. Fill these in from your Supabase project (Settings -> API) and from
// the device row you created with supabase/migrations (see README "Supabase setup").
#define SUPABASE_URL "https://yxofthmildhbgoxbnfva.supabase.co"
#define SUPABASE_ANON_KEY "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inl4b2Z0aG1pbGRoYmdveGJuZnZhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTg3MzgwNzYsImV4cCI6MjExNDMxNDA3Nn0.AC7jm3j_5TeT5lmL18lq4VLRb4GcgExVVWADprutUew"
#define CHRONOS_DEVICE_ID "comlab-clock-1"
// CHRONOS_DEVICE_KEY (the clock's secret) and the Wi-Fi passwords live in secrets.h, which
// Git ignores.
#if !__has_include("secrets.h")
#error "Copy include/secrets.example.h to include/secrets.h and fill it in"
#endif
#include "secrets.h"
#include "root_ca.h" // verifies Supabase's HTTPS certificate
// How often the clock checks in. Each check-in is one HTTPS request: it uploads queued
// events/panel edits and downloads the schedule only if something changed.
#define CLOUD_SYNC_INTERVAL_MS 15000UL
// Panel edits and alarm rings waiting for upload while offline (kept in RAM; oldest dropped).
#define CLOUD_EVENT_QUEUE_LEN 24
#define CLOUD_EVENT_MAX_LEN 96
// Longest username the clock stores (as an alarm's "last edited by").
#define USERNAME_MAX_LEN 16

// =====================================================================================
// NVS
// =====================================================================================
#define NVS_NAMESPACE "chronos"
