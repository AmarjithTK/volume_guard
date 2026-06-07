package com.example.volume_controller

import android.accessibilityservice.AccessibilityService
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.database.ContentObserver
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

class VolumeControllerService : AccessibilityService() {

    private val CHANNEL_ID = "VolumeControllerChannel"
    private val NOTIFICATION_ID = 1
    private val TAG = "VolumeController"

    @Volatile private var isEnforcing = false

    // Bluetooth Stage A — startup protection flag
    @Volatile private var btStartupActive = false
    private val startupHandler = Handler(Looper.getMainLooper())
    private val startupRunnable = Runnable { btStartupActive = false }

    private lateinit var audioManager: AudioManager
    private lateinit var settingsObserver: SettingsObserver

    override fun onServiceConnected() {
        super.onServiceConnected()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createNotificationChannel()

        settingsObserver = SettingsObserver(Handler(Looper.getMainLooper()))
        contentResolver.registerContentObserver(
            Settings.System.CONTENT_URI, true, settingsObserver
        )

        val actionFilter = IntentFilter().apply {
            addAction("ACTION_TOGGLE_MEDIA_LOCK")
            addAction("ACTION_TOGGLE_RING_LOCK")
            addAction("ACTION_TOGGLE_BT_CONTINUOUS_LOCK")
        }

        val btFilter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(Intent.ACTION_HEADSET_PLUG)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(actionReceiver, actionFilter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(btReceiver, btFilter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(actionReceiver, actionFilter)
            registerReceiver(btReceiver, btFilter)
        }

        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, buildNotification(), android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, buildNotification())
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return super.onStartCommand(intent, flags, startId)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Required method for AccessibilityService
    }

    override fun onInterrupt() {
        // Required method for AccessibilityService
    }

    override fun onKeyEvent(event: KeyEvent?): Boolean {
        // Optionally intercept physical volume keys to block changes instantly
        return super.onKeyEvent(event)
    }

    override fun onDestroy() {
        super.onDestroy()
        contentResolver.unregisterContentObserver(settingsObserver)
        unregisterReceiver(actionReceiver)
        unregisterReceiver(btReceiver)
        startupHandler.removeCallbacks(startupRunnable)
    }

    // ------------------------------------------------------------------
    // Notification
    // ------------------------------------------------------------------

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val serviceChannel = NotificationChannel(
                CHANNEL_ID,
                "Volume Controller Service",
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(serviceChannel)
        }
    }

    private fun buildNotification(): Notification {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        val mediaEnabled = prefs.getBoolean("flutter.media_vol_enabled", false)
        val ringEnabled = prefs.getBoolean("flutter.ring_vol_enabled", false)
        val btContEnabled = prefs.getBoolean("flutter.bt_continuous_enabled", false)

        val mediaIntent = Intent("ACTION_TOGGLE_MEDIA_LOCK").apply { `package` = packageName }
        val mediaPendingIntent = PendingIntent.getBroadcast(
            this, 0, mediaIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val ringIntent = Intent("ACTION_TOGGLE_RING_LOCK").apply { `package` = packageName }
        val ringPendingIntent = PendingIntent.getBroadcast(
            this, 1, ringIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val btIntent = Intent("ACTION_TOGGLE_BT_CONTINUOUS_LOCK").apply { `package` = packageName }
        val btPendingIntent = PendingIntent.getBroadcast(
            this, 2, btIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }

        return builder
            .setContentTitle("Volume Guard Active")
            .setContentText("Limiters are monitoring in background")
            .setSmallIcon(applicationInfo.icon)
            .addAction(Notification.Action.Builder(
                null,
                if (mediaEnabled) "▲ Media ON" else "▽ Media OFF",
                mediaPendingIntent
            ).build())
            .addAction(Notification.Action.Builder(
                null,
                if (ringEnabled) "▲ Ring ON" else "▽ Ring OFF",
                ringPendingIntent
            ).build())
            .addAction(Notification.Action.Builder(
                null,
                if (btContEnabled) "▲ BT ON" else "▽ BT OFF",
                btPendingIntent
            ).build())
            .setOngoing(true)
            .build()
    }

    private fun updateNotification() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    // ------------------------------------------------------------------
    // Action Receiver (notification button toggles)
    // ------------------------------------------------------------------

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val editor = prefs.edit()
            when (intent?.action) {
                "ACTION_TOGGLE_MEDIA_LOCK" -> {
                    val current = prefs.getBoolean("flutter.media_vol_enabled", false)
                    editor.putBoolean("flutter.media_vol_enabled", !current)
                    editor.apply()
                    updateNotification()
                    broadcastCurrentVolumes()
                }
                "ACTION_TOGGLE_RING_LOCK" -> {
                    val current = prefs.getBoolean("flutter.ring_vol_enabled", false)
                    editor.putBoolean("flutter.ring_vol_enabled", !current)
                    editor.apply()
                    updateNotification()
                    broadcastCurrentVolumes()
                }
                "ACTION_TOGGLE_BT_CONTINUOUS_LOCK" -> {
                    val current = prefs.getBoolean("flutter.bt_continuous_enabled", false)
                    editor.putBoolean("flutter.bt_continuous_enabled", !current)
                    editor.apply()
                    updateNotification()
                    broadcastCurrentVolumes()
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Bluetooth & Wired Headset Receiver
    // ------------------------------------------------------------------

    private val btReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action
            when (action) {
                BluetoothDevice.ACTION_ACL_CONNECTED,
                Intent.ACTION_HEADSET_PLUG -> {
                    // For headset plug, verify state=1 (connected)
                    if (action == Intent.ACTION_HEADSET_PLUG) {
                        val state = intent.getIntExtra("state", 0)
                        if (state == 0) return // Disconnected
                    }
                    handleBluetoothConnected()
                }
                BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                    // When BT disconnects, clear startup flag if active
                    if (btStartupActive) {
                        btStartupActive = false
                        startupHandler.removeCallbacks(startupRunnable)
                    }
                }
            }
        }
    }

    private fun handleBluetoothConnected() {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        // ---- Stage A: Startup Protection ----
        val startupEnabled = prefs.getBoolean("flutter.bt_startup_enabled", false)
        if (startupEnabled) {
            // Dart's shared_preferences stores int as Long; use getLong().toInt()
            val startupVolPercent = prefs.getLong("flutter.bt_startup_volume", 30L).toInt()
            val durationSec = prefs.getLong("flutter.bt_startup_duration", 5L).toInt()

            // Delay slightly to let Android register the new stream route
            Handler(Looper.getMainLooper()).postDelayed({
                val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val targetValue = (startupVolPercent * maxVol) / 100
                audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, targetValue, 0)
                Log.d(TAG, "BT startup: forced media volume to $startupVolPercent% ($targetValue/$maxVol)")

                // Activate startup lock
                btStartupActive = true

                // Schedule release after duration
                startupHandler.removeCallbacks(startupRunnable)
                startupHandler.postDelayed(startupRunnable, durationSec * 1000L)
                Log.d(TAG, "BT startup: lock active for ${durationSec}s")
            }, 500)
        }

        // Broadcast updated states to Flutter UI
        broadcastCurrentVolumes()
    }

    // ------------------------------------------------------------------
    // Bluetooth Device Type Detection (for Stage B)
    // ------------------------------------------------------------------

    private fun isBluetoothAudioDeviceConnected(): Boolean {
        val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        return devices.any {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        }
    }

    // ------------------------------------------------------------------
    // Brightness helpers
    // ------------------------------------------------------------------

    private fun getMaxScreenBrightness(): Int {
        try {
            val systemRes = android.content.res.Resources.getSystem()
            val maxId = systemRes.getIdentifier("config_screenBrightnessSettingMaximum", "integer", "android")
            if (maxId != 0) {
                return systemRes.getInteger(maxId)
            }
        } catch (e: Exception) { }
        return 255
    }

    private fun getMinScreenBrightness(): Int {
        try {
            val systemRes = android.content.res.Resources.getSystem()
            val minId = systemRes.getIdentifier("config_screenBrightnessSettingMinimum", "integer", "android")
            if (minId != 0) {
                return systemRes.getInteger(minId)
            }
        } catch (e: Exception) { }
        return 0
    }

    private fun isAdaptiveBrightnessOn(): Boolean {
        return try {
            Settings.System.getInt(
                contentResolver,
                Settings.System.SCREEN_BRIGHTNESS_MODE,
                Settings.System.SCREEN_BRIGHTNESS_MODE_AUTOMATIC
            ) == Settings.System.SCREEN_BRIGHTNESS_MODE_AUTOMATIC
        } catch (e: Exception) {
            false
        }
    }

    // ------------------------------------------------------------------
    // Settings ContentObserver
    // ------------------------------------------------------------------

    private inner class SettingsObserver(private val observerHandler: Handler) : ContentObserver(observerHandler) {
        override fun onChange(selfChange: Boolean, uri: Uri?) {
            super.onChange(selfChange, uri)
            // Debounce: wait 150ms for system to commit the new value
            observerHandler.removeCallbacksAndMessages("enforce")
            observerHandler.postAtTime({
                checkAndEnforceLocks()
                broadcastCurrentVolumes()
            }, "enforce", android.os.SystemClock.uptimeMillis() + 150)
        }
    }

    // ------------------------------------------------------------------
    // Broadcast live volumes + lock states to Flutter UI
    // ------------------------------------------------------------------

    private fun broadcastCurrentVolumes() {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        fun streamPct(stream: Int): Float {
            val max = audioManager.getStreamMaxVolume(stream)
            return if (max > 0) (audioManager.getStreamVolume(stream).toFloat() / max) * 100f else 0f
        }

        val intent = Intent("com.example.volume_controller.VOLUME_UPDATE")
        intent.putExtra("music", streamPct(AudioManager.STREAM_MUSIC))
        intent.putExtra("call", streamPct(AudioManager.STREAM_VOICE_CALL))
        intent.putExtra("ring", streamPct(AudioManager.STREAM_RING))
        intent.putExtra("alarm", streamPct(AudioManager.STREAM_ALARM))
        intent.putExtra("notification", streamPct(AudioManager.STREAM_NOTIFICATION))

        // Brightness percentage
        try {
            val curB = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS)
            val minB = getMinScreenBrightness()
            val maxB = getMaxScreenBrightness()
            val pct = ((curB - minB).toFloat() / (maxB - minB).toFloat()) * 100f
            intent.putExtra("brightness", pct)
        } catch (e: Exception) {
            intent.putExtra("brightness", 0f)
        }

        // Brightness adaptive mode flag
        intent.putExtra("brightness_auto_mode", isAdaptiveBrightnessOn())

        // Lock states (sync notification toggle back to Flutter)
        intent.putExtra("media_enabled", prefs.getBoolean("flutter.media_vol_enabled", false))
        intent.putExtra("call_enabled", prefs.getBoolean("flutter.call_vol_enabled", false))
        intent.putExtra("ring_enabled", prefs.getBoolean("flutter.ring_vol_enabled", false))
        intent.putExtra("alarm_enabled", prefs.getBoolean("flutter.alarm_vol_enabled", false))
        intent.putExtra("notif_enabled", prefs.getBoolean("flutter.notif_vol_enabled", false))
        intent.putExtra("brightness_enabled", prefs.getBoolean("flutter.brightness_enabled", false))
        intent.putExtra("bt_startup_enabled", prefs.getBoolean("flutter.bt_startup_enabled", false))
        intent.putExtra("bt_continuous_enabled", prefs.getBoolean("flutter.bt_continuous_enabled", false))

        sendBroadcast(intent)
    }

    // ------------------------------------------------------------------
    // Core Enforcement
    // ------------------------------------------------------------------

    private fun checkAndEnforceLocks() {
        if (isEnforcing) return
        isEnforcing = true
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

            // ---- Volume Stream Limiters (max only) ----
            fun enforceVolumeStream(stream: Int, enabledKey: String, maxKey: String) {
                if (prefs.getBoolean("flutter.$enabledKey", false)) {
                    // Dart's shared_preferences stores int as Long; use getLong().toInt()
                    val maxPercent = prefs.getLong("flutter.$maxKey", -1L).toInt()
                    if (maxPercent in 0..100) {
                        val maxVol = audioManager.getStreamMaxVolume(stream)
                        val maxValue = (maxPercent * maxVol) / 100
                        val currentVol = audioManager.getStreamVolume(stream)
                        if (currentVol > maxValue) {
                            audioManager.setStreamVolume(stream, maxValue, 0)
                        }
                    }
                }
            }

            enforceVolumeStream(AudioManager.STREAM_MUSIC, "media_vol_enabled", "media_vol_max")
            enforceVolumeStream(AudioManager.STREAM_VOICE_CALL, "call_vol_enabled", "call_vol_max")
            enforceVolumeStream(AudioManager.STREAM_RING, "ring_vol_enabled", "ring_vol_max")
            enforceVolumeStream(AudioManager.STREAM_NOTIFICATION, "notif_vol_enabled", "notif_vol_max")
            enforceVolumeStream(AudioManager.STREAM_ALARM, "alarm_vol_enabled", "alarm_vol_max")

            // ---- Bluetooth Stage A: Startup Protection ----
            // (active only during the startup timer window)
            if (btStartupActive && prefs.getBoolean("flutter.bt_startup_enabled", false)) {
                // Dart's shared_preferences stores int as Long; use getLong().toInt()
                val startupVolPercent = prefs.getLong("flutter.bt_startup_volume", 30L).toInt()
                val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val maxValue = (startupVolPercent * maxVol) / 100
                val currentVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (currentVol > maxValue) {
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, maxValue, 0)
                }
            }

            // ---- Bluetooth Stage B: Continuous Limiter ----
            if (prefs.getBoolean("flutter.bt_continuous_enabled", false) && isBluetoothAudioDeviceConnected()) {
                // Dart's shared_preferences stores int as Long; use getLong().toInt()
                val btMaxPercent = prefs.getLong("flutter.bt_continuous_max_vol", 60L).toInt()
                val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val maxValue = (btMaxPercent * maxVol) / 100
                val currentVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (currentVol > maxValue) {
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, maxValue, 0)
                    Log.d(TAG, "BT continuous: clamped media to $btMaxPercent% ($maxValue/$maxVol)")
                }
            }

            // ---- Brightness Limiter ----
            if (prefs.getBoolean("flutter.brightness_enabled", false) && Settings.System.canWrite(this)) {
                // Check adaptive brightness: if AUTO mode, skip enforcement
                if (isAdaptiveBrightnessOn()) {
                    // Adaptive brightness is active — do NOT enforce
                    // The Flutter UI will show a warning based on the brightness_auto_mode flag
                    Log.d(TAG, "Brightness limiter skipped: adaptive brightness is ON")
                } else {
                    // Dart's shared_preferences stores int as Long; use getLong().toInt()
                    val maxPct = prefs.getLong("flutter.brightness_max", 100L).toInt()
                    val sysMin = getMinScreenBrightness()
                    val sysMax = getMaxScreenBrightness()
                    val maxVal = sysMin + ((maxPct * (sysMax - sysMin)) / 100)
                    try {
                        val cur = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, sysMax / 2)
                        if (cur > maxVal) {
                            // Force manual mode before writing
                            Settings.System.putInt(
                                contentResolver,
                                Settings.System.SCREEN_BRIGHTNESS_MODE,
                                Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL
                            )
                            Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, maxVal)
                            Log.d(TAG, "Brightness clamped: cur=$cur max=$maxVal (${maxPct}%)")
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "Brightness enforcement error", e)
                    }
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "checkAndEnforceLocks error", e)
        } finally {
            isEnforcing = false
        }
    }
}
