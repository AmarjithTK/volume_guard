# Volume Guard — All Bugs Found + Fix Plan

## Bug 1 (Critical): Enforcement Never Runs for Volume

**Location:** [`VolumeControllerService.kt`](android/app/src/main/kotlin/com/atherpulse/volumeguard/VolumeControllerService.kt:316)

**Root cause:** `checkAndEnforceLocks()` is only called when `SettingsObserver.onChange` fires. This observer watches `Settings.System.CONTENT_URI`. But **volume changes via `AudioManager.setStreamVolume()` do NOT modify `Settings.System`** — they go directly to the audio HAL. So the ContentObserver never fires → enforcement never runs → limiters do nothing.

**Fix:** Add a periodic Handler-based timer (every 1.5s) that runs `checkAndEnforceLocks()` independently of the ContentObserver.

---

## Bug 2 (Critical): No Initial Enforcement on Service Start

**Location:** [`VolumeControllerService.kt`](android/app/src/main/kotlin/com/atherpulse/volumeguard/VolumeControllerService.kt:43)

**Root cause:** `onServiceConnected()` registers receivers and the observer, but never calls `checkAndEnforceLocks()` initially. Even if the timer from Bug 1 is added, the first enforcement won't happen until the timer fires.

**Fix:** Call `checkAndEnforceLocks()` and `broadcastCurrentVolumes()` at the end of `onServiceConnected()`.

---

## Bug 3 (Critical): Battery Optimization Kills the Service

**Location:** Everywhere — service runs in background, Android may kill it.

**Root cause:** On Android 6+, the system puts apps to sleep when not foreground. The background service gets killed. No battery optimization exemption is requested anywhere.

**Fix:** 
- Add `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` permission to manifest
- Add `hasBatteryExemption` and `requestBatteryExemption` method channel handlers in MainActivity
- Add a persistent banner card in Flutter UI if battery optimization is active

---

## Bug 4 (Functional): Wrong Slider — Need RangeSlider

**Location:** [`lib/main.dart`](lib/main.dart:314)

**Issue:** Currently using single max-value slider. User needs RangeSlider with min AND max per volume limiter.

**Fix:** Revert to RangeSlider widget with `media_vol_min`/`media_vol_max` keys. Bluetooth and Brightness stay max-only.

---

## Bug 5 (Potential False-Negative): Accessibility Check Format Wrong

**Location:** [`MainActivity.kt`](android/app/src/main/kotlin/com/atherpulse/volumeguard/MainActivity.kt:42)

**Current code:**
```kotlin
val isEnabled = enabledServices?.contains(packageName + "/.VolumeControllerService") == true
```
This checks for `com.atherpulse.volumeguard/.VolumeControllerService`.

**Problem:** Android stores the full class path in `ENABLED_ACCESSIBILITY_SERVICES` as:
```
com.atherpulse.volumeguard/com.atherpulse.volumeguard.VolumeControllerService
```
The substring `/.` does NOT match `/com.` — so the check would return `false` even when the service IS enabled.

**Fix:** Use `contains("$packageName.VolumeControllerService")` — the fully-qualified class name is always a substring of whatever format the system stores.

---

## Fix Plan Summary

| # | Fix | File | Change |
|---|-----|------|--------|
| 1 | Periodic enforcement timer | `VolumeControllerService.kt` | Add `enforceHandler` + `enforceRunnable` running every 1500ms |
| 2 | Initial enforcement | `VolumeControllerService.kt` | Call `checkAndEnforceLocks()` at end of `onServiceConnected()` |
| 3 | Battery optimization | `AndroidManifest.xml`, `MainActivity.kt`, `lib/main.dart` | Permission + method channel + UI banner |
| 4 | RangeSlider revert | `lib/main.dart`, `VolumeControllerService.kt` | Min+max for each volume limiter |
| 5 | Accessibility check fix | `MainActivity.kt` | Change `/.Volume` to `.Volume` in contains check |

```mermaid
flowchart TD
    subgraph "Fixed Enforcement Flow"
        A[Service Starts] --> B[onServiceConnected]
        B --> C[Register receivers + observer]
        C --> D[Initial checkAndEnforceLocks] -->|BUG 2 FIX| E[Timed enforcement every 1.5s]
        E -->|BUG 1 FIX| F{Volume exceeded?}
        F -->|Yes| G[Clamp volume]
        F -->|No| H[Wait 1.5s]
        H --> E
        C --> I[ContentObserver fires for brightness]
        I --> J[checkAndEnforceLocks]
        J --> F
    end
```
