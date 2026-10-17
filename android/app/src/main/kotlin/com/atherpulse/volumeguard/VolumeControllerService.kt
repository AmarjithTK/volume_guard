package com.atherpulse.volumeguard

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
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

// ──────────────────────────────────────────────────────────────────────────────
// In-memory config (type-safe, instant, no disk I/O on enforcement path)
// ──────────────────────────────────────────────────────────────────────────────
data class LimiterConfig(
    var masterEnabled: Boolean = false,
    var version: Long = 0,

    // Volume Limiters (range: min/max)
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

class VolumeControllerService : AccessibilityService() {

    private val CHANNEL_ID = "VolumeControllerChannel"
    private val NOTIFICATION_ID = 1
    private val TAG = "VolumeGuard"
    private val VOLUME_UPDATE_ACTION = "com.atherpulse.volumeguard.VOLUME_UPDATE"
    private val WATCHDOG_INTERVAL_MS = 500L

    @Volatile private var isEnforcing = false

    // In-memory config (primary source of truth for enforcement)
    @Volatile private var config = LimiterConfig()

    // Bluetooth Stage A — startup protection flag
    @Volatile private var btStartupActive = false
    private val startupHandler = Handler(Looper.getMainLooper())
    private val startupRunnable = Runnable { btStartupActive = false }

    // Watchdog timer (safety net, 500ms)
    private val watchdogHandler = Handler(Looper.getMainLooper())
    private val watchdogRunnable = object : Runnable {
        override fun run() {
            checkAndEnforceLocks()
            broadcastCurrentVolumes(forceSend = true)
            watchdogHandler.postDelayed(this, WATCHDOG_INTERVAL_MS)
        }
    }

    private lateinit var audioManager: AudioManager
    private lateinit var settingsObserver: SettingsObserver

    // ──────────────────────────────────────────────────────────────────────────
    // Lifecycle — AccessibilityService uses onServiceConnected instead of onCreate
    // ──────────────────────────────────────────────────────────────────────────

    override fun onServiceConnected() {
        super.onServiceConnected()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createNotificationChannel()

        // Load persisted config from SharedPreferences as initial values
        loadConfigFromPrefs()

        // ContentObserver for Settings.System changes (brightness + volume)
        settingsObserver = SettingsObserver(Handler(Looper.getMainLooper()))
        contentResolver.registerContentObserver(
            Settings.System.CONTENT_URI, true, settingsObserver
        )

        // Action receiver (notification button toggles)
        val actionFilter = IntentFilter().apply {
            addAction("ACTION_TOGGLE_MASTER")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(actionReceiver, actionFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(actionReceiver, actionFilter)
        }

        // Bluetooth receiver (ACL connect/disconnect)
        val btFilter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(Intent.ACTION_HEADSET_PLUG)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(btReceiver, btFilter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(btReceiver, btFilter)
        }

        // AudioDeviceCallback (modern BT detection: TWS, LE Audio, multipoint)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            audioManager.registerAudioDeviceCallback(audioDeviceCallback, null)
        }

        // Start foreground notification
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, buildNotification(),
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, buildNotification())
        }

        Log.d(TAG, "AccessibilityService connected — config v${config.version}")

        // Initial enforcement + schedule watchdog
        watchdogHandler.postDelayed({
            checkAndEnforceLocks()
            broadcastCurrentVolumes(forceSend = true)
            Log.d(TAG, "Initial enforcement complete")
        }, 200)
        watchdogHandler.postDelayed(watchdogRunnable, WATCHDOG_INTERVAL_MS)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "update_config") {
            // Read all config values from intent extras
            val newVersion = intent.getLongExtra("version", config.version)
            if (newVersion > config.version) {
                config.version = newVersion
                config.masterEnabled = intent.getBooleanExtra("masterEnabled", config.masterEnabled)
                config.mediaEnabled = intent.getBooleanExtra("mediaEnabled", config.mediaEnabled)
                config.mediaMin = intent.getIntExtra("mediaMin", config.mediaMin)
                config.mediaMax = intent.getIntExtra("mediaMax", config.mediaMax)
                config.callEnabled = intent.getBooleanExtra("callEnabled", config.callEnabled)
                config.callMin = intent.getIntExtra("callMin", config.callMin)
                config.callMax = intent.getIntExtra("callMax", config.callMax)
                config.ringEnabled = intent.getBooleanExtra("ringEnabled", config.ringEnabled)
                config.ringMin = intent.getIntExtra("ringMin", config.ringMin)
                config.ringMax = intent.getIntExtra("ringMax", config.ringMax)
                config.notifEnabled = intent.getBooleanExtra("notifEnabled", config.notifEnabled)
                config.notifMin = intent.getIntExtra("notifMin", config.notifMin)
                config.notifMax = intent.getIntExtra("notifMax", config.notifMax)
                config.alarmEnabled = intent.getBooleanExtra("alarmEnabled", config.alarmEnabled)
                config.alarmMin = intent.getIntExtra("alarmMin", config.alarmMin)
                config.alarmMax = intent.getIntExtra("alarmMax", config.alarmMax)
                config.btStartupEnabled = intent.getBooleanExtra("btStartupEnabled", config.btStartupEnabled)
                config.btStartupVolume = intent.getIntExtra("btStartupVolume", config.btStartupVolume)
                config.btStartupDuration = intent.getIntExtra("btStartupDuration", config.btStartupDuration)
                config.btContinuousEnabled = intent.getBooleanExtra("btContinuousEnabled", config.btContinuousEnabled)
                config.btContinuousMaxVol = intent.getIntExtra("btContinuousMaxVol", config.btContinuousMaxVol)
                config.brightnessEnabled = intent.getBooleanExtra("brightnessEnabled", config.brightnessEnabled)
                config.brightnessMax = intent.getIntExtra("brightnessMax", config.brightnessMax)
                Log.d(TAG, "Config updated v${config.version}")
                updateNotification()
            }
        }
        return START_STICKY
    }

    // Required AccessibilityService overrides
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // We use ContentObserver for enforcement, not accessibility events
    }

    override fun onInterrupt() {
        Log.w(TAG, "AccessibilityService interrupted")
    }

    override fun onKeyEvent(event: KeyEvent?): Boolean {
        // Optionally intercept physical volume keys — let system handle for now
        return super.onKeyEvent(event)
    }

    override fun onDestroy() {
        super.onDestroy()
        try {
            contentResolver.unregisterContentObserver(settingsObserver)
        } catch (_: Exception) {}
        try {
            unregisterReceiver(actionReceiver)
        } catch (_: Exception) {}
        try {
            unregisterReceiver(btReceiver)
        } catch (_: Exception) {}
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                audioManager.unregisterAudioDeviceCallback(audioDeviceCallback)
            }
        } catch (_: Exception) {}
        startupHandler.removeCallbacks(startupRunnable)
        watchdogHandler.removeCallbacks(watchdogRunnable)
        Log.d(TAG, "AccessibilityService destroyed")
    }

    // ──────────────────────────────────────────────────────────────────────────
    // SharedPreferences fallback (load initial config on service boot)
    // ──────────────────────────────────────────────────────────────────────────

    private fun loadConfigFromPrefs() {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        // NOTE: Flutter's shared_preferences stores int values as Long in Android.
        // Use prefs.getLong().toInt() to avoid ClassCastException.
        fun getInt(key: String, default: Int): Int {
            return try {
                prefs.getInt(key, default)
            } catch (_: ClassCastException) {
                prefs.getLong(key, default.toLong()).toInt()
            }
        }
        with(config) {
            mediaEnabled = prefs.getBoolean("flutter.media_vol_enabled", false)
            mediaMin = getInt("flutter.media_vol_min", 0)
            mediaMax = getInt("flutter.media_vol_max", 100)
            callEnabled = prefs.getBoolean("flutter.call_vol_enabled", false)
            callMin = getInt("flutter.call_vol_min", 0)
            callMax = getInt("flutter.call_vol_max", 100)
            ringEnabled = prefs.getBoolean("flutter.ring_vol_enabled", false)
            ringMin = getInt("flutter.ring_vol_min", 0)
            ringMax = getInt("flutter.ring_vol_max", 100)
            notifEnabled = prefs.getBoolean("flutter.notif_vol_enabled", false)
            notifMin = getInt("flutter.notif_vol_min", 0)
            notifMax = getInt("flutter.notif_vol_max", 100)
            alarmEnabled = prefs.getBoolean("flutter.alarm_vol_enabled", false)
            alarmMin = getInt("flutter.alarm_vol_min", 0)
            alarmMax = getInt("flutter.alarm_vol_max", 100)
            btStartupEnabled = prefs.getBoolean("flutter.bt_startup_enabled", false)
            btStartupVolume = getInt("flutter.bt_startup_volume", 30)
            btStartupDuration = getInt("flutter.bt_startup_duration", 5)
            btContinuousEnabled = prefs.getBoolean("flutter.bt_continuous_enabled", false)
            btContinuousMaxVol = getInt("flutter.bt_continuous_max_vol", 60)
            brightnessEnabled = prefs.getBoolean("flutter.brightness_enabled", false)
            brightnessMax = getInt("flutter.brightness_max", 100)
            masterEnabled = prefs.getBoolean("flutter.master_service_enabled", false)
        }
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Notification
    // ──────────────────────────────────────────────────────────────────────────

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL_ID, "Volume Guard Service", NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }

        // Tap-to-open content intent: launches MainActivity (singleTop).
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPI = PendingIntent.getActivity(
            this, 100,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        // Single master toggle action.
        val masterPIntent = PendingIntent.getBroadcast(
            this, 0,
            Intent("ACTION_TOGGLE_MASTER").apply { `package` = packageName },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val title = if (config.masterEnabled)
            "Volume Guard: ON — protecting your hearing"
        else
            "Volume Guard: OFF"

        return builder
            .setContentTitle(title)
            .setContentText(if (config.masterEnabled) "Tap to open" else "Tap to open • Activate from button below")
            .setSmallIcon(applicationInfo.icon)
            .setContentIntent(contentPI)
            .addAction(Notification.Action.Builder(null,
                if (config.masterEnabled) "Turn OFF" else "Turn ON Background Protection",
                masterPIntent).build())
            .setOngoing(true)
            .build()
    }

    private fun updateNotification() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Action Receiver (notification button toggles)
    // ──────────────────────────────────────────────────────────────────────────

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                "ACTION_TOGGLE_MASTER" -> {
                    config.masterEnabled = !config.masterEnabled
                    // Persist under the same key Dart reads so UI state stays in sync on relaunch.
                    getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        .edit().putBoolean("flutter.master_service_enabled", config.masterEnabled).apply()
                    Log.d(TAG, "Notification toggle: masterEnabled=${config.masterEnabled}")
                    checkAndEnforceLocks()
                }
            }
            updateNotification()
            broadcastCurrentVolumes(forceSend = true)
        }
    }


    // ──────────────────────────────────────────────────────────────────────────
    // Bluetooth Receiver (ACL connect/disconnect)
    // ──────────────────────────────────────────────────────────────────────────

    private val btReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                BluetoothDevice.ACTION_ACL_CONNECTED,
                Intent.ACTION_HEADSET_PLUG -> {
                    if (intent.action == Intent.ACTION_HEADSET_PLUG
                        && intent.getIntExtra("state", 0) == 0) return
                    handleBluetoothConnected()
                }
                BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                    if (btStartupActive) {
                        btStartupActive = false
                        startupHandler.removeCallbacks(startupRunnable)
                    }
                }
            }
        }
    }

    private val audioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<AudioDeviceInfo>) {
            if (addedDevices.any { isBluetoothDeviceType(it) }) {
                Log.d(TAG, "AudioDeviceCallback: BT device added")
                handleBluetoothConnected()
            }
        }
        override fun onAudioDevicesRemoved(removedDevices: Array<AudioDeviceInfo>) {
            if (btStartupActive && removedDevices.any { isBluetoothDeviceType(it) }) {
                btStartupActive = false
                startupHandler.removeCallbacks(startupRunnable)
                Log.d(TAG, "AudioDeviceCallback: BT device removed, startup cancelled")
            }
        }
    }

    private fun handleBluetoothConnected() {
        if (!config.masterEnabled) return
        if (!config.btStartupEnabled) return
        Log.d(TAG, "BT connected — starting startup protection (${config.btStartupVolume}% for ${config.btStartupDuration}s)")

        Handler(Looper.getMainLooper()).postDelayed({
            val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val target = (config.btStartupVolume * maxVol) / 100
            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
            btStartupActive = true
            startupHandler.removeCallbacks(startupRunnable)
            startupHandler.postDelayed(startupRunnable, config.btStartupDuration * 1000L)
        }, 300)
        broadcastCurrentVolumes(forceSend = true)
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Bluetooth device type check
    // ──────────────────────────────────────────────────────────────────────────

    private fun isBluetoothDeviceType(device: AudioDeviceInfo): Boolean {
        return device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
               device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
               device.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
               device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
               device.type == AudioDeviceInfo.TYPE_HEARING_AID
    }

    private fun isBluetoothAudioConnected(): Boolean {
        return audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            isBluetoothDeviceType(it)
        }
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Brightness helpers
    // ──────────────────────────────────────────────────────────────────────────

    private fun getMaxBrightness(): Int {
        try {
            val res = android.content.res.Resources.getSystem()
            val id = res.getIdentifier("config_screenBrightnessSettingMaximum", "integer", "android")
            if (id != 0) return res.getInteger(id)
        } catch (_: Exception) {}
        return 255
    }

    private fun getMinBrightness(): Int {
        try {
            val res = android.content.res.Resources.getSystem()
            val id = res.getIdentifier("config_screenBrightnessSettingMinimum", "integer", "android")
            if (id != 0) return res.getInteger(id)
        } catch (_: Exception) {}
        return 0
    }

    private fun isAdaptiveBrightness(): Boolean = try {
        Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE,
            Settings.System.SCREEN_BRIGHTNESS_MODE_AUTOMATIC) == Settings.System.SCREEN_BRIGHTNESS_MODE_AUTOMATIC
    } catch (_: Exception) { false }

    // ──────────────────────────────────────────────────────────────────────────
    // ContentObserver (Settings.System — fires for brightness + volume)
    // ──────────────────────────────────────────────────────────────────────────

    private inner class SettingsObserver(val observerHandler: Handler) : ContentObserver(observerHandler) {
        override fun onChange(selfChange: Boolean, uri: Uri?) {
            super.onChange(selfChange, uri)
            observerHandler.removeCallbacksAndMessages("enforce")
            observerHandler.postAtTime({
                checkAndEnforceLocks()
                broadcastCurrentVolumes(forceSend = false)
            }, "enforce", android.os.SystemClock.uptimeMillis() + 80)
        }
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Broadcast to Flutter
    // forceSend=true skips dedup (watchdog, initial, action toggle)
    // forceSend=false applies dedup (ContentObserver rapid-fire)
    // ──────────────────────────────────────────────────────────────────────────

    private var lastMusicVol = -1f
    private var lastCallVol = -1f
    private var lastRingVol = -1f
    private var lastAlarmVol = -1f
    private var lastNotifVol = -1f
    private var lastBrightness = -1f

    private fun streamPct(stream: Int): Float {
        val max = audioManager.getStreamMaxVolume(stream)
        return if (max > 0) (audioManager.getStreamVolume(stream).toFloat() / max) * 100f else 0f
    }

    private fun getBrightnessPct(): Float = try {
        val cur = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS)
        val minB = getMinBrightness()
        val maxB = getMaxBrightness()
        if (maxB > minB) ((cur - minB).toFloat() / (maxB - minB).toFloat()) * 100f else 0f
    } catch (_: Exception) { 0f }

    private fun broadcastCurrentVolumes(forceSend: Boolean = false) {
        val music = streamPct(AudioManager.STREAM_MUSIC)
        val call = streamPct(AudioManager.STREAM_VOICE_CALL)
        val ring = streamPct(AudioManager.STREAM_RING)
        val alarm = streamPct(AudioManager.STREAM_ALARM)
        val notif = streamPct(AudioManager.STREAM_NOTIFICATION)
        val brightness = getBrightnessPct()

        // Skip broadcast if nothing changed (unless forced)
        if (!forceSend &&
            music == lastMusicVol && call == lastCallVol && ring == lastRingVol &&
            alarm == lastAlarmVol && notif == lastNotifVol && brightness == lastBrightness) return

        lastMusicVol = music; lastCallVol = call; lastRingVol = ring
        lastAlarmVol = alarm; lastNotifVol = notif; lastBrightness = brightness

        val intent = Intent(VOLUME_UPDATE_ACTION).apply {
            `package` = packageName
            putExtra("music", music)
            putExtra("call", call)
            putExtra("ring", ring)
            putExtra("alarm", alarm)
            putExtra("notification", notif)
            putExtra("brightness", brightness)
            putExtra("brightness_auto_mode", isAdaptiveBrightness())
            putExtra("media_enabled", config.mediaEnabled)
            putExtra("call_enabled", config.callEnabled)
            putExtra("ring_enabled", config.ringEnabled)
            putExtra("alarm_enabled", config.alarmEnabled)
            putExtra("notif_enabled", config.notifEnabled)
            putExtra("brightness_enabled", config.brightnessEnabled)
            putExtra("bt_startup_enabled", config.btStartupEnabled)
            putExtra("bt_continuous_enabled", config.btContinuousEnabled)
            putExtra("master_enabled", config.masterEnabled)
        }
        sendBroadcast(intent)
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Core Enforcement
    // ──────────────────────────────────────────────────────────────────────────

    private fun checkAndEnforceLocks() {
        if (!config.masterEnabled) return
        if (isEnforcing) return
        isEnforcing = true
        try {
            // Read from in-memory config (instant, no disk I/O)
            val cfg = config

            fun bounded(value: Int): Int = value.coerceIn(0, 100)

            fun enforceStream(stream: Int, enabled: Boolean, minPct: Int, maxPct: Int) {
                if (!enabled) return
                val maxVol = audioManager.getStreamMaxVolume(stream)
                val minPercent = bounded(minPct)
                val maxPercent = bounded(maxPct).coerceAtLeast(minPercent)
                val minVal = (minPercent * maxVol + 99) / 100
                val maxVal = (maxPercent * maxVol) / 100
                val cur = audioManager.getStreamVolume(stream)
                if (cur < minVal) audioManager.setStreamVolume(stream, minVal, 0)
                else if (cur > maxVal) audioManager.setStreamVolume(stream, maxVal, 0)
            }

            enforceStream(AudioManager.STREAM_MUSIC, cfg.mediaEnabled, cfg.mediaMin, cfg.mediaMax)
            enforceStream(AudioManager.STREAM_VOICE_CALL, cfg.callEnabled, cfg.callMin, cfg.callMax)
            enforceStream(AudioManager.STREAM_RING, cfg.ringEnabled, cfg.ringMin, cfg.ringMax)
            enforceStream(AudioManager.STREAM_NOTIFICATION, cfg.notifEnabled, cfg.notifMin, cfg.notifMax)
            enforceStream(AudioManager.STREAM_ALARM, cfg.alarmEnabled, cfg.alarmMin, cfg.alarmMax)

            // Bluetooth Stage A: Startup Protection
            if (btStartupActive && cfg.btStartupEnabled) {
                val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val maxVal = (cfg.btStartupVolume * maxVol) / 100
                val cur = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (cur > maxVal) audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, maxVal, 0)
            }

            // Bluetooth Stage B: Continuous Limiter
            if (cfg.btContinuousEnabled && isBluetoothAudioConnected()) {
                val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val maxVal = (cfg.btContinuousMaxVol * maxVol) / 100
                val cur = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (cur > maxVal) {
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, maxVal, 0)
                    Log.d(TAG, "BT continuous: clamped to ${cfg.btContinuousMaxVol}%")
                }
            }

            // Brightness
            if (cfg.brightnessEnabled && Settings.System.canWrite(this)) {
                if (isAdaptiveBrightness()) {
                    Log.d(TAG, "Brightness skipped: adaptive mode ON")
                } else {
                    val sysMin = getMinBrightness()
                    val sysMax = getMaxBrightness()
                    val maxVal = sysMin + ((cfg.brightnessMax * (sysMax - sysMin)) / 100)
                    val cur = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, sysMax / 2)
                    if (cur > maxVal) {
                        Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE,
                            Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
                        Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, maxVal)
                        Log.d(TAG, "Brightness clamped: cur=$cur max=$maxVal")
                    }
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Enforcement error", e)
        } finally {
            isEnforcing = false
        }
    }
}
