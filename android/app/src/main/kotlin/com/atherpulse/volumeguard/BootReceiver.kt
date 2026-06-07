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
        )
        return enabledServices?.contains("${context.packageName}/.VolumeControllerService") == true
    }

    private fun pushConfigToService(context: Context) {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val intent = Intent(context, VolumeControllerService::class.java).apply {
            action = "update_config"
            putExtra("version", System.currentTimeMillis())
            putExtra("masterEnabled", prefs.getBoolean("flutter.master_service_enabled", false))
            putExtra("mediaEnabled", prefs.getBoolean("flutter.media_vol_enabled", false))
            putExtra("mediaMin", prefs.getInt("flutter.media_vol_min", 0))
            putExtra("mediaMax", prefs.getInt("flutter.media_vol_max", 100))
            putExtra("callEnabled", prefs.getBoolean("flutter.call_vol_enabled", false))
            putExtra("callMin", prefs.getInt("flutter.call_vol_min", 0))
            putExtra("callMax", prefs.getInt("flutter.call_vol_max", 100))
            putExtra("ringEnabled", prefs.getBoolean("flutter.ring_vol_enabled", false))
            putExtra("ringMin", prefs.getInt("flutter.ring_vol_min", 0))
            putExtra("ringMax", prefs.getInt("flutter.ring_vol_max", 100))
            putExtra("notifEnabled", prefs.getBoolean("flutter.notif_vol_enabled", false))
            putExtra("notifMin", prefs.getInt("flutter.notif_vol_min", 0))
            putExtra("notifMax", prefs.getInt("flutter.notif_vol_max", 100))
            putExtra("alarmEnabled", prefs.getBoolean("flutter.alarm_vol_enabled", false))
            putExtra("alarmMin", prefs.getInt("flutter.alarm_vol_min", 0))
            putExtra("alarmMax", prefs.getInt("flutter.alarm_vol_max", 100))
            putExtra("btStartupEnabled", prefs.getBoolean("flutter.bt_startup_enabled", false))
            putExtra("btStartupVolume", prefs.getInt("flutter.bt_startup_volume", 30))
            putExtra("btStartupDuration", prefs.getInt("flutter.bt_startup_duration", 5))
            putExtra("btContinuousEnabled", prefs.getBoolean("flutter.bt_continuous_enabled", false))
            putExtra("btContinuousMaxVol", prefs.getInt("flutter.bt_continuous_max_vol", 60))
            putExtra("brightnessEnabled", prefs.getBoolean("flutter.brightness_enabled", false))
            putExtra("brightnessMax", prefs.getInt("flutter.brightness_max", 100))
        }
        try {
            context.startService(intent)
        } catch (e: Exception) {
            Log.w("VolumeGuard", "Could not push config (accessibility may be off): ${e.message}")
        }
    }
}
