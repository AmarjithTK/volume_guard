package com.atherpulse.volumeguard

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.atherpulse.volumeguard/service"
    private val EVENT_CHANNEL = "com.atherpulse.volumeguard/events"
    
    private var eventSink: EventChannel.EventSink? = null
    private var volumeReceiver: BroadcastReceiver? = null
    private var receiverRegistered = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> {
                    // For AccessibilityService, the system manages lifecycle.
                    // Check if accessibility is enabled; if so, send current config.
                    val isAccessibilityOn = isAccessibilityServiceEnabled()
                    if (isAccessibilityOn) {
                        // Service is running — push current config via Intent
                        pushConfigToService()
                        result.success(true)
                    } else {
                        // User needs to enable accessibility service first
                        result.success(false)
                    }
                }
                "updateLimiterConfig" -> {
                    val data = call.arguments as? Map<*, *>
                    val intent = Intent(this, VolumeControllerService::class.java).apply {
                        action = "update_config"
                        if (data != null) {
                            putExtra("version", (data["version"] as? Number)?.toLong() ?: 0L)
                            putExtra("masterEnabled", data["masterEnabled"] as? Boolean ?: false)
                            putExtra("mediaEnabled", data["mediaEnabled"] as? Boolean ?: false)
                            putExtra("mediaMin", data["mediaMin"] as? Int ?: 0)
                            putExtra("mediaMax", data["mediaMax"] as? Int ?: 100)
                            putExtra("callEnabled", data["callEnabled"] as? Boolean ?: false)
                            putExtra("callMin", data["callMin"] as? Int ?: 0)
                            putExtra("callMax", data["callMax"] as? Int ?: 100)
                            putExtra("ringEnabled", data["ringEnabled"] as? Boolean ?: false)
                            putExtra("ringMin", data["ringMin"] as? Int ?: 0)
                            putExtra("ringMax", data["ringMax"] as? Int ?: 100)
                            putExtra("notifEnabled", data["notifEnabled"] as? Boolean ?: false)
                            putExtra("notifMin", data["notifMin"] as? Int ?: 0)
                            putExtra("notifMax", data["notifMax"] as? Int ?: 100)
                            putExtra("alarmEnabled", data["alarmEnabled"] as? Boolean ?: false)
                            putExtra("alarmMin", data["alarmMin"] as? Int ?: 0)
                            putExtra("alarmMax", data["alarmMax"] as? Int ?: 100)
                            putExtra("btStartupEnabled", data["btStartupEnabled"] as? Boolean ?: false)
                            putExtra("btStartupVolume", data["btStartupVolume"] as? Int ?: 30)
                            putExtra("btStartupDuration", data["btStartupDuration"] as? Int ?: 5)
                            putExtra("btContinuousEnabled", data["btContinuousEnabled"] as? Boolean ?: false)
                            putExtra("btContinuousMaxVol", data["btContinuousMaxVol"] as? Int ?: 60)
                            putExtra("brightnessEnabled", data["brightnessEnabled"] as? Boolean ?: false)
                            putExtra("brightnessMax", data["brightnessMax"] as? Int ?: 100)
                        }
                    }
                    try {
                        startService(intent)
                    } catch (e: Exception) {
                        result.error("CONFIG_UPDATE_FAILED", "Could not deliver limiter configuration", e.message)
                        return@setMethodCallHandler
                    }
                    result.success(null)
                }
                "isAccessibilityEnabled" -> {
                    result.success(isAccessibilityServiceEnabled())
                }
                "requestAccessibility" -> {
                    val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                    startActivity(intent)
                    result.success(null)
                }
                "hasWriteSettingsPermission" -> {
                    val hasPerm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Settings.System.canWrite(this)
                    } else {
                        true
                    }
                    result.success(hasPerm)
                }
                "requestWriteSettingsPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val intent = Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS)
                        intent.data = Uri.parse("package:" + this.packageName)
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "hasBatteryExemption" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    val hasExemption = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        pm.isIgnoringBatteryOptimizations(packageName)
                    } else {
                        true
                    }
                    result.success(hasExemption)
                }
                "requestBatteryExemption" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                        intent.data = Uri.parse("package:$packageName")
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "setBrightness" -> {
                    val pct = (call.arguments as? Number)?.toInt() ?: -1
                    if (pct < 0 || pct > 100) {
                        result.error("BAD_ARG", "brightness percent must be 0-100", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.System.canWrite(this)) {
                        result.error("NO_WRITE_SETTINGS", "Write Settings permission required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        // Switch to manual mode so the requested value sticks.
                        Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE,
                            Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
                        // Scale the 0-100 percent onto the device's real range
                        // (255 on most devices, 4095 on some modern panels).
                        val sysMin = getMinBrightness()
                        val sysMax = getMaxBrightness()
                        val value = sysMin + ((pct * (sysMax - sysMin)) / 100)
                        Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, value)
                        result.success(pct)
                    } catch (e: Exception) {
                        result.error("SET_BRIGHTNESS_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    volumeReceiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            val map = mutableMapOf<String, Any?>(
                                "music" to intent?.getFloatExtra("music", 0f),
                                "call" to intent?.getFloatExtra("call", 0f),
                                "ring" to intent?.getFloatExtra("ring", 0f),
                                "alarm" to intent?.getFloatExtra("alarm", 0f),
                                "notification" to intent?.getFloatExtra("notification", 0f),
                                "brightness" to intent?.getFloatExtra("brightness", 0f),
                                "brightness_auto_mode" to intent?.getBooleanExtra("brightness_auto_mode", false),
                                "media_enabled" to intent?.getBooleanExtra("media_enabled", false),
                                "call_enabled" to intent?.getBooleanExtra("call_enabled", false),
                                "ring_enabled" to intent?.getBooleanExtra("ring_enabled", false),
                                "alarm_enabled" to intent?.getBooleanExtra("alarm_enabled", false),
                                "notif_enabled" to intent?.getBooleanExtra("notif_enabled", false),
                                "brightness_enabled" to intent?.getBooleanExtra("brightness_enabled", false),
                                "bt_startup_enabled" to intent?.getBooleanExtra("bt_startup_enabled", false),
                                "bt_continuous_enabled" to intent?.getBooleanExtra("bt_continuous_enabled", false),
                                "master_enabled" to intent?.getBooleanExtra("master_enabled", false),
                            )
                            eventSink?.success(map)
                        }
                    }
                    val filter = IntentFilter("com.atherpulse.volumeguard.VOLUME_UPDATE")
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        registerReceiver(volumeReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
                    } else {
                        registerReceiver(volumeReceiver, filter)
                    }
                    receiverRegistered = true
                }

                override fun onCancel(arguments: Any?) {
                    if (receiverRegistered) {
                        volumeReceiver?.let { unregisterReceiver(it) }
                        receiverRegistered = false
                    }
                    volumeReceiver = null
                    eventSink = null
                }
            }
        )
    }

    private fun getMinBrightness(): Int {
        try {
            val res = android.content.res.Resources.getSystem()
            val id = res.getIdentifier("config_screenBrightnessSettingMinimum", "integer", "android")
            if (id != 0) return res.getInteger(id)
        } catch (_: Exception) {}
        return 0
    }

    private fun getMaxBrightness(): Int {
        try {
            val res = android.content.res.Resources.getSystem()
            val id = res.getIdentifier("config_screenBrightnessSettingMaximum", "integer", "android")
            if (id != 0) return res.getInteger(id)
        } catch (_: Exception) {}
        return 255
    }

    private fun isAccessibilityServiceEnabled(): Boolean {
        val enabledServices = Settings.Secure.getString(
            contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        // Android stores "packageName/com.atherpulse.volumeguard.VolumeControllerService";
        // matching on the fully-qualified class name substring avoids the "/." vs "/com." mismatch.
        val fqn = "$packageName.VolumeControllerService"
        return enabledServices.split(':').any { it.contains(fqn) }
    }

    private fun pushConfigToService() {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        // Flutter stores ints as Long in SharedPreferences — use safeRead helper
        fun safeInt(key: String, default: Int): Int = try {
            prefs.getInt(key, default)
        } catch (_: ClassCastException) {
            prefs.getLong(key, default.toLong()).toInt()
        }
        val intent = Intent(this, VolumeControllerService::class.java).apply {
            action = "update_config"
            putExtra("version", System.currentTimeMillis())
            putExtra("masterEnabled", prefs.getBoolean("flutter.master_service_enabled", false))
            putExtra("mediaEnabled", prefs.getBoolean("flutter.media_vol_enabled", false))
            putExtra("mediaMin", safeInt("flutter.media_vol_min", 0))
            putExtra("mediaMax", safeInt("flutter.media_vol_max", 100))
            putExtra("callEnabled", prefs.getBoolean("flutter.call_vol_enabled", false))
            putExtra("callMin", safeInt("flutter.call_vol_min", 0))
            putExtra("callMax", safeInt("flutter.call_vol_max", 100))
            putExtra("ringEnabled", prefs.getBoolean("flutter.ring_vol_enabled", false))
            putExtra("ringMin", safeInt("flutter.ring_vol_min", 0))
            putExtra("ringMax", safeInt("flutter.ring_vol_max", 100))
            putExtra("notifEnabled", prefs.getBoolean("flutter.notif_vol_enabled", false))
            putExtra("notifMin", safeInt("flutter.notif_vol_min", 0))
            putExtra("notifMax", safeInt("flutter.notif_vol_max", 100))
            putExtra("alarmEnabled", prefs.getBoolean("flutter.alarm_vol_enabled", false))
            putExtra("alarmMin", safeInt("flutter.alarm_vol_min", 0))
            putExtra("alarmMax", safeInt("flutter.alarm_vol_max", 100))
            putExtra("btStartupEnabled", prefs.getBoolean("flutter.bt_startup_enabled", false))
            putExtra("btStartupVolume", safeInt("flutter.bt_startup_volume", 30))
            putExtra("btStartupDuration", safeInt("flutter.bt_startup_duration", 5))
            putExtra("btContinuousEnabled", prefs.getBoolean("flutter.bt_continuous_enabled", false))
            putExtra("btContinuousMaxVol", safeInt("flutter.bt_continuous_max_vol", 60))
            putExtra("brightnessEnabled", prefs.getBoolean("flutter.brightness_enabled", false))
            putExtra("brightnessMax", safeInt("flutter.brightness_max", 100))
        }
        try {
            startService(intent)
        } catch (_: Exception) {}
    }
}
