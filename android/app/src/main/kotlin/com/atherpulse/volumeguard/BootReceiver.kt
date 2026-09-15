package com.atherpulse.volumeguard

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.util.Log

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> {
                Log.d("VolumeGuard", "Boot completed received")
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val masterEnabled = prefs.getBoolean("flutter.master_service_enabled", false)
                if (masterEnabled && isAccessibilityServiceEnabled(context)) {
                    // AccessibilityService is already running (system manages it).
                    // Just push config via startService (not startForegroundService).
                    pushConfigToService(context)
                    Log.d("VolumeGuard", "Config pushed to accessibility service after boot")
                } else {
                    Log.d("VolumeGuard", "Accessibility not enabled or master off — skipping")
                }
            }
            Intent.ACTION_PACKAGE_REPLACED -> {
                if (intent.data?.encodedSchemeSpecificPart == context.packageName) {
                    Log.d("VolumeGuard", "Package replaced")
                    val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                    if (prefs.getBoolean("flutter.master_service_enabled", false) &&
                        isAccessibilityServiceEnabled(context)) {
                        pushConfigToService(context)
                        Log.d("VolumeGuard", "Config pushed to accessibility service after update")
                    }
                }
            }
        }
    }

    private fun isAccessibilityServiceEnabled(context: Context): Boolean {
        val enabledServices = Settings.Secure.getString(
            context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        // Android stores "packageName/com.atherpulse.volumeguard.VolumeControllerService";
        // matching on the fully-qualified class name avoids the "/." vs "/com." substring mismatch.
        val fqn = "${context.packageName}.VolumeControllerService"
        return enabledServices.split(':').any { it.contains(fqn) }
    }

    private fun pushConfigToService(context: Context) {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        fun safeInt(key: String, default: Int): Int = try {
            prefs.getInt(key, default)
        } catch (_: ClassCastException) {
            prefs.getLong(key, default.toLong()).toInt()
        }
        val intent = Intent(context, VolumeControllerService::class.java).apply {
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
            context.startService(intent)
        } catch (e: Exception) {
            Log.w("VolumeGuard", "Could not push config (accessibility may be off): ${e.message}")
        }
    }
}
