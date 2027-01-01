# Comlab Matrix Alarm System

Precision-synchronized laboratory clock and bell system for **Computer Lab 1**, built on a
classic **ESP32 WROOM-32**, one **HUB75** RGB matrix display (128x64), a PAM8403 amplifier
driving one speaker, a
**DS3231** RTC, **NEO-6M/7M/8M** GPS time sync, and 4-button on-screen navigation.

The clock joins a **Wi-Fi hotspot** (a phone hotspot or the lab router) and syncs with
**Supabase**, which holds the user accounts, roles, alarm schedule and activity history. People
manage everything from the **Chronos Android app** (Flutter, in `app/`):

- **Administrators** create users (faculty, staff, any role they type in), edit or deactivate
  them, see the **activity history** of who did what and when, and change device settings.
- **Every user** can add, edit, turn on/off and delete alarm schedules.

```
 Android app ──HTTPS──▶  Supabase  ◀──HTTPS (every 15 s)── Chronos clock ──Wi-Fi──▶ hotspot
 (any network)       auth · alarms · history                keeps the schedule in flash,
                                                          rings offline, reports rings
```

## System Setup

### 1. Supabase

1. Create a project at [supabase.com](https://supabase.com).
2. **Run the database migration**: open *SQL Editor*, paste
   each file in `supabase/migrations/`, oldest first, and run it (or `supabase db push` with the
   Supabase CLI). This creates the tables, the row-level security rules, the history triggers and
   the clock's `device_sync()` function.
3. **Deploy the user-management function** (creating logins needs the service key, so the app
   calls this instead of holding it):
   ```sh
   supabase login
   supabase link --project-ref YOUR-PROJECT-REF
   supabase functions deploy admin-users
   ```
4. **Turn off public sign-ups**: *Authentication → Sign In / Providers → Email*: disable "Allow new
   users to sign up" and "Confirm email". Accounts are created only by an administrator.
5. **Create the first administrator**: *Authentication → Users → Add user*, email
   `admin@chronos.local` (any password, 6+ characters), tick *Auto Confirm User*. The first
   `@chronos.local` account becomes the administrator automatically; log in to the app as
   `admin`. Create everyone else in the app: accounts made any other way start deactivated.
   Then, in the app's **Users** tab, create at least one **superintendent** (pick the
   *Superintendent* role or turn on *Superintendent (approves alarms)*). Until someone can
   approve, new and changed alarms wait and don't ring. The admin can also turn the switch on for
   their own account.
6. **Register the clock** (SQL Editor). Pick your own secret:
   ```sql
   insert into public.devices (id, name, key_hash)
   values ('comlab-clock-1', 'Comlab clock',
           extensions.crypt('your-device-secret', extensions.gen_salt('bf')));
   ```
7. Note the **Project URL** and the **anon / publishable key** (*Project Settings → API*).

**Upgrading from the two-lab version:** if you already ran an earlier copy of the migration
(with a `labs` table and a `lab` column on alarms), start the schema fresh: drop the Chronos
tables and functions (or reset the project's database) and run the current file. On the clock,
Comlab 1's alarms and name are kept; Comlab 2's stored alarms are deleted at first boot and the
clock re-uploads its alarms at its first check-in.

Usernames log in as `<username>@chronos.local` behind the scenes (no email is sent). To use
another domain, set `CHRONOS_EMAIL_DOMAIN` as an Edge Function secret and pass the same value to
the app with `--dart-define=CHRONOS_EMAIL_DOMAIN=...`.

### 2. Clock firmware

In `include/config.h` set:

| Setting | Value |
| :--- | :--- |
| `WIFI_DEFAULT_SSID` | The hotspot the clock should join (it needs internet through it) |
| `WIFI_DEFAULT_PASSWORD` | Its password. Goes in `include/secrets.h` |
| `WIFI_SETUP_AP_PASSWORD` | Your own password (8+ characters) for the clock's setup network. Goes in `include/secrets.h` |
| `SUPABASE_URL` / `SUPABASE_ANON_KEY` | From step 7 |
| `CHRONOS_DEVICE_ID` | The id from step 6 |
| `CHRONOS_DEVICE_KEY` | The secret from step 6. Goes in `include/secrets.h` (copy `include/secrets.example.h`), which Git ignores |

Then build and flash (see *Build & Flash* below). **Diagnostics → Wi-Fi & Cloud** on the panel
shows the network, IP and whether check-ins work (`Cloud: OK 3s` / `ERROR` / `BAD KEY`).

**Changing the hotspot without reflashing:** in the app, an administrator opens **Device → Change
clock Wi-Fi** next to the clock, enters the setup password (`WIFI_SETUP_AP_PASSWORD`) and picks a
network. The clock uses the [WiFiManager](https://github.com/tzapu/WiFiManager) library for this: it
opens a temporary network, **`Chronos-Setup`**, when the app asks or when it can't join its
hotspot for 30 s. The new password goes straight from the phone to the clock, and is saved only
once the clock has joined. Without the app, join `Chronos-Setup` and open `http://192.168.4.1`.

### 3. Android app

```sh
cd app
flutter build apk --release --split-per-abi \
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT-REF.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR-ANON-OR-PUBLISHABLE-KEY
```

Install `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` on the phones (or put the
values in `app/lib/config.dart` once instead of passing `--dart-define`). The release build is
signed with the keystore named in `app/android/key.properties` (ignored by Git). Keep a backup of
the keystore and its password: updates must be signed with the same key. The demo logins appear
only in debug builds.

The app works over any internet connection: it talks to Supabase, not to the clock directly.

| Tab | Who | What |
| :--- | :--- | :--- |
| Alarms | everyone | The schedule (live). Add, edit, delete (⋮ menu or swipe), switch on/off. Shows who last edited each alarm and whether it's approved, waiting or rejected. |
| Holidays (calendar button on Alarms) | everyone; admins and superintendents can change it | Days without bells, and a switch that pauses all bells. |
| Approvals | superintendent | Alarms waiting for approval, with a count badge. Approve, or reject with a reason. |
| Users | admin | Create users with a free-text role (Faculty, Staff...), full name, admin and superintendent flags; reset passwords, deactivate, delete. |
| History | admin | Live log of every action, filterable by user and searchable. |
| Device | admin | Clock status (online, time source, Wi-Fi), lab name, timezone, 12/24 h, brightness, volume, speaker test, set clock from phone. |
| Account | everyone | Change own password, log out. |

### Alarm approval

A **superintendent** (any user with *Superintendent (approves alarms)* turned on) approves the
schedule:

- An alarm **added** by anyone else (faculty, staff, admins without the flag, or the clock's
  buttons) is **waiting for approval** and **does not ring** until a superintendent approves it. The app shows "Waiting for approval - won't ring yet"; the panel shows `(wait)`.
- Changing the time, days, label, chime or ring length of an approved alarm sends the change for
  approval. **The approved version keeps ringing** until the change is approved, also if it's
  rejected. *Drop the change and keep the current bell* in the editor cancels it. The panel shows
  the approved version, marked `(chg)`. **Switching an alarm on or off keeps its approval.**
- **Rejected** new alarms stay in the list with the reason, never ring, and don't block their
  time for other alarms. Editing one resubmits it.
- Alarms a superintendent adds or edits are approved straight away.
- Deleting an alarm needs no approval (it's recorded in History).
- Approvals and rejections are recorded in History, e.g.
  `Rejected alarm 10:00 Fri "ASSEMBLY": No assembly this semester`.

### Holidays and pause

On a holiday, or while the bells are paused, nothing rings: the clock shows `NO BELLS` in turn
with the lab name, and History records `Not rung (holiday or paused)` for each skipped alarm. The
clock stores up to 40 upcoming holidays and the pause switch, so both work offline once received.

### Permissions and history

Permissions are enforced in the database (row-level security), not only in the app, so a user
can't reach admin data with a modified app. Deactivating a user blocks them immediately even if
they're still logged in.

History entries are written by database triggers and the admin function, so every change is
recorded no matter how it was made:

- alarm added / edited / turned on or off / deleted (with the user and their role), and
  approved or rejected by a superintendent
- users created, updated (role, admin, deactivated, password reset) or deleted
- lab renamed, timezone/format/brightness/volume changed, speaker tested, clock set
- logins, logouts, password changes
- from the clock: **alarm rang**, alarm stopped with the BACK button, and alarms edited on the
  button panel (recorded as user `panel`)

### Offline behaviour

The clock keeps the whole schedule in flash, so it rings normally without internet. Panel edits
made offline are uploaded at the next check-in (they're kept across reboots). Alarm-rang events
wait in RAM, so ones that happen offline are lost if the clock restarts before it reconnects.
An admin's settings change (brightness, volume...) is applied once. A value changed later on the
panel stays until an admin changes that setting in the app again.

**HTTPS note:** the clock verifies Supabase's certificate against the root certificates in
`include/root_ca.h`. If check-ins ever fail with a TLS error after Supabase changes certificate
provider, add the new root there and reflash.

## Hardware Wiring

### 1. HUB75 Display

One 128x64 display, connected with the 16-pin IDC ribbon:

```
ESP32  --(16-pin IDC)-->  [Panel] DATA-IN
```

- **One native 128x64 panel** (default config): chain length = 1.
- **Two 64x64 panels side by side** acting as one 128x64 display: set
  `USE_64X64_DUAL_PANELS 1` in `include/config.h` and chain them left -> right
  (ESP32 -> left panel DATA-IN, left DATA-OUT -> right DATA-IN).

All 14 HUB75 signal pins (R1/G1/B1/R2/G2/B2/A/B/C/D/E/LAT/OE/CLK), the speaker pin, the
DS3231 I2C bus, the GPS UART, and all 4 buttons are defined in `include/config.h`.

| Peripheral | Signal | ESP32 GPIO |
| :--- | :--- | :--- |
| HUB75 | R1 / G1 / B1 | 25 / 26 / 27 |
| HUB75 | R2 / G2 / B2 | 14 / 12 / 13 |
| HUB75 | A / B / C / D / E | 19 / 5 / 33 / 18 / 23 |
| HUB75 | LAT / OE / CLK | 15 / 32 / 4 |
| Speaker → PAM8403 L in | PWM | 2 |
| DS3231 RTC | SDA / SCL | 21 / 22 |
| GPS (UART1) | RX (ESP) / TX (ESP) | 34 / 17 |
| Buttons | UP / DOWN / SELECT / BACK | 35 / 36 / 39 / 0 |

**Why this layout looks unusual:** the HUB75 pins are this board's fixed wiring, given
as-is. Fitting everything else around them on a classic ESP32 (unlike the S3 this project
started on) runs into real constraints: GPIO 6-11 are permanently reserved for the internal
SPI flash, GPIO 1/3 are UART0 (Serial/programming), and GPIO 34/35/36/39 are **input-only**
(no internal pull-up/down, and they can't drive an output). After the 14 HUB75 pins there
were only 9 GPIOs left at all (GPIO16 is now spare since the second speaker was removed):

- **The speaker output** is on GPIO 2, feeding the PAM8403's L input. Wire it through a
  divider so the 3.3V PWM signal doesn't clip the amp's input:
  `GPIO --10k--+-- PAM8403 input`, with `+--1k-- GND` at the input (an optional 10nF from
  input to GND smooths the tone). Tie the PAM8403's GND to the ESP32's GND and power it from
  5V. GPIO2 is a boot-strapping pin; the 1k to GND holds it low at reset, which is the state
  it needs to boot.
- **GPS RX** landed on GPIO34 (input-only) since UART RX is pure input and can go on any
  GPIO via the ESP32's GPIO matrix; GPS TX needed a real output pin (17).
- **UP / DOWN / SELECT sit on input-only GPIOs 35/36/39** — since those have no internal
  pull resistor, `INPUT_PULLUP` in `button_manager.cpp` does nothing on them. **You need an
  external ~10kOhm pull-up resistor to 3.3V on each of these three buttons**, or they'll
  float and trigger randomly.
- **BACK is on GPIO0**, which does support the internal pull-up (same mechanism as this
  board's own BOOT button). Minor quirk: holding BACK while powering on will put the board
  into download mode instead of booting normally — same as holding BOOT.

If you change panels/boards again, re-derive this from scratch rather than assuming these
pins port cleanly — they're tightly fitted to what a bare WROOM-32 has left over.

### 2. Power

- HUB75 panels draw significant current (multiple amps at full white/brightness) — power
  them from a dedicated 5V supply sized for your panel count, **not** from the ESP32's
  onboard regulator. Share ground between the panel PSU and the ESP32.
- The DS3231 module's coin-cell battery keeps the RTC running through power loss.

## Clock Screen Layout

The 128x64 display is a fixed 3-row stack (top → bottom). The header text and default footer
are configured in `include/config.h` (`HEADER_MARQUEE_TEXT`, `HEADER_MARQUEE_SPEED_PX_PER_SEC`,
`LAB_FOOTER_TEXT`); the footer shows the lab name, which admins can change in the app.

```
+----------------------------------------------------------------+
|<== INFORMATION TECHNOLOGY                                      |  <- header, size 2, yellow, scrolling
|----------------------------------------------------------------|
|                        12:30                                   |  <- time, size 4, green
|----------------------------------------------------------------|
|                      COMLAB 1                            . .   |  <- footer, size 2, blue
+----------------------------------------------------------------+
```

The header is a continuously scrolling marquee, since `"INFORMATION TECHNOLOGY"` is too wide
to fit statically at size 2 on 128px. The two small dots (GPS lock and RTC present) sit in the
footer row's top-right corner, because the scrolling header text would keep covering dots
placed there.

**No AM/PM indicator**: the time digits themselves still respect the 12h/24h format setting
(e.g. `7:30` in 12h mode vs `19:30` in 24h mode), but AM/PM is not displayed anywhere on the
clock screen by design — `TimeManager::formatTimeParts()` still computes it internally
(`main.cpp` just doesn't forward it to `LabScreenData`) in case a future screen wants it back.

Seconds are intentionally dropped from the time — an `HH:MM:SS` string doesn't fit at size 4
on a 128px-wide panel; the full precision is still tracked internally and available via
`TimeManager::formatTime()`.

## Firmware Architecture

- **Core 0** (`timeAlarmTask`): GPS NMEA parsing, RTC read/write, alarm-schedule evaluation,
  and the speaker's non-blocking chime state machine. This is the time-critical path and
  never touches the display.
- **Core 1** (`uiDisplayTask`): button polling/debounce, menu navigation, and all HUB75 DMA
  rendering (double-buffered — a full frame is drawn off-screen then flipped).
- **Core 0** (`CloudTask`, low priority): Wi-Fi link + setup page (`WifiLink`) and the Supabase
  check-ins (`CloudSync`). One HTTPS request per check-in uploads panel edits and events,
  reports status, receives commands, and downloads the schedule only when its revision changed.
- Shared state (which lab's alarm is currently ringing, and its label) is protected by a
  FreeRTOS mutex.

### Time Sync Priority

**Nothing rings until the clock knows the real time.** Until then it shows `--:--`.

1. **GPS lock** (3+ satellites, valid date/time/HDOP) is authoritative whenever available,
   and periodically re-syncs the DS3231 RTC (every 5 minutes while locked).
2. **Internet:** every check-in with Supabase (15 s) brings the server time. It corrects the clock
   when it's 2 seconds or more off, and keeps the RTC right.
3. **DS3231 RTC** is used without GPS and internet — accurate to a few seconds per month. It's
   ignored after losing power, and after updating from firmware before 2.1, until GPS, the
   internet or a manual entry has set it.
4. **Manual entry** via the button menu is for a clock with none of these. GPS or the internet
   overrides it.

### Alarms

- 20 alarm slots, stored in flash (`Preferences`/NVS) and surviving power loss. Supabase is
  the source of truth: slots mirror the `alarms` table (`slot` 1-20), and the database assigns
  new alarms the lowest free slot.
- **No duplicate schedules:** an alarm is declined if another alarm is set for the same time on any of the same days (whether it's switched on or off). The database enforces
  this for every client; the app and the button panel check first and say which alarm clashes
  (`NOT SAVED / Same time as #3` on the panel). A clashing panel edit made while the clock was
  offline is skipped at the next check-in, the clock goes back to the cloud's version, and
  History records `Panel edit rejected`.
- Each alarm: enabled flag, time (HH:MM), day mask (individually toggleable Sun-Sat, with
  quick-cycle Weekdays/Daily presets), ring duration (5/10/15/30s or "until dismissed"),
  chime style, and a label chosen from class-period presets.
- Only **approved** alarms ring (see *Alarm approval*). Alarms edited on the button panel show
  `(wait)` (the version approved before keeps ringing) until a superintendent approves them in the app.
- Pressing **BACK/STOP** while an alarm is ringing silences it immediately.

### Buttons

| Button | GPIO | Function |
| :--- | :--- | :--- |
| UP | 35 * | Navigate up / increment value (auto-repeats when held) |
| DOWN | 36 * | Navigate down / decrement value (auto-repeats when held) |
| SELECT | 39 * | Enter menu / confirm / save |
| BACK/STOP | 0 | Back / exit menu / silence a ringing alarm |

\* Input-only GPIO — needs an external ~10kOhm pull-up resistor to 3.3V (see the HUB75
wiring section above).

From the clock screen, **SELECT** opens the main menu:
`<Lab name> Alarms → Time & Date → Diagnostics → Back to Clock`.
Diagnostics also has **Wi-Fi & Cloud** (network, IP, Supabase check-in status). Slots show
`(free)` when unused and `(off)` when an alarm exists but is switched off; editing a free slot and
leaving it OFF doesn't create an alarm.

## Toolchain Notes

- `platformio.ini` pins `platform = espressif32 @ 6.7.0` (arduino-esp32 2.x). An unpinned
  `espressif32` now resolves to a 3.x core, where the speaker code below doesn't compile.
- `platformio.ini` targets `board = esp32dev` (`espressif32` platform, `framework = arduino`)
  — a generic classic ESP32 WROOM-32 devkit. This board has no PSRAM and no native USB: it
  flashes and logs over an external USB-UART bridge chip (typically a CP2102/CH340,
  enumerating as a normal COM port) — no USB-CDC build flags are needed, unlike an ESP32-S3.
- The speaker driver (`src/buzzer_manager.cpp`) plays PWM square-wave tones, with volume set
  by the duty cycle (0-100%, saved; set it under Diagnostics → Volume on the panel or in the
  app's Device tab). It uses the classic **arduino-esp32 v2.x** LEDC tone API (`ledcSetup` /
  `ledcAttachPin` / `ledcWriteTone` / `ledcWrite`). If your
  resolved platform pulls in **arduino-esp32 core 3.x**, these calls have been replaced with
  a pin-based API (`ledcAttach(pin, freq, resolution)` / `ledcWriteTone(pin, freq)`); update
  `Buzzer::begin()` / `playNote()` / `silence()` accordingly if `pio run` reports them
  missing.
- The HUB75 driver library (`ESP32-HUB75-MatrixPanel-DMA` by mrfaptastic) is pulled directly
  from GitHub in `lib_deps` rather than a pinned registry version, since its API has moved
  quickly across releases. It auto-detects "original ESP32" at compile time from the target
  chip, using its I2S-DMA driver rather than the S3-specific GDMA/LCD-parallel one.

## Build & Flash

```sh
pio run                             # compile
pio run -t upload --upload-port COMx   # flash (adjust COMx to your board)
pio device monitor -p COMx -b 115200   # serial log
```

A CP2102/CH340-based board normally auto-resets into the bootloader on upload via its DTR/RTS
lines, so a manual BOOT-button press usually isn't needed (unlike some bare ESP32-S3 native-
USB boards). If `pio run -t upload` reports a boot-mode/connection error anyway, hold BOOT,
tap RESET, release BOOT, then retry.

## Verification Checklist

- [ ] `pio run` compiles with zero errors/warnings.
- [ ] The display shows the clock, scrolling header and lab name.
- [ ] GPS satellite icon lights green only once 3+ sats are locked; RTC icon reflects
      DS3231 presence.
- [ ] A due alarm plays on the speaker and shows the flashing banner.
- [ ] Power-cycling the board preserves all saved alarms and time/format settings.
- [ ] BACK/STOP silences a ringing alarm from the clock screen.
- [ ] Manual time entry works when GPS is unavailable and the RTC battery is dead/missing.
- [ ] Diagnostics → Wi-Fi & Cloud shows the hotspot IP and `Cloud: OK`.
- [ ] An alarm added in the app appears on the panel's slot list within ~15 s and rings.
- [ ] Editing a slot on the panel shows up in the app, with "panel" in the History tab.
- [ ] A Faculty user can manage alarms but has no Users/History/Device tabs.
- [ ] A Faculty user's new alarm shows "waiting" in the app and `(wait)` on the panel, and
      doesn't ring until a superintendent approves it in the Approvals tab.
- [ ] With no RTC battery, GPS or Wi-Fi the clock shows `--:--` and doesn't ring; once Wi-Fi
      connects, the right time appears within ~15 s.
- [ ] A Faculty user's change to an approved alarm leaves the old time ringing until approved.
- [ ] With today added as a holiday (or the bells paused), the panel shows `NO BELLS` and
      nothing rings, also after a restart without Wi-Fi.
- [ ] With the hotspot off, `Chronos-Setup` appears after 30 s.
- [ ] Device → Change clock Wi-Fi in the app moves the clock to another network, both while it's
      online and offline; a wrong password is reported and the old network still works.
