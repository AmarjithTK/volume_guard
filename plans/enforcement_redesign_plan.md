# Volume Guard - Enforcement Layer Redesign Plan

## Overview

Complete redesign of the enforcement layer to split combined streams, add two-stage Bluetooth protection, fix brightness mapping, and restructure the settings UI. Three files will be modified and one may need a permission addition.

---

## Files to Modify

| File | Changes |
|------|---------|
| `lib/main.dart` | Complete UI restructuring |
| `android/app/src/main/kotlin/.../VolumeControllerService.kt` | Major enforcement logic changes |
| `android/app/src/main/kotlin/.../MainActivity.kt` | Add call volume to EventChannel |
| `android/app/src/main/AndroidManifest.xml` | Add BLUETOOTH_CONNECT permission |

---

## Approved Decisions

| Question | Decision |
|----------|----------|
| Notification actions | Keep 3 toggles: Media, Call/Ringtone (combined), Bluetooth (continuous) |
| BLUETOOTH_CONNECT | Add permission for A2DP/SCO detection |
| Adaptive brightness | Disable limiter when AUTO mode detected, warn user in UI |

---

## Data Model Changes

### Current SharedPrefs Keys (to be removed)
```
media_lock_min, media_lock_max, media_lock_enabled
ring_lock_min, ring_lock_max, ring_lock_enabled
alarm_lock_min, alarm_lock_max, alarm_lock_enabled
notif_lock_min, notif_lock_max, notif_lock_enabled
brightness_min_value, brightness_max_value, brightness_min_lock_enabled
bt_lock_enabled, bt_launch_volume
```

### New SharedPrefs Keys
```
# Volume Limiters (each: enabled bool + maxPercent int)
media_vol_enabled       # bool
media_vol_max           # int 0-100
call_vol_enabled        # bool
call_vol_max            # int 0-100
ring_vol_enabled        # bool
ring_vol_max            # int 0-100
notif_vol_enabled       # bool
notif_vol_max           # int 0-100
alarm_vol_enabled       # bool
alarm_vol_max           # int 0-100

# Bluetooth Protection - Stage A
bt_startup_enabled      # bool
bt_startup_volume       # int 0-100 (default 30)
bt_startup_duration     # int seconds (default 5)

# Bluetooth Protection - Stage B
bt_continuous_enabled   # bool
bt_continuous_max_vol   # int 0-100 (default 60)

# Display
brightness_enabled      # bool
brightness_max          # int 0-100

# Existing (keep)
master_service_enabled  # bool
```

---

## Detailed Change Breakdown

### Part 1: Split Calls and Ringtones

**Current state:** `STREAM_RING` controls both calls and ringtones via a single RangeSlider card.

**Required state:**
- `STREAM_VOICE_CALL` → "Call Volume Limiter" card (enable toggle + max % slider)
- `STREAM_RING` → "Ringtone Volume Limiter" card (enable toggle + max % slider)

**Changes needed:**

| # | Location | Change |
|---|----------|--------|
| 1.1 | `VolumeControllerService.kt` | Add `checkStream(STREAM_VOICE_CALL, ...)` alongside existing `checkStream(STREAM_RING, ...)` |
| 1.2 | `VolumeControllerService.kt` | Add "call" to `broadcastCurrentVolumes()` using `STREAM_VOICE_CALL` |
| 1.3 | `VolumeControllerService.kt` | Update notification: replace single "Ring" toggle with "Call/Ringtone" combined toggle |
| 1.4 | `MainActivity.kt` | Add "call" float extra to EventChannel broadcast map |
| 1.5 | `lib/main.dart` | Replace `_ringRange` card with two separate `_limiterCard` widgets: one for Call, one for Ringtone |
| 1.6 | `lib/main.dart` | Add `_liveCall` variable, update EventChannel listener |

---

### Part 2: Bluetooth Two-Stage Protection

**Current state:** Single `_singleCard` for "Initial Connect Limit" with one volume value and one BT lock toggle.

**Required state: Two separate cards with independent logic.**

#### Stage A — Startup Protection
- On Bluetooth device connects (`ACTION_ACL_CONNECTED` / `ACTION_HEADSET_PLUG`):
  1. Force volume to configured startup level
  2. Keep enforcing for configured duration (default 5s)
  3. Release startup lock automatically

#### Stage B — Continuous Bluetooth Limiter
- Active when Bluetooth A2DP or SCO devices are connected
- Continuously clamps media volume to configured max
- Independent of Stage A

---

### Part 3+4: Brightness Limiter Fix + Reimplementation

**Required state:**
- Single `maxBrightnessPercent` value (no min)
- `ContentObserver` on `SCREEN_BRIGHTNESS` specifically
- Adaptive brightness detection: when AUTO mode is ON, disable limiter and flag to Flutter UI to show warning

---

### Part 5: Settings UI Restructure

**New layout:**

```
VOLUME LIMITERS
→ Media Volume Limiter (toggle + max % slider)
→ Call Volume Limiter (toggle + max % slider)       ← NEW
→ Ringtone Volume Limiter (toggle + max % slider)   ← NEW (split from calls)
→ Notification Volume Limiter (toggle + max % slider)
→ Alarm Volume Limiter (toggle + max % slider)

BLUETOOTH PROTECTION
→ Bluetooth Startup Protection (toggle + startup vol + duration)   ← NEW
→ Bluetooth Continuous Limiter (toggle + max bt vol)               ← NEW

DISPLAY
→ Brightness Limiter (toggle + max % + adaptive warning)           ← Changed
```

---

## EventChannel Updates

`broadcastCurrentVolumes()` now sends:
```
music, call, ring, alarm, notification, brightness (floats)
media_enabled, call_enabled, ring_enabled, notif_enabled, alarm_enabled,
brightness_enabled, bt_startup_enabled, bt_continuous_enabled (bools)
brightness_auto_mode (bool) — when adaptive brightness is ON
```

---

## Notification Redesign

3 notification action buttons:
1. **"Media"** toggle → flips `media_vol_enabled`
2. **"Ring"** toggle → flips `ring_vol_enabled` (covers both call ringtone and ringer)
3. **"Bluetooth"** toggle → flips `bt_continuous_enabled`

---

## Implementation Order

1. **Data model + SharedPrefs keys** — Define new keys, update `_initPrefs` in Flutter, update all reads/writes in service
2. **Volume stream split** — Add `STREAM_VOICE_CALL`, separate from `STREAM_RING` in both Flutter and service
3. **Bluetooth Stage A** — Startup protection with timer
4. **Bluetooth Stage B** — Continuous limiter with device type detection
5. **Brightness reimplementation** — Single max value, adaptive brightness detection
6. **UI restructure** — New card layout with sections
7. **Notification update** — New toggle actions
8. **EventChannel sync** — Ensure all new keys are broadcast and received
