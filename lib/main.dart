import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VolumeApp());
}

class VolumeApp extends StatefulWidget {
  const VolumeApp({super.key});

  @override
  State<VolumeApp> createState() => VolumeAppState();

  static VolumeAppState? of(BuildContext context) =>
      context.findAncestorStateOfType<VolumeAppState>();
}

class VolumeAppState extends State<VolumeApp> {
  ThemeMode _themeMode = ThemeMode.system;

  void toggleTheme() {
    setState(() {
      final isDark = _themeMode == ThemeMode.dark ||
          (_themeMode == ThemeMode.system &&
              WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                  Brightness.dark);
      _themeMode = isDark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Volume Guard',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.deepPurple, brightness: Brightness.light),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.deepPurple, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: const VolumeHomePage(),
    );
  }
}

class VolumeHomePage extends StatefulWidget {
  const VolumeHomePage({super.key});

  @override
  State<VolumeHomePage> createState() => _VolumeHomePageState();
}

class _VolumeHomePageState extends State<VolumeHomePage>
    with WidgetsBindingObserver {
  // Channel names must MATCH the native Android side (MainActivity.kt)
  static const _channel =
      MethodChannel('com.atherpulse.volumeguard/service');
  static const _eventChannel =
      EventChannel('com.atherpulse.volumeguard/events');

  late SharedPreferences _prefs;
  bool _isLoading = true;
  StreamSubscription? _eventSub;
  int _configVersion = 0;

  // Master toggle
  bool _isServiceEnabled = false;

  // ---- Volume Limiters (RangeSlider: min + max) ----
  double _mediaMin = 0, _mediaMax = 100;
  bool _mediaEnabled = false;
  double _callMin = 0, _callMax = 100;
  bool _callEnabled = false;
  double _ringMin = 0, _ringMax = 100;
  bool _ringEnabled = false;
  double _notifMin = 0, _notifMax = 100;
  bool _notifEnabled = false;
  double _alarmMin = 0, _alarmMax = 100;
  bool _alarmEnabled = false;

  // ---- Live values ----
  double _liveMedia = 0, _liveCall = 0, _liveRing = 0,
      _liveAlarm = 0, _liveNotif = 0, _liveBrightness = 0;

  // ---- Bluetooth ----
  bool _btStartupEnabled = false;
  double _btStartupVolume = 30, _btStartupDuration = 5;
  bool _btContinuousEnabled = false;
  double _btContinuousMaxVol = 60;

  // ---- Brightness ----
  bool _brightnessEnabled = false;
  double _brightnessMax = 100;
  bool _brightnessAutoMode = false;

  // ---- Battery ----
  bool _batteryOptimized = true;

  // ---- Accessibility ----
  bool _accessibilityEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPrefs().then((_) {
      if (mounted) setState(() => _isLoading = false);
    }).catchError((Object e) {
      debugPrint('VolumeGuard: _initPrefs error: $e');
      if (mounted) setState(() => _isLoading = false);
    });
    _eventSub = _eventChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        setState(() {
          _liveMedia = (event['music'] as num?)?.toDouble() ?? _liveMedia;
          _liveCall = (event['call'] as num?)?.toDouble() ?? _liveCall;
          _liveRing = (event['ring'] as num?)?.toDouble() ?? _liveRing;
          _liveAlarm = (event['alarm'] as num?)?.toDouble() ?? _liveAlarm;
          _liveNotif = (event['notification'] as num?)?.toDouble() ?? _liveNotif;
          _liveBrightness = (event['brightness'] as num?)?.toDouble() ?? _liveBrightness;
          _brightnessAutoMode = (event['brightness_auto_mode'] as bool?) ?? _brightnessAutoMode;
          if (event.containsKey('media_enabled')) {
            _mediaEnabled = event['media_enabled'] as bool;
          }
          if (event.containsKey('call_enabled')) {
            _callEnabled = event['call_enabled'] as bool;
          }
          if (event.containsKey('ring_enabled')) {
            _ringEnabled = event['ring_enabled'] as bool;
          }
          if (event.containsKey('alarm_enabled')) {
            _alarmEnabled = event['alarm_enabled'] as bool;
          }
          if (event.containsKey('notif_enabled')) {
            _notifEnabled = event['notif_enabled'] as bool;
          }
          if (event.containsKey('brightness_enabled')) {
            _brightnessEnabled = event['brightness_enabled'] as bool;
          }
          if (event.containsKey('bt_startup_enabled')) {
            _btStartupEnabled = event['bt_startup_enabled'] as bool;
          }
          if (event.containsKey('bt_continuous_enabled')) {
            _btContinuousEnabled = event['bt_continuous_enabled'] as bool;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    try {
      _batteryOptimized = !(await _channel.invokeMethod('hasBatteryExemption'));
    } catch (_) {}
    try {
      _accessibilityEnabled = await _channel.invokeMethod('isAccessibilityEnabled') ?? false;
    } catch (_) {}
    if (mounted) setState(() {});
    if (_isServiceEnabled && _accessibilityEnabled && mounted) {
      _pushConfigToService();
    }
  }

  // ----------------------------------------------------------------
  // Push all config to native service via method channel
  // ----------------------------------------------------------------
  void _pushConfigToService() {
    _configVersion++;
    try {
      _channel.invokeMethod('updateLimiterConfig', {
        'version': _configVersion,
        'masterEnabled': _isServiceEnabled,
        'mediaEnabled': _mediaEnabled,
        'mediaMin': _mediaMin.toInt(),
        'mediaMax': _mediaMax.toInt(),
        'callEnabled': _callEnabled,
        'callMin': _callMin.toInt(),
        'callMax': _callMax.toInt(),
        'ringEnabled': _ringEnabled,
        'ringMin': _ringMin.toInt(),
        'ringMax': _ringMax.toInt(),
        'notifEnabled': _notifEnabled,
        'notifMin': _notifMin.toInt(),
        'notifMax': _notifMax.toInt(),
        'alarmEnabled': _alarmEnabled,
        'alarmMin': _alarmMin.toInt(),
        'alarmMax': _alarmMax.toInt(),
        'btStartupEnabled': _btStartupEnabled,
        'btStartupVolume': _btStartupVolume.toInt(),
        'btStartupDuration': _btStartupDuration.toInt(),
        'btContinuousEnabled': _btContinuousEnabled,
        'btContinuousMaxVol': _btContinuousMaxVol.toInt(),
        'brightnessEnabled': _brightnessEnabled,
        'brightnessMax': _brightnessMax.toInt(),
      });
    } catch (_) {}
  }

  // ----------------------------------------------------------------
  // Init
  // ----------------------------------------------------------------
  Future<void> _initPrefs() async {
    _prefs = await SharedPreferences.getInstance();
    _mediaEnabled = _prefs.getBool('media_vol_enabled') ?? false;
    _mediaMin = (_prefs.getInt('media_vol_min') ?? 0).toDouble();
    _mediaMax = (_prefs.getInt('media_vol_max') ?? 100).toDouble();
    _callEnabled = _prefs.getBool('call_vol_enabled') ?? false;
    _callMin = (_prefs.getInt('call_vol_min') ?? 0).toDouble();
    _callMax = (_prefs.getInt('call_vol_max') ?? 100).toDouble();
    _ringEnabled = _prefs.getBool('ring_vol_enabled') ?? false;
    _ringMin = (_prefs.getInt('ring_vol_min') ?? 0).toDouble();
    _ringMax = (_prefs.getInt('ring_vol_max') ?? 100).toDouble();
    _notifEnabled = _prefs.getBool('notif_vol_enabled') ?? false;
    _notifMin = (_prefs.getInt('notif_vol_min') ?? 0).toDouble();
    _notifMax = (_prefs.getInt('notif_vol_max') ?? 100).toDouble();
    _alarmEnabled = _prefs.getBool('alarm_vol_enabled') ?? false;
    _alarmMin = (_prefs.getInt('alarm_vol_min') ?? 0).toDouble();
    _alarmMax = (_prefs.getInt('alarm_vol_max') ?? 100).toDouble();
    _btStartupEnabled = _prefs.getBool('bt_startup_enabled') ?? false;
    _btStartupVolume = (_prefs.getInt('bt_startup_volume') ?? 30).toDouble();
    _btStartupDuration = (_prefs.getInt('bt_startup_duration') ?? 5).toDouble();
    _btContinuousEnabled = _prefs.getBool('bt_continuous_enabled') ?? false;
    _btContinuousMaxVol = (_prefs.getInt('bt_continuous_max_vol') ?? 60).toDouble();
    _brightnessEnabled = _prefs.getBool('brightness_enabled') ?? false;
    _brightnessMax = (_prefs.getInt('brightness_max') ?? 100).toDouble();
    _isServiceEnabled = _prefs.getBool('master_service_enabled') ?? false;
    _saveDefaults();
    try {
      _batteryOptimized = !(await _channel.invokeMethod('hasBatteryExemption'));
    } catch (_) {}
    try {
      _accessibilityEnabled = await _channel.invokeMethod('isAccessibilityEnabled') ?? false;
    } catch (_) {}
    if (_isServiceEnabled) {
      _pushConfigToService();
      _startService();
    }
  }

  void _saveDefaults() {
    void si(String k, int v) => _prefs.setInt(k, _prefs.getInt(k) ?? v);
    void sb(String k, bool v) => _prefs.setBool(k, _prefs.getBool(k) ?? v);
    sb('media_vol_enabled', false); si('media_vol_min', 0); si('media_vol_max', 100);
    sb('call_vol_enabled', false); si('call_vol_min', 0); si('call_vol_max', 100);
    sb('ring_vol_enabled', false); si('ring_vol_min', 0); si('ring_vol_max', 100);
    sb('notif_vol_enabled', false); si('notif_vol_min', 0); si('notif_vol_max', 100);
    sb('alarm_vol_enabled', false); si('alarm_vol_min', 0); si('alarm_vol_max', 100);
    sb('bt_startup_enabled', false); si('bt_startup_volume', 30); si('bt_startup_duration', 5);
    sb('bt_continuous_enabled', false); si('bt_continuous_max_vol', 60);
    sb('brightness_enabled', false); si('brightness_max', 100);
    sb('master_service_enabled', false);
  }

  Future<void> _requestPermissions() async {
    await Permission.notification.request();
    await Permission.accessNotificationPolicy.request();
    try {
      if (!(await _channel.invokeMethod('hasWriteSettingsPermission'))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Grant Write Settings for brightness control.')));
        }
        await _channel.invokeMethod('requestWriteSettingsPermission');
      }
    } catch (_) {}
  }

  Future<void> _startService() async {
    await _requestPermissions();
    // Check accessibility status first
    try {
      _accessibilityEnabled = await _channel.invokeMethod('isAccessibilityEnabled') ?? false;
    } catch (_) {}
    if (!_accessibilityEnabled) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enable Accessibility Service first.')));
      }
      try { await _channel.invokeMethod('requestAccessibility'); } catch (_) {}
      return;
    }
    // Accessibility is enabled — service is running. Push config.
    _pushConfigToService();
    debugPrint('VolumeGuard: Config pushed to accessibility service');
  }

  Future<void> _stopService() async {
    // AccessibilityService can't be stopped programmatically — guide user to settings
    try {
      await _channel.invokeMethod('stopService');
    } catch (_) {}
  }

  void _onMasterToggle(bool v) {
    setState(() => _isServiceEnabled = v);
    _prefs.setBool('master_service_enabled', v);
    if (v) {
      _startService();
    }
    // Push config so service knows master state (sub-limiter states preserved)
    _pushConfigToService();
    if (!v) {
      _stopService();
    }
  }

  void _sb(String k, bool v) => _prefs.setBool(k, v);
  void _si(String k, double v) => _prefs.setInt(k, v.toInt());

  // ----------------------------------------------------------------
  // Widgets
  // ----------------------------------------------------------------
  Widget _sectionHeader(String title, {IconData? icon}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 16, color: cs.onSurfaceVariant), const SizedBox(width: 6)],
        Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _rangeCard({
    required String title, required IconData icon,
    required RangeValues values, required bool enabled, required double live,
    required ValueChanged<RangeValues> onChanged, required ValueChanged<RangeValues> onEnd,
    required ValueChanged<bool> onToggle,
    required String minKey, required String maxKey, required String enabledKey,
  }) {
    final cs = Theme.of(context).colorScheme;
    final masterOn = _isServiceEnabled;
    final active = (enabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: (enabled && masterOn) ? cs.primary.withValues(alpha: 0.4) : Colors.transparent, width: 1.5)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(icon, size: 20, color: (enabled && masterOn) ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if (masterOn) Text('Live: ${live.round()}%', style: TextStyle(fontSize: 11, color: cs.secondary, fontWeight: FontWeight.w500)),
              ])),
              Transform.scale(scale: 0.8,
                child: Switch.adaptive(value: enabled && masterOn,
                  onChanged: masterOn ? (v) { onToggle(v); _sb(enabledKey, v); _pushConfigToService(); } : null,
                  activeTrackColor: cs.primary)),
            ]),
            Row(children: [
              SizedBox(width: 30, child: Text('${values.start.round()}%', style: const TextStyle(fontSize: 10), textAlign: TextAlign.center)),
              Expanded(child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  activeTrackColor: active, thumbColor: active,
                  rangeThumbShape: const RoundRangeSliderThumbShape(enabledThumbRadius: 7),
                  rangeTrackShape: const RoundedRectRangeSliderTrackShape()),
                child: RangeSlider(values: values, min: 0, max: 100, divisions: 100,
                  onChanged: masterOn ? onChanged : null,
                  onChangeEnd: masterOn ? (v) { onEnd(v); _si(minKey, v.start); _si(maxKey, v.end); _pushConfigToService(); } : null),
              )),
              SizedBox(width: 30, child: Text('${values.end.round()}%', style: const TextStyle(fontSize: 10), textAlign: TextAlign.center)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _singleSliderCard({
    required String title, required String subtitle, required IconData icon,
    required double value, required double live, required bool enabled,
    required ValueChanged<double> onChanged, required ValueChanged<bool> onToggle,
    required String valueKey, required String enabledKey, String? warning,
  }) {
    final cs = Theme.of(context).colorScheme;
    final masterOn = _isServiceEnabled;
    final active = (enabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: (enabled && masterOn) ? cs.primary.withValues(alpha: 0.4) : Colors.transparent, width: 1.5)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(icon, size: 20, color: (enabled && masterOn) ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if (subtitle.isNotEmpty && masterOn) Text(subtitle, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              ])),
              Transform.scale(scale: 0.8,
                child: Switch.adaptive(value: enabled && masterOn,
                  onChanged: masterOn ? (v) { onToggle(v); _sb(enabledKey, v); _pushConfigToService(); } : null,
                  activeTrackColor: cs.primary)),
            ]),
            if (warning != null && enabled && masterOn)
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [
                Icon(Icons.warning_amber, size: 14, color: Colors.orange),
                const SizedBox(width: 4),
                Expanded(child: Text(warning, style: const TextStyle(fontSize: 10, color: Colors.orange))),
              ])),
            Row(children: [
              const SizedBox(width: 24, child: Text('0%', style: TextStyle(fontSize: 10), textAlign: TextAlign.center)),
              Expanded(child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  activeTrackColor: active, thumbColor: active),
                child: Slider(value: value, min: 0, max: 100, divisions: 100,
                  onChanged: masterOn ? onChanged : null,
                  onChangeEnd: masterOn ? (v) { _si(valueKey, v); _pushConfigToService(); } : null),
              )),
              SizedBox(width: 28, child: Text('${value.round()}%',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold,
                  color: (enabled && masterOn) ? cs.primary : cs.onSurfaceVariant), textAlign: TextAlign.center)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _btStartupCard() {
    final cs = Theme.of(context).colorScheme;
    final masterOn = _isServiceEnabled;
    final active = (_btStartupEnabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: (_btStartupEnabled && masterOn) ? cs.primary.withValues(alpha: 0.4) : Colors.transparent, width: 1.5)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(Icons.bluetooth_connected, size: 20, color: (_btStartupEnabled && masterOn) ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Bluetooth Startup Protection', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if (_btStartupEnabled && masterOn) Text('Forces volume on BT connect', style: TextStyle(fontSize: 11, color: cs.secondary)),
              ])),
              Transform.scale(scale: 0.8,
                child: Switch.adaptive(value: _btStartupEnabled && masterOn,
                  onChanged: masterOn ? (v) { setState(() => _btStartupEnabled = v); _sb('bt_startup_enabled', v); _pushConfigToService(); } : null,
                  activeTrackColor: cs.primary)),
            ]),
            if (_btStartupEnabled && masterOn) ...[
              const SizedBox(height: 2),
              Row(children: [
                Icon(Icons.volume_up, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 6), const Text('Start Vol', style: TextStyle(fontSize: 10)),
                const Spacer(),
                Text('${_btStartupVolume.round()}%', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: cs.primary)),
              ]),
              Row(children: [
                const SizedBox(width: 24),
                Expanded(child: SliderTheme(data: SliderTheme.of(context).copyWith(trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7), activeTrackColor: active, thumbColor: active),
                  child: Slider(value: _btStartupVolume, min: 0, max: 100, divisions: 100,
                    onChanged: (v) => setState(() => _btStartupVolume = v),
                    onChangeEnd: (v) { _si('bt_startup_volume', v); _pushConfigToService(); })),
                ),
                const SizedBox(width: 28),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                Icon(Icons.timer, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 6), const Text('Duration', style: TextStyle(fontSize: 10)),
                const Spacer(),
                Text('${_btStartupDuration.round()}s', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: cs.primary)),
              ]),
              Row(children: [
                const SizedBox(width: 24),
                Expanded(child: SliderTheme(data: SliderTheme.of(context).copyWith(trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7), activeTrackColor: active, thumbColor: active),
                  child: Slider(value: _btStartupDuration, min: 1, max: 15, divisions: 14,
                    onChanged: (v) => setState(() => _btStartupDuration = v),
                    onChangeEnd: (v) { _si('bt_startup_duration', v); _pushConfigToService(); })),
                ),
                const SizedBox(width: 28),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------
  // Widget: Permission Request Button
  // ----------------------------------------------------------------
  Widget _permissionButton({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Icon(icon, size: 22, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurface)),
              Text(subtitle, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            ])),
            Icon(Icons.chevron_right, size: 20, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: const Text('Volume Guard', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        actions: [IconButton(icon: const Icon(Icons.brightness_6, size: 20), onPressed: () => VolumeApp.of(context)?.toggleTheme())],
        centerTitle: false,
      ),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), children: [
        // Master Switch
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: _isServiceEnabled
                ? [cs.primaryContainer, cs.secondaryContainer]
                : [cs.surfaceContainerHighest, cs.surfaceContainerHighest],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(16),
            boxShadow: _isServiceEnabled
                ? [BoxShadow(color: cs.primary.withValues(alpha: 0.18), blurRadius: 10, offset: const Offset(0, 3))]
                : []),
          child: Row(children: [
            Icon(_isServiceEnabled ? Icons.shield : Icons.shield_outlined, size: 26,
              color: _isServiceEnabled ? cs.onPrimaryContainer : cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Background Protection', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold,
                color: _isServiceEnabled ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
              Text(_isServiceEnabled ? 'Active & Monitoring' : 'Disabled',
                style: TextStyle(fontSize: 11, color: _isServiceEnabled ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
            ])),
            Transform.scale(scale: 0.85,
              child: Switch.adaptive(value: _isServiceEnabled, onChanged: _onMasterToggle)),
          ]),
        ),
        const SizedBox(height: 6),

        // Accessibility Banner
        if (!_accessibilityEnabled && _isServiceEnabled)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.red.withValues(alpha: 0.3))),
            child: Row(children: [
              const Icon(Icons.accessibility_new, size: 18, color: Colors.red),
              const SizedBox(width: 8),
              Expanded(child: Text('Accessibility Service is required for background volume monitoring to work.',
                style: TextStyle(fontSize: 11, color: Colors.red.shade800))),
              TextButton(
                onPressed: () async { try { await _channel.invokeMethod('requestAccessibility'); } catch (_) {} },
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: const Text('ENABLE', style: TextStyle(fontSize: 11))),
            ]),
          ),

        // Battery Banner
        if (_batteryOptimized && _isServiceEnabled)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.orange.withValues(alpha: 0.3))),
            child: Row(children: [
              const Icon(Icons.battery_alert, size: 18, color: Colors.orange),
              const SizedBox(width: 8),
              Expanded(child: Text('Battery optimization may prevent background monitoring.',
                style: TextStyle(fontSize: 11, color: Colors.orange.shade800))),
              TextButton(
                onPressed: () async { try { await _channel.invokeMethod('requestBatteryExemption'); } catch (_) {} },
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: const Text('FIX', style: TextStyle(fontSize: 11))),
            ]),
          ),

        // VOLUME LIMITERS
        _sectionHeader('VOLUME LIMITERS', icon: Icons.volume_up),
        _rangeCard(title: 'Media Volume', icon: Icons.music_note, values: RangeValues(_mediaMin, _mediaMax),
          enabled: _mediaEnabled, live: _liveMedia,
          onChanged: (v) => setState(() { _mediaMin = v.start; _mediaMax = v.end; }),
          onEnd: (v) {}, onToggle: (v) => setState(() => _mediaEnabled = v),
          minKey: 'media_vol_min', maxKey: 'media_vol_max', enabledKey: 'media_vol_enabled'),
        _rangeCard(title: 'Call Volume', icon: Icons.phone_in_talk, values: RangeValues(_callMin, _callMax),
          enabled: _callEnabled, live: _liveCall,
          onChanged: (v) => setState(() { _callMin = v.start; _callMax = v.end; }),
          onEnd: (v) {}, onToggle: (v) => setState(() => _callEnabled = v),
          minKey: 'call_vol_min', maxKey: 'call_vol_max', enabledKey: 'call_vol_enabled'),
        _rangeCard(title: 'Ringtone Volume', icon: Icons.ring_volume, values: RangeValues(_ringMin, _ringMax),
          enabled: _ringEnabled, live: _liveRing,
          onChanged: (v) => setState(() { _ringMin = v.start; _ringMax = v.end; }),
          onEnd: (v) {}, onToggle: (v) => setState(() => _ringEnabled = v),
          minKey: 'ring_vol_min', maxKey: 'ring_vol_max', enabledKey: 'ring_vol_enabled'),
        _rangeCard(title: 'Notification Volume', icon: Icons.notifications_active, values: RangeValues(_notifMin, _notifMax),
          enabled: _notifEnabled, live: _liveNotif,
          onChanged: (v) => setState(() { _notifMin = v.start; _notifMax = v.end; }),
          onEnd: (v) {}, onToggle: (v) => setState(() => _notifEnabled = v),
          minKey: 'notif_vol_min', maxKey: 'notif_vol_max', enabledKey: 'notif_vol_enabled'),
        _rangeCard(title: 'Alarm Volume', icon: Icons.access_alarms, values: RangeValues(_alarmMin, _alarmMax),
          enabled: _alarmEnabled, live: _liveAlarm,
          onChanged: (v) => setState(() { _alarmMin = v.start; _alarmMax = v.end; }),
          onEnd: (v) {}, onToggle: (v) => setState(() => _alarmEnabled = v),
          minKey: 'alarm_vol_min', maxKey: 'alarm_vol_max', enabledKey: 'alarm_vol_enabled'),
        const SizedBox(height: 4),

        // BLUETOOTH PROTECTION
        _sectionHeader('BLUETOOTH PROTECTION', icon: Icons.bluetooth),
        _btStartupCard(),
        _singleSliderCard(title: 'Bluetooth Continuous Limiter', subtitle: 'Clamps when BT audio active',
          icon: Icons.bluetooth_audio, value: _btContinuousMaxVol, live: _liveMedia,
          enabled: _btContinuousEnabled, onChanged: (v) => setState(() => _btContinuousMaxVol = v),
          onToggle: (v) => setState(() => _btContinuousEnabled = v),
          valueKey: 'bt_continuous_max_vol', enabledKey: 'bt_continuous_enabled'),
        const SizedBox(height: 4),

        // DISPLAY
        _sectionHeader('DISPLAY', icon: Icons.brightness_high),
        _singleSliderCard(title: 'Screen Brightness', subtitle: '', icon: Icons.brightness_medium,
          value: _brightnessMax, live: _liveBrightness, enabled: _brightnessEnabled,
          onChanged: (v) => setState(() => _brightnessMax = v),
          onToggle: (v) => setState(() => _brightnessEnabled = v),
          valueKey: 'brightness_max', enabledKey: 'brightness_enabled',
          warning: _brightnessAutoMode && _brightnessEnabled
              ? 'Adaptive brightness is ON. Limiter disabled while auto mode is active.' : null),
    const SizedBox(height: 12),

    // ---- PERMISSIONS Section ----
    _sectionHeader('PERMISSIONS', icon: Icons.shield_outlined),
    _permissionButton(
      icon: Icons.accessibility_new,
      title: 'Accessibility Service',
      subtitle: _accessibilityEnabled ? 'Enabled ✓' : 'Required for background volume monitoring',
      onTap: () async {
        try { await _channel.invokeMethod('requestAccessibility'); } catch (_) {}
      },
    ),
    _permissionButton(
      icon: Icons.notifications_outlined,
      title: 'Notification Permission',
      subtitle: 'Required for foreground service notification',
      onTap: () async => await Permission.notification.request(),
    ),
    _permissionButton(
      icon: Icons.do_not_disturb_alt_outlined,
      title: 'DND Access',
      subtitle: 'Required for notification policy access',
      onTap: () async => await Permission.accessNotificationPolicy.request(),
    ),
    _permissionButton(
      icon: Icons.settings_brightness_outlined,
      title: 'Write Settings',
      subtitle: 'Required for brightness control',
      onTap: () async {
        try { await _channel.invokeMethod('requestWriteSettingsPermission'); } catch (_) {}
      },
    ),
    _permissionButton(
      icon: Icons.battery_alert_outlined,
      title: 'Battery Optimization Exemption',
      subtitle: 'Prevents service from being killed',
      onTap: () async {
        try { await _channel.invokeMethod('requestBatteryExemption'); } catch (_) {}
      },
    ),
    const SizedBox(height: 20),
  ]),
    );
  }
}
