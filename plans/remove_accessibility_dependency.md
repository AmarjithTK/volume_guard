# Remove AccessibilityService Dependency — Make Enforcement Actually Work

## Root Cause

The enforcement service is an `AccessibilityService`. The enforcement timer **only starts** when `onServiceConnected()` is called — which **only happens** when the user manually enables the service in Android's Accessibility Settings.

The current flow:
```
Toggle ON → check accessibility → NOT enabled → open settings → user must enable → system binds → onServiceConnected() → timer starts
```

**If the user never enables it in accessibility settings, enforcement NEVER runs.**

## Fix: Use Regular `Service` Instead

`AudioManager.setStreamVolume()` works from ANY app context with `MODIFY_AUDIO_SETTINGS` permission (auto-granted at install). We don't need AccessibilityService at all.

New flow:
```
Toggle ON → startService() → onCreate() → timer starts → enforcement works
```

No accessibility setup. No secondary settings page. Just works.

## Files to Change

### [`VolumeControllerService.kt`](android/app/src/main/kotlin/com/atherpulse/volumeguard/VolumeControllerService.kt)
- Change `extends AccessibilityService` → `extends Service`
- Remove: `onAccessibilityEvent()`, `onInterrupt()`, `onKeyEvent()`
- Add: proper `onCreate()` with all setup (moved from `onServiceConnected()`)
- Add: `onBind()` returning null (required for Service)
- Keep: timer, ContentObserver, Bluetooth receiver, notification, enforcement

### [`MainActivity.kt`](android/app/src/main/kotlin/com/atherpulse/volumeguard/MainActivity.kt)
- Remove: `isAccessibilityEnabled`, `requestAccessibility` method handlers
- Keep: `startService`, `stopService`, `hasWriteSettingsPermission`, `requestWriteSettingsPermission`, battery methods

### [`AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml)
- Remove: `BIND_ACCESSIBILITY_SERVICE` permission
- Remove: `<intent-filter>` for `android.accessibilityservice.AccessibilityService`
- Remove: `<meta-data>` for accessibility config
- Remove: `android:foregroundServiceType="specialUse"` (use `"dataSync"` instead)
- Keep: `<service>` with proper foreground type

### [`lib/main.dart`](lib/main.dart)
- Remove: `isAccessibilityEnabled` check from `_startService()`
- Remove: `requestAccessibility` call
- Just start the service directly when master toggles ON

### Delete
- [`accessibility_service_config.xml`](android/app/src/main/res/xml/accessibility_service_config.xml) — no longer needed

## Simplified Master Toggle Flow

```
User toggles ON
  ↓
Request permissions (notification + write_settings)
  ↓
startService() method channel
  ↓
VolumeControllerService.onCreate()
  ↓
Register receivers + ContentObserver
  ↓
Start foreground notification
  ↓
Start enforcement timer (500ms initial, 1.5s periodic)
  ↓
Enforcement RUNNING
```
