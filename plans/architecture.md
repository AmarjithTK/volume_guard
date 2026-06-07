# Volume Guard — Architecture v2

## Overview

Volume Guard is a Flutter + Android native app that enforces user-configured volume and brightness limits. It runs a foreground service that reacts to volume/brightness changes **immediately** (event-driven) with a **500ms watchdog timer** as a safety fallback.

---

## Core Architecture

```text
                   Flutter (Config UI only)
                      │
                      ├── SharedPreferences (persistence)
                      │
                      └── Intent Config Push
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│              VolumeControllerService                        │
│                                                             │
│  ┌──────────────────────────┐  ┌────────────────────────┐  │
│  │  LimiterConfig (in-mem)  │  │  SharedPreferences     │  │
│  │  @Volatile data class   │  │  (fallback on boot)    │  │
│  └──────────────────────────┘  └────────────────────────┘  │
│                                                             │
│  ┌────────────────── ENFORCEMENT TRIGGERS ───────────────┐  │
│  │                                                       │  │
│  │  1. VolumeObserver (Settings.System.CONTENT_URI)     │  │
│  │     → Fires immediately when volume changes          │  │
│  │                                                       │  │
│  │  2. BrightnessObserver (SCREEN_BRIGHTNESS)            │  │
│  │     → Fires immediately when brightness changes      │  │
│  │                                                       │  │
│  │  3. BluetoothReceiver (ACTION_ACL_CONNECTED/DISCON)  │  │
│  │     → Fires on BT device connect/disconnect          │  │
│  │                                                       │  │
│  │  4. AudioDeviceCallback (onAudioDevicesAdded/Removed)│  │
│  │     → Catches modern BT: TWS, LE Audio, multipoint  │  │
│  │                                                       │  │
│  │  5. Watchdog Timer (500ms)                            │  │
│  │     → Safety fallback if observer/receiver missed     │  │
│  └───────────────────────────────────────────────────────┘  │
│                       │                                      │
│                       ▼                                      │
│              checkAndEnforceLocks()                          │
│                       │                                      │
│                       ▼                                      │
│              AudioManager.setStreamVolume()                  │
│              Settings.System.putInt(SCREEN_BRIGHTNESS)       │
│                       │                                      │
│                       ▼                                      │
│              broadcastCurrentVolumes()                       │
│              (only if values changed)                        │
│                       │                                      │
│                       ▼                                      │
│              Broadcast → MainActivity → EventChannel → Flutter│
└─────────────────────────────────────────────────────────────┘
```

---

## LimiterConfig Data Class

```kotlin
@Volatile
private var config = LimiterConfig()
```

```kotlin
data class LimiterConfig(
    var masterEnabled: Boolean = false,
    var version: Long = 0,

    // Volume Limiters
    var mediaEnabled: Boolean = false,
    var mediaMin: Int = 0,
    var mediaMax: Int = 100,

    var callEnabled: Boolean = false,
    var callMin: Int = 0,
    var callMax: Int = 100,

    var ringEnabled: Boolean = false,
    var ringMin: Int = 0,
    var ringMax: Int = 100,

    var notifEnabled: Boolean = false,
    var notifMin: Int = 0,
    var notifMax: Int = 100,

    var alarmEnabled: Boolean = false,
    var alarmMin: Int = 0,
    var alarmMax: Int = 100,

    // Bluetooth Stage A — Startup Protection
    var btStartupEnabled: Boolean = false,
    var btStartupVolume: Int = 30,
    var btStartupDuration: Int = 5,

    // Bluetooth Stage B — Continuous Limiter
    var btContinuousEnabled: Boolean = false,
    var btContinuousMaxVol: Int = 60,

    // Display
    var brightnessEnabled: Boolean = false,
    var brightnessMax: Int = 100,
)
```

---

## Enforcement Flow (Event-Driven)

```text
Trigger Fires
    │
    ▼
checkAndEnforceLocks()
    │
    ├── Read config from in-memory LimiterConfig object
    │   (instant, no disk I/O, no SharedPreferences)
    │
    ├── For each enabled limiter:
    │   ├── Get current value (volume from AudioManager, brightness from Settings)
    │   ├── Compare against config min/max bounds
    │   └── Clamp if out of bounds via AudioManager.setStreamVolume()
    │
    └── broadcastCurrentVolumes() → only if values actually changed
```

---

## Service Lifecycle

### onCreate()
```
Register VolumeObserver (Settings.System.CONTENT_URI)
Register BrightnessObserver (SCREEN_BRIGHTNESS)
Register BluetoothReceiver (ACTION_ACL_CONNECTED/DISCONNECTED, HEADSET_PLUG)
Register AudioDeviceCallback (onAudioDevicesAdded/Removed)
Register actionReceiver (notification toggles)
Start foreground notification
Schedule initial enforcement (200ms delay)
Start 500ms watchdog timer
```

### onStartCommand(intent)
```
if intent contains "update_config" action:
    Parse ALL config values from intent extras
    Store in LimiterConfig (in-memory)
    Update SharedPreferences (persistence fallback)
    Log "Config updated v$version"

Return START_STICKY
```

### onDestroy()
```
Unregister all observers
Unregister all receivers
Stop watchdog timer
```

### BOOT_COMPLETED Receiver
```
Load SharedPreferences
If masterEnabled == true:
    Start service → onCreate() → timer starts
```

### PACKAGE_REPLACED Receiver
```
After app update:
    Start service → ensures timer keeps running after update
```

---

## Enforcement Triggers (Priority Order)

| # | Trigger | Latency | Purpose |
|---|---------|---------|---------|
| 1 | VolumeObserver | ~50ms | Catch hardware button presses, UI volume changes |
| 2 | BrightnessObserver | ~50ms | Catch slider drags, auto-brightness changes |
| 3 | BluetoothReceiver | ~100ms | BT device connect/disconnect → startup protection |
| 4 | AudioDeviceCallback | ~100ms | Modern BT audio devices (TWS, LE Audio, multipoint) |
| 5 | Watchdog Timer (500ms) | 500ms | Safety net if any observer/receiver missed an event |

---

## Config Push (Flutter → Service)

Every time the user changes any slider or toggle:

```dart
void _pushConfigToService() {
    final intent = Intent()
        .setAction("update_config")
        .putExtra("version", ++_configVersion)
        .putExtra("masterEnabled", _isServiceEnabled)
        .putExtra("mediaEnabled", _mediaEnabled)
        .putExtra("mediaMin", _mediaMin.toInt())
        .putExtra("mediaMax", _mediaMax.toInt())
        .putExtra("callEnabled", _callEnabled)
        .putExtra("callMin", _callMin.toInt())
        .putExtra("callMax", _callMax.toInt())
        .putExtra("ringEnabled", _ringEnabled)
        .putExtra("ringMin", _ringMin.toInt())
        .putExtra("ringMax", _ringMax.toInt())
        .putExtra("notifEnabled", _notifEnabled)
        .putExtra("notifMin", _notifMin.toInt())
        .putExtra("notifMax", _notifMax.toInt())
        .putExtra("alarmEnabled", _alarmEnabled)
        .putExtra("alarmMin", _alarmMin.toInt())
        .putExtra("alarmMax", _alarmMax.toInt())
        .putExtra("btStartupEnabled", _btStartupEnabled)
        .putExtra("btStartupVolume", _btStartupVolume.toInt())
        .putExtra("btStartupDuration", _btStartupDuration.toInt())
        .putExtra("btContinuousEnabled", _btContinuousEnabled)
        .putExtra("btContinuousMaxVol", _btContinuousMaxVol.toInt())
        .putExtra("brightnessEnabled", _brightnessEnabled)
        .putExtra("brightnessMax", _brightnessMax.toInt());
    _channel.invokeMethod('updateLimiterConfig', {
        // pass map of values
    });
}
```

Then MainActivity receives it and forwards:

```kotlin
"updateLimiterConfig" -> {
    val intent = Intent(this, VolumeControllerService::class.java)
    intent.action = "update_config"
    // copy all map entries to intent extras
    startService(intent)
    result.success(null)
}
```

---

## Broadcast Optimization

Only broadcast to Flutter when values actually change:

```kotlin
private var lastMusicVolume = -1f
private var lastBrightness = -1f

private fun broadcastCurrentVolumes() {
    val currentMusic = streamPct(AudioManager.STREAM_MUSIC)
    val currentBrightness = getBrightnessPct()

    if (currentMusic == lastMusicVolume && currentBrightness == lastBrightness) {
        return // nothing changed, skip broadcast
    }

    lastMusicVolume = currentMusic
    lastBrightness = currentBrightness
    // ... send broadcast
}
```

This reduces EventChannel chatter by ~90% (only broadcasts on actual change).

---

## Bluetooth Improvements

### Keep existing: ACTION_ACL_CONNECTED/DISCONNECTED
For standard BT device connect/disconnect events.

### Add: AudioDeviceCallback
```kotlin
audioManager.registerAudioDeviceCallback(object : AudioDeviceCallback() {
    override fun onAudioDevicesAdded(addedDevices: Array<AudioDeviceInfo>) {
        if (addedDevices.any { isBluetoothDevice(it) }) {
            handleBluetoothConnected()
        }
    }
    override fun onAudioDevicesRemoved(removedDevices: Array<AudioDeviceInfo>) {
        if (btStartupActive && removedDevices.any { isBluetoothDevice(it) }) {
            btStartupActive = false
            startupHandler.removeCallbacks(startupRunnable)
        }
    }
}, null)
```

---

## Service Survival

| Mechanism | Purpose |
|-----------|---------|
| `START_STICKY` | Android auto-restart if killed |
| Foreground notification | Prevents normal process death |
| Battery optimization exemption | Prevents manufacturer kill (Xiaomi, Oppo, etc.) |
| `BOOT_COMPLETED` receiver | Restart after phone reboot |
| `PACKAGE_REPLACED` receiver | Restart after app update |

---

## Files to Change/Add

| File | Change |
|------|--------|
| `VolumeControllerService.kt` | Major rewrite: add AudioDeviceCallback, VolumeObserver, 500ms timer, LimiterConfig data class, config from intent |
| `MainActivity.kt` | Add `updateLimiterConfig` method channel handler |
| `AndroidManifest.xml` | Add BOOT_COMPLETED + PACKAGE_REPLACED receiver declarations |
| `lib/main.dart` | Add `_pushConfigToService()` + `_configVersion` counter. Remove reset from master toggle. Call `_pushConfigToService()` on every slider/toggle change. |
| `AndManifest` | Add new file for boot receiver Kotlin class |
| `BootReceiver.kt` | NEW: handles BOOT_COMPLETED + PACKAGE_REPLACED → starts service if master enabled |

## Implementation Order

1. Add `LimiterConfig` data class to `VolumeControllerService.kt`
2. Add intent-based config update in `onStartCommand()`
3. Add `AudioDeviceCallback` in `onCreate()`
4. Change timer from 1500ms → 500ms
5. Add broadcast optimization (skip if values unchanged)
6. Add `updateLimiterConfig` handler in `MainActivity.kt`
7. Add `_pushConfigToService()` in `lib/main.dart`
8. Remove reset from master toggle
9. Create `BootReceiver.kt`
10. Update `AndroidManifest.xml` with receiver declarations
