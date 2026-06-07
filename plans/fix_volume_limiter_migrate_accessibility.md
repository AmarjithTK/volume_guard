# Fix Volume Limiter: Migrate to AccessibilityService

## Root Cause Analysis

The app crashes with `MissingPluginException` because of a **channel name mismatch**:

```
Flutter Dart code  ──→  channel: com.example.volume_controller/service
                              │
                              ▼
                    NO handler registered (dead code)
```

**What's actually happening:**

| File | Package | Channel | Status |
|------|---------|---------|--------|
| `com/example/volume_controller/MainActivity.kt` | `com.example.volume_controller` | `com.example.volume_controller/service` | STALE — never instantiated |
| `com/atherpulse/volumeguard/MainActivity.kt` | `com.atherpulse.volumeguard` | `com.atherpulse.volumeguard/service` | ACTIVE — has `updateLimiterConfig` |

- `build.gradle.kts` namespace = `com.atherpulse.volumeguard`
- AndroidManifest resolves `.MainActivity` → `com.atherpulse.volumeguard.MainActivity`
- That class registers channel `com.atherpulse.volumeguard/service`
- But Dart calls `com.example.volume_controller/service` → **no handler** → `MissingPluginException`

Additionally, `com/atherpulse/volumeguard/VolumeControllerService.kt` extends `Service()` (not `AccessibilityService`), and the manifest lacks the accessibility service declaration.

## Architecture Diagram

```mermaid
graph TD
    subgraph Flutter Dart
        A[lib/main.dart]
    end
    
    subgraph Android Kotlin - ACTIVE PACKAGE
        B[com.atherpulse.volumeguard.MainActivity]
        C[com.atherpulse.volumeguard.VolumeControllerService]
        D[com.atherpulse.volumeguard.BootReceiver]
    end
    
    subgraph Android Kotlin - STALE DELETE THESE
        E[com.example.volume_controller.MainActivity]
        F[com.example.volume_controller.VolumeControllerService]
    end
    
    A -->|MethodChannel| B
    A -->|EventChannel| B
    B -->|startService / updateConfig| C
    C -->|BroadcastReceiver| B
    B -->|Broadcast| A
    D -->|Boot completed| C
    
    E -.->|NEVER CALLED| A
    F -.->|NEVER USED| A
    
    style E fill:#f66,stroke:#333,color:#fff
    style F fill:#f66,stroke:#333,color:#fff
```

## Migration Plan

### Step 1: Delete stale `com/example/volume_controller/` files
Delete both files — they are dead code causing confusion:
- `android/app/src/main/kotlin/com/example/volume_controller/MainActivity.kt`
- `android/app/src/main/kotlin/com/example/volume_controller/VolumeControllerService.kt`

### Step 2: Update Dart channel names
In `lib/main.dart`, change:
```dart
// FROM:
static const _channel = MethodChannel('com.example.volume_controller/service');
static const _eventChannel = EventChannel('com.example.volume_controller/events');

// TO:
static const _channel = MethodChannel('com.atherpulse.volumeguard/service');
static const _eventChannel = EventChannel('com.atherpulse.volumeguard/events');
```

### Step 3: Convert VolumeControllerService to AccessibilityService
In `android/app/src/main/kotlin/com/atherpulse/volumeguard/VolumeControllerService.kt`:

1. Change `class VolumeControllerService : Service()` → `class VolumeControllerService : AccessibilityService()`
2. Add required overrides:
   - `onServiceConnected()` — move all `onCreate()` logic here (audioManager init, observers, receivers, watchdog, notification)
   - `onAccessibilityEvent(event: AccessibilityEvent?)` — empty (required override, we use ContentObserver for enforcement)
   - `onInterrupt()` — empty (required override)
   - `onKeyEvent(event: KeyEvent?)` — optional, can intercept volume keys
3. Remove `onCreate()` and `onBind()` (AccessibilityService lifecycle uses `onServiceConnected`)
4. `startForeground()` call moves into `onServiceConnected()`

**Key change:** The AccessibilityService is started by the system when the user enables it in Accessibility Settings, not via `startService()`. But we can still call `startForeground()` from `onServiceConnected()` to show the notification.

### Step 4: Create accessibility service XML config
Create `android/app/src/main/res/xml/accessibility_service_config.xml`:
```xml
<?xml version="1.0" encoding="utf-8"?>
<accessibility-service xmlns:android="http://schemas.android.com/apk/res/android"
    android:description="@string/accessibility_service_description"
    android:accessibilityEventTypes="typeWindowStateChanged"
    android:accessibilityFeedbackType="feedbackGeneric"
    android:notificationTimeout="100"
    android:canRetrieveWindowContent="false"
    android:accessibilityFlags="flagRequestFilterKeyEvents" />
```

Also add a string resource for the description in `android/app/src/main/res/values/strings.xml` (create if needed):
```xml
<string name="accessibility_service_description">Volume Guard uses Accessibility Service to monitor volume changes in the background and enforce your configured volume limits. This service does not read or interact with screen content.</string>
```

### Step 5: Update AndroidManifest.xml
Replace the current `<service>` declaration with an accessibility service declaration:

```xml
<service
    android:name=".VolumeControllerService"
    android:enabled="true"
    android:exported="true"
    android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
    <intent-filter>
        <action android:name="android.accessibilityservice.AccessibilityService" />
    </intent-filter>
    <meta-data
        android:name="android.accessibilityservice"
        android:resource="@xml/accessibility_service_config" />
    <property
        android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
        android:value="Volume Guard: monitors and enforces volume limits for user protection" />
</service>
```

**Note:** `android:exported="true"` is required for the system to bind to the AccessibilityService.

### Step 6: Wire accessibility method channel handlers in MainActivity
In `com.atherpulse/volumeguard/MainActivity.kt`, the `isAccessibilityEnabled` and `requestAccessibility` handlers already exist from the stale version — port them:

```kotlin
"isAccessibilityEnabled" -> {
    val enabledServices = Settings.Secure.getString(
        contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
    )
    val isEnabled = enabledServices?.contains(
        packageName + "/.VolumeControllerService"
    ) == true
    result.success(isEnabled)
}
"requestAccessibility" -> {
    val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
    startActivity(intent)
    result.success(null)
}
```

### Step 7: Update `startService` logic
Since AccessibilityService lifecycle is managed by the system:
- `startService` → should first check if accessibility is enabled. If not, guide user to enable it.
- If accessibility is already enabled, the service is already running (system manages it).
- We can still send config updates via Intent with `update_config` action (the service is always running once enabled).

Update the `startService` handler:
```kotlin
"startService" -> {
    // Check if accessibility service is enabled
    val enabledServices = Settings.Secure.getString(
        contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
    )
    val isAccessibilityOn = enabledServices?.contains(
        packageName + "/.VolumeControllerService"
    ) == true
    if (isAccessibilityOn) {
        // Service is managed by system — just send config
        result.success(true) // true = service is running
    } else {
        // Guide user to enable accessibility
        result.success(false) // false = needs accessibility
    }
}
```

### Step 8: Add Accessibility permission UI in Dart
In the PERMISSIONS section of `lib/main.dart`, add a new `_permissionButton`:

```dart
_permissionButton(
  icon: Icons.accessibility_new,
  title: 'Accessibility Service',
  subtitle: 'Required for background volume monitoring',
  onTap: () async {
    try { await _channel.invokeMethod('requestAccessibility'); } catch (_) {}
  },
),
```

Also add an `_accessibilityEnabled` state variable and check it on `initState` / `didChangeAppLifecycleState`:
```dart
bool _accessibilityEnabled = false;

// In _refreshStatus():
try {
  _accessibilityEnabled = await _channel.invokeMethod('isAccessibilityEnabled') ?? false;
} catch (_) {}
```

### Step 9: Build and test
- `flutter clean && flutter build apk --debug`
- Install on device
- Verify: no `MissingPluginException`
- Enable Accessibility Service in Settings
- Toggle master switch ON
- Adjust volume above max → verify enforcement kicks in
- Test BT protection, brightness limiter

## Files Modified

| File | Action |
|------|--------|
| `lib/main.dart` | Update channel names, add accessibility UI + state |
| `android/app/.../atherpulse/volumeguard/VolumeControllerService.kt` | Convert Service → AccessibilityService |
| `android/app/.../atherpulse/volumeguard/MainActivity.kt` | Add `isAccessibilityEnabled` + `requestAccessibility` handlers |
| `android/app/src/main/AndroidManifest.xml` | Update service declaration for AccessibilityService |
| `android/app/src/main/res/xml/accessibility_service_config.xml` | NEW — accessibility config XML |
| `android/app/src/main/res/values/strings.xml` | NEW or update — add accessibility description string |
| `android/app/.../example/volume_controller/MainActivity.kt` | DELETE |
| `android/app/.../example/volume_controller/VolumeControllerService.kt` | DELETE |
