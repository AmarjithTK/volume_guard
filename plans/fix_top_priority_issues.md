# Volume Guard Fix Plan: Top Priority Issues

Based on the deep analysis in `deep_analysis_volume_regulation_failure.md`, these are the most impactful issues to fix.

## Priority 1: Volume Oscillation Fix (P5)
**Issue**: Watchdog clamps every 500ms while user holds Volume Up → fight loop.

**Fix**: Add enforcement debounce + hysteresis in `VolumeControllerService.kt`:
- Track `lastEnforceTime` per stream
- Skip enforcement if < 1500ms since last clamp
- Only clamp if volume exceeds limit by > 1 step (hysteresis)

## Priority 2: Adaptive Polling (P3)
**Issue**: 500ms watchdog = 172k IPC calls/day, drains battery.

**Fix**: Three-tier adaptive interval:
- **Active** (100ms): For 2 seconds after detecting a violation
- **Normal** (500ms): Steady-state monitoring
- **Idle** (2000ms): After 10 seconds of no violations

## Priority 3: Accessibility Revocation Monitoring (P4)
**Issue**: No alert when accessibility access is silently revoked.

**Fix**: Check accessibility status and raise notification if revoked:
- Check on every watchdog iteration
- Post system notification with "Tap to re-enable Accessibility" action
- Add badge/indicator in app UI showing last-known status

## Priority 4: Bluetooth Audio Bypass Warning (P2)
**Issue**: BT independent volume bypasses limiter silently.

**Fix**: Detect BT audio active + add in-app warning:
- Check `isBluetoothAudioConnected()` in watchdog
- Broadcast BT status to Flutter via EventChannel
- Show warning banner in UI: "⚠️ Bluetooth audio active — limiter may not work on some BT devices"

## Priority 5: DirectBoot/FBE Config Safety (P6)
**Issue**: SharedPreferences inaccessible before first unlock after boot.

**Fix**: BootReceiver writes minimal state to a DirectBoot-aware file:
- Use `context.createDeviceProtectedStorageContext()` for critical config
- Fall back gracefully if prefs are unavailable
