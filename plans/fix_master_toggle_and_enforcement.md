# Fix: Master Toggle State Persistence + Direct Enforcement Channel

## Issue 1: Master toggle resets sub-limiters
**Fix:** Remove the reset code in `_onMasterToggle(false)`. Sub-limiters keep their saved state. When master is OFF, they're greyed out (already implemented). When master is ON, they restore automatically from SharedPreferences.

## Issue 2: Enforcement not executing
**Root cause suspicion:** SharedPreferences disk I/O latency. The service reads from SharedPreferences, but Flutter writes might not be flushed to disk before the service reads. On fresh install or after config changes, the service sees stale/incorrect values.

**Fix:** Add a direct MethodChannel from Flutter → Service to push current config:
- `updateLimiterConfig(Map config)` — called every time user changes a slider/toggle
- Service stores in `ConcurrentHashMap` in memory
- Enforcement reads from in-memory map (instant, always current)
- SharedPreferences remains as backup/persistence

## Files to Change

| File | Change |
|------|--------|
| `lib/main.dart` | Remove reset in `_onMasterToggle(false)`. Add `_pushConfigToService()` method called on every slider/toggle change. |
| `VolumeControllerService.kt` | Add handler for `updateLimiterConfig` via `onStartCommand` intent extras. Store in memory `ConcurrentHashMap`. Enforcement reads from memory. |
| `MainActivity.kt` | No changes needed (method channel goes through service directly, or via MainActivity bridge) |

Actually, the simplest approach: use Intent extras with `startService()`.

When the user changes any config:
```kotlin
val intent = Intent(this, VolumeControllerService::class.java)
intent.putExtra("action", "update_config")
intent.putExtra("media_enabled", true)
intent.putExtra("media_min", 0)
intent.putExtra("media_max", 30)
// ... all config values
startService(intent)
```

In `VolumeControllerService.onStartCommand()`:
```kotlin
if (intent?.getStringExtra("action") == "update_config") {
    // Read all extras and update in-memory config
}
```

This way, every config change is pushed to the service immediately via Intent extras, which are available synchronously in `onStartCommand()`.

Combined with the periodic timer (which reads from both memory + SharedPreferences), enforcement always has the latest values.
