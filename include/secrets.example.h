#pragma once
// Copy to include/secrets.h (ignored by Git) and set the secret used when registering the
// clock in public.devices (see README "Supabase setup").
#define CHRONOS_DEVICE_KEY "CHANGE-ME-device-secret"

// Password of the hotspot the clock joins (WIFI_DEFAULT_SSID in config.h).
#define WIFI_DEFAULT_PASSWORD "CHANGE-ME-hotspot-password"
// Password of the clock's own Chronos-Setup network: 8+ characters (WPA2).
#define WIFI_SETUP_AP_PASSWORD "CHANGE-ME-setup-password"
