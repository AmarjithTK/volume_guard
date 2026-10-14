import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'state/app_state.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Top-level state container; handed to the widget tree via InheritedNotifier.
  final state = VolumeGuardState();
  await state.load();
  runApp(VolumeApp(state: state));
}

/// InheritedNotifier wrapper so widgets can grab the live [VolumeGuardState]
/// with the usual `VolumeGuardScope.of(context)` pattern.
class VolumeGuardScope extends InheritedNotifier<VolumeGuardState> {
  const VolumeGuardScope({
    super.key,
    required VolumeGuardState super.notifier,
    required super.child,
  });

  static VolumeGuardState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<VolumeGuardScope>();
    assert(scope != null, 'VolumeGuardScope not found in widget tree');
    return scope!.notifier!;
  }
}

class VolumeApp extends StatefulWidget {
  const VolumeApp({super.key, required this.state});
  final VolumeGuardState state;

  @override
  State<VolumeApp> createState() => _VolumeAppState();
}

class _VolumeAppState extends State<VolumeApp> {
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
    return VolumeGuardScope(
      notifier: widget.state,
      child: MaterialApp(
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
      ),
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
  static const _channel =
      MethodChannel('com.atherpulse.volumeguard/service');
  static const _eventChannel =
      EventChannel('com.atherpulse.volumeguard/events');

  late final VolumeGuardState _state;
  StreamSubscription<dynamic>? _eventSub;
  int _configVersion = 0;
  bool _isLoading = true;
  bool _eventSubAttached = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Resolve inherited state and wire the event stream once.
    if (!_eventSubAttached) {
      _state = VolumeGuardScope.of(context);
      _eventSub = _eventChannel.receiveBroadcastStream().listen((event) {
        if (event is Map) {
          _state.applyEvent(Map<String, dynamic>.from(event));
        }
      }, onError: (Object error) {
        debugPrint('VolumeGuard: event stream failed: $error');
      });
      _eventSubAttached = true;
    }
  }

  Future<void> _bootstrap() async {
    try {
      final bat = await _channel.invokeMethod('hasBatteryExemption');
      _state.setBatteryOptimized(!(bat as bool? ?? false));
    } catch (_) {}
    try {
      final acc = await _channel.invokeMethod('isAccessibilityEnabled');
      _state.setAccessibilityEnabled(acc as bool? ?? false);
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
    if (_state.isServiceEnabled && _state.accessibilityEnabled) {
      _pushConfigToService();
      _startService();
    }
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
      final bat = await _channel.invokeMethod('hasBatteryExemption');
      _state.setBatteryOptimized(!(bat as bool? ?? false));
    } catch (_) {}
    try {
      final acc = await _channel.invokeMethod('isAccessibilityEnabled');
      _state.setAccessibilityEnabled(acc as bool? ?? false);
    } catch (_) {}
    if (_state.isServiceEnabled && _state.accessibilityEnabled) {
      _pushConfigToService();
    }
  }

  Future<void> _pushConfigToService() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _configVersion = now > _configVersion ? now : _configVersion + 1;
    final s = _state;
    try {
      await _channel.invokeMethod('updateLimiterConfig', {
        'version': _configVersion,
        'masterEnabled': s.isServiceEnabled,
        'mediaEnabled': s.mediaEnabled,
        'mediaMin': s.mediaMin.toInt(),
        'mediaMax': s.mediaMax.toInt(),
        'callEnabled': s.callEnabled,
        'callMin': s.callMin.toInt(),
        'callMax': s.callMax.toInt(),
        'ringEnabled': s.ringEnabled,
        'ringMin': s.ringMin.toInt(),
        'ringMax': s.ringMax.toInt(),
        'notifEnabled': s.notifEnabled,
        'notifMin': s.notifMin.toInt(),
        'notifMax': s.notifMax.toInt(),
        'alarmEnabled': s.alarmEnabled,
        'alarmMin': s.alarmMin.toInt(),
        'alarmMax': s.alarmMax.toInt(),
        'btStartupEnabled': s.btStartupEnabled,
        'btStartupVolume': s.btStartupVolume.toInt(),
        'btStartupDuration': s.btStartupDuration.toInt(),
        'btContinuousEnabled': s.btContinuousEnabled,
        'btContinuousMaxVol': s.btContinuousMaxVol.toInt(),
        'brightnessEnabled': s.brightnessEnabled,
        'brightnessMax': s.brightnessMax.toInt(),
      });
    } catch (e) {
      debugPrint('VolumeGuard: config update failed: $e');
    }
  }

  Future<void> _requestPermissions() async {
    await Permission.notification.request();
    await Permission.accessNotificationPolicy.request();
    try {
      if (!(await _channel.invokeMethod('hasWriteSettingsPermission'))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Grant Write Settings for brightness control.')));
        }
        await _channel.invokeMethod('requestWriteSettingsPermission');
      }
    } catch (_) {}
  }

  Future<void> _startService() async {
    await _requestPermissions();
    bool acc;
    try {
      acc = await _channel.invokeMethod('isAccessibilityEnabled') as bool? ?? false;
    } catch (_) {
      acc = false;
    }
    _state.setAccessibilityEnabled(acc);
    if (!acc) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Please enable Accessibility Service first.')));
      }
      try {
        await _channel.invokeMethod('requestAccessibility');
      } catch (_) {}
      return;
    }
    _pushConfigToService();
    debugPrint('VolumeGuard: Config pushed to accessibility service');
  }

  Future<void> _setBrightness(int pct) async {
    try {
      await _channel.invokeMethod('setBrightness', pct);
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (e.code == 'NO_WRITE_SETTINGS') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Grant Write Settings to control brightness.')));
        await _channel.invokeMethod('requestWriteSettingsPermission');
      } else {
        debugPrint('VolumeGuard: setBrightness failed: ${e.message}');
      }
    } catch (_) {}
  }

  void _onMasterToggle(bool v) {
    _state.setMaster(v);
    if (v) {
      _startService();
    }
    _pushConfigToService();
  }

  // ----------------------------------------------------------------
  // Widgets
  // ----------------------------------------------------------------
  Widget _sectionHeader(String title, {IconData? icon}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Row(children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6)
        ],
        Text(title,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _rangeCard({
    required String title,
    required IconData icon,
    required RangeValues values,
    required bool enabled,
    required double live,
    required ValueChanged<RangeValues> onChanged,
    required ValueChanged<RangeValues> onEnd,
    required ValueChanged<bool> onToggle,
    required bool masterOn,
  }) {
    final cs = Theme.of(context).colorScheme;
    final active = (enabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(icon,
                  size: 20,
                  color: (enabled && masterOn)
                      ? cs.primary
                      : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    if (masterOn)
                      Text('Live: ${live.round()}%',
                          style: TextStyle(
                              fontSize: 11,
                              color: cs.secondary,
                              fontWeight: FontWeight.w500)),
                  ])),
              Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(
                      value: enabled && masterOn,
                      onChanged: masterOn
                          ? (v) {
                              onToggle(v);
                              _pushConfigToService();
                            }
                          : null,
                      activeTrackColor: cs.primary)),
            ]),
            Row(children: [
              SizedBox(
                  width: 30,
                  child: Text('${values.start.round()}%',
                      style: const TextStyle(fontSize: 10),
                      textAlign: TextAlign.center)),
              Expanded(
                  child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    activeTrackColor: active,
                    thumbColor: active,
                    rangeThumbShape:
                        const RoundRangeSliderThumbShape(enabledThumbRadius: 7),
                    rangeTrackShape: const RoundedRectRangeSliderTrackShape()),
                child: RangeSlider(
                    values: values,
                    min: 0,
                    max: 100,
                    divisions: 100,
                    onChanged: masterOn ? onChanged : null,
                    onChangeEnd: masterOn
                        ? (v) {
                            onEnd(v);
                            _pushConfigToService();
                          }
                        : null),
              )),
              SizedBox(
                  width: 30,
                  child: Text('${values.end.round()}%',
                      style: const TextStyle(fontSize: 10),
                      textAlign: TextAlign.center)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _singleSliderCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required double value,
    required double live,
    required bool enabled,
    required ValueChanged<double> onChanged,
    required ValueChanged<bool> onToggle,
    required bool masterOn,
    String? warning,
  }) {
    final cs = Theme.of(context).colorScheme;
    final active = (enabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(icon,
                  size: 20,
                  color: (enabled && masterOn)
                      ? cs.primary
                      : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    if (subtitle.isNotEmpty && masterOn)
                      Text(subtitle,
                          style: TextStyle(
                              fontSize: 11, color: cs.onSurfaceVariant)),
                  ])),
              Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(
                      value: enabled && masterOn,
                      onChanged: masterOn
                          ? (v) {
                              onToggle(v);
                              _pushConfigToService();
                            }
                          : null,
                      activeTrackColor: cs.primary)),
            ]),
            if (warning != null && enabled && masterOn)
              Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    const Icon(Icons.warning_amber,
                        size: 14, color: Colors.orange),
                    const SizedBox(width: 4),
                    Expanded(
                        child: Text(warning,
                            style: const TextStyle(
                                fontSize: 10, color: Colors.orange))),
                  ])),
            Row(children: [
              const SizedBox(
                  width: 24,
                  child: Text('0%',
                      style: TextStyle(fontSize: 10),
                      textAlign: TextAlign.center)),
              Expanded(
                  child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    activeTrackColor: active,
                    thumbColor: active),
                child: Slider(
                    value: value,
                    min: 0,
                    max: 100,
                    divisions: 100,
                    onChanged: masterOn ? onChanged : null,
                    onChangeEnd: masterOn
                        ? (v) {
                            onChanged(v);
                            _pushConfigToService();
                          }
                        : null),
              )),
              SizedBox(
                  width: 28,
                  child: Text('${value.round()}%',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: (enabled && masterOn)
                              ? cs.primary
                              : cs.onSurfaceVariant),
                      textAlign: TextAlign.center)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _brightnessControlCard(VolumeGuardState s) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(children: [
          Row(children: [
            Icon(Icons.light_mode, size: 20, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('Brightness Control',
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  Text('Drag to set current screen brightness',
                      style:
                          TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ])),
            Text('${s.brightnessControl.round()}%',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.primary)),
          ]),
          Row(children: [
            const SizedBox(
                width: 24,
                child: Text('0%',
                    style: TextStyle(fontSize: 10),
                    textAlign: TextAlign.center)),
            Expanded(
                child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  activeTrackColor: cs.primary,
                  thumbColor: cs.primary),
              child: Slider(
                  value: s.brightnessControl,
                  min: 0,
                  max: 100,
                  divisions: 100,
                  onChangeStart: (_) => s.setBrightnessDragging(true),
                  onChanged: (v) {
                    s.setBrightnessControl(v);
                    _setBrightness(v.round());
                  },
                  onChangeEnd: (_) {
                    s.setBrightnessDragging(false);
                    _setBrightness(s.brightnessControl.round());
                  }),
            )),
            const SizedBox(
                width: 28,
                child: Text('100%',
                    style: TextStyle(fontSize: 10),
                    textAlign: TextAlign.center)),
          ]),
        ]),
      ),
    );
  }

  Widget _btStartupCard(VolumeGuardState s) {
    final cs = Theme.of(context).colorScheme;
    final masterOn = s.isServiceEnabled;
    final active =
        (s.btStartupEnabled && masterOn) ? cs.primary : cs.secondary;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Opacity(
        opacity: masterOn ? 1.0 : 0.45,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              Icon(Icons.bluetooth_connected,
                  size: 20,
                  color: (s.btStartupEnabled && masterOn)
                      ? cs.primary
                      : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('Bluetooth Startup Protection',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    if (s.btStartupEnabled && masterOn)
                      Text('Forces volume on BT connect',
                          style: TextStyle(
                              fontSize: 11, color: cs.secondary)),
                  ])),
              Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(
                      value: s.btStartupEnabled && masterOn,
                      onChanged: masterOn
                          ? (v) {
                              s.setBtStartupEnabled(v);
                              _pushConfigToService();
                            }
                          : null,
                      activeTrackColor: cs.primary)),
            ]),
            if (s.btStartupEnabled && masterOn) ...[
              const SizedBox(height: 2),
              Row(children: [
                Icon(Icons.volume_up, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                const Text('Start Vol', style: TextStyle(fontSize: 10)),
                const Spacer(),
                Text('${s.btStartupVolume.round()}%',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: cs.primary)),
              ]),
              Row(children: [
                const SizedBox(width: 24),
                Expanded(
                    child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7),
                      activeTrackColor: active,
                      thumbColor: active),
                  child: Slider(
                      value: s.btStartupVolume,
                      min: 0,
                      max: 100,
                      divisions: 100,
                      onChanged: (v) => s.setBtStartupVolume(v),
                      onChangeEnd: (v) {
                        s.setBtStartupVolume(v);
                        _pushConfigToService();
                      }),
                )),
                const SizedBox(width: 28),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                Icon(Icons.timer, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                const Text('Duration', style: TextStyle(fontSize: 10)),
                const Spacer(),
                Text('${s.btStartupDuration.round()}s',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: cs.primary)),
              ]),
              Row(children: [
                const SizedBox(width: 24),
                Expanded(
                    child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7),
                      activeTrackColor: active,
                      thumbColor: active),
                  child: Slider(
                      value: s.btStartupDuration,
                      min: 1,
                      max: 15,
                      divisions: 14,
                      onChanged: (v) => s.setBtStartupDuration(v),
                      onChangeEnd: (v) {
                        s.setBtStartupDuration(v);
                        _pushConfigToService();
                      }),
                )),
                const SizedBox(width: 28),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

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
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface)),
                  Text(subtitle,
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ])),
            Icon(Icons.chevron_right, size: 20, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final cs = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final s = _state;
        return Scaffold(
          backgroundColor: cs.surface,
          appBar: AppBar(
            title: const Text('Volume Guard',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            actions: [
              IconButton(
                  icon: const Icon(Icons.brightness_6, size: 20),
                  onPressed: () =>
                      (context.findAncestorStateOfType<_VolumeAppState>())
                          ?.toggleTheme())
            ],
            centerTitle: false,
          ),
          body: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              children: [
                // Master Switch
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        colors: s.isServiceEnabled
                            ? [cs.primaryContainer, cs.secondaryContainer]
                            : [
                                cs.surfaceContainerHighest,
                                cs.surfaceContainerHighest
                              ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: s.isServiceEnabled
                        ? [
                            BoxShadow(
                                color: cs.primary.withValues(alpha: 0.18),
                                blurRadius: 10,
                                offset: const Offset(0, 3))
                          ]
                        : [],
                  ),
                  child: Row(children: [
                    Icon(s.isServiceEnabled ? Icons.shield : Icons.shield_outlined,
                        size: 26,
                        color: s.isServiceEnabled
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Background Protection',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: s.isServiceEnabled
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant)),
                          Text(s.isServiceEnabled
                              ? 'Active & Monitoring'
                              : 'Disabled',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: s.isServiceEnabled
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant)),
                        ])),
                    Transform.scale(
                        scale: 0.85,
                        child: Switch.adaptive(
                            value: s.isServiceEnabled,
                            onChanged: _onMasterToggle)),
                  ]),
                ),
                const SizedBox(height: 6),

                // Accessibility Banner
                if (!s.accessibilityEnabled && s.isServiceEnabled)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.red.withValues(alpha: 0.3))),
                    child: Row(children: [
                      const Icon(Icons.accessibility_new,
                          size: 18, color: Colors.red),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              'Accessibility Service is required for background volume monitoring to work.',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.red.shade800))),
                      TextButton(
                        onPressed: () async {
                          try {
                            await _channel.invokeMethod('requestAccessibility');
                          } catch (_) {}
                        },
                        style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        child: const Text('ENABLE',
                            style: TextStyle(fontSize: 11)),
                      ),
                    ]),
                  ),

                // Battery Banner
                if (s.batteryOptimized && s.isServiceEnabled)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.3))),
                    child: Row(children: [
                      const Icon(Icons.battery_alert,
                          size: 18, color: Colors.orange),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              'Battery optimization may prevent background monitoring.',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.orange.shade800))),
                      TextButton(
                        onPressed: () async {
                          try {
                            await _channel.invokeMethod(
                                'requestBatteryExemption');
                          } catch (_) {}
                        },
                        style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        child: const Text('FIX', style: TextStyle(fontSize: 11)),
                      ),
                    ]),
                  ),

                // VOLUME LIMITERS
                _sectionHeader('VOLUME LIMITERS', icon: Icons.volume_up),
                _rangeCard(
                    title: 'Media Volume',
                    icon: Icons.music_note,
                    values: RangeValues(s.mediaMin, s.mediaMax),
                    enabled: s.mediaEnabled,
                    live: s.liveMedia,
                    masterOn: s.isServiceEnabled,
                    onChanged: (v) => s.setMediaRange(v.start, v.end),
                    onEnd: (v) => s.setMediaRange(v.start, v.end),
                    onToggle: s.setMediaEnabled),
                _rangeCard(
                    title: 'Call Volume',
                    icon: Icons.phone_in_talk,
                    values: RangeValues(s.callMin, s.callMax),
                    enabled: s.callEnabled,
                    live: s.liveCall,
                    masterOn: s.isServiceEnabled,
                    onChanged: (v) => s.setCallRange(v.start, v.end),
                    onEnd: (v) => s.setCallRange(v.start, v.end),
                    onToggle: s.setCallEnabled),
                _rangeCard(
                    title: 'Ringtone Volume',
                    icon: Icons.ring_volume,
                    values: RangeValues(s.ringMin, s.ringMax),
                    enabled: s.ringEnabled,
                    live: s.liveRing,
                    masterOn: s.isServiceEnabled,
                    onChanged: (v) => s.setRingRange(v.start, v.end),
                    onEnd: (v) => s.setRingRange(v.start, v.end),
                    onToggle: s.setRingEnabled),
                _rangeCard(
                    title: 'Notification Volume',
                    icon: Icons.notifications_active,
                    values: RangeValues(s.notifMin, s.notifMax),
                    enabled: s.notifEnabled,
                    live: s.liveNotif,
                    masterOn: s.isServiceEnabled,
                    onChanged: (v) => s.setNotifRange(v.start, v.end),
                    onEnd: (v) => s.setNotifRange(v.start, v.end),
                    onToggle: s.setNotifEnabled),
                _rangeCard(
                    title: 'Alarm Volume',
                    icon: Icons.access_alarms,
                    values: RangeValues(s.alarmMin, s.alarmMax),
                    enabled: s.alarmEnabled,
                    live: s.liveAlarm,
                    masterOn: s.isServiceEnabled,
                    onChanged: (v) => s.setAlarmRange(v.start, v.end),
                    onEnd: (v) => s.setAlarmRange(v.start, v.end),
                    onToggle: s.setAlarmEnabled),
                const SizedBox(height: 4),

                // BLUETOOTH PROTECTION
                _sectionHeader('BLUETOOTH PROTECTION', icon: Icons.bluetooth),
                _btStartupCard(s),
                _singleSliderCard(
                    title: 'Bluetooth Continuous Limiter',
                    subtitle: 'Clamps when BT audio active',
                    icon: Icons.bluetooth_audio,
                    value: s.btContinuousMaxVol,
                    live: s.liveMedia,
                    enabled: s.btContinuousEnabled,
                    masterOn: s.isServiceEnabled,
                    onChanged: s.setBtContinuousMaxVol,
                    onToggle: s.setBtContinuousEnabled),
                const SizedBox(height: 4),

                // DISPLAY
                _sectionHeader('DISPLAY', icon: Icons.brightness_high),
                _singleSliderCard(
                    title: 'Screen Brightness',
                    subtitle: '',
                    icon: Icons.brightness_medium,
                    value: s.brightnessMax,
                    live: s.liveBrightness,
                    enabled: s.brightnessEnabled,
                    masterOn: s.isServiceEnabled,
                    onChanged: s.setBrightnessMax,
                    onToggle: s.setBrightnessEnabled,
                    warning: s.brightnessAutoMode && s.brightnessEnabled
                        ? 'Adaptive brightness is ON. Limiter disabled while auto mode is active.'
                        : null),
                _brightnessControlCard(s),
                const SizedBox(height: 12),

                // PERMISSIONS
                _sectionHeader('PERMISSIONS', icon: Icons.shield_outlined),
                _permissionButton(
                    icon: Icons.accessibility_new,
                    title: 'Accessibility Service',
                    subtitle: s.accessibilityEnabled
                        ? 'Enabled ✓'
                        : 'Required for background volume monitoring',
                    onTap: () async {
                      try {
                        await _channel.invokeMethod('requestAccessibility');
                      } catch (_) {}
                    }),
                _permissionButton(
                    icon: Icons.notifications_outlined,
                    title: 'Notification Permission',
                    subtitle: 'Required for foreground service notification',
                    onTap: () async =>
                        await Permission.notification.request()),
                _permissionButton(
                    icon: Icons.do_not_disturb_alt_outlined,
                    title: 'DND Access',
                    subtitle: 'Required for notification policy access',
                    onTap: () async =>
                        await Permission.accessNotificationPolicy.request()),
                _permissionButton(
                    icon: Icons.settings_brightness_outlined,
                    title: 'Write Settings',
                    subtitle: 'Required for brightness control',
                    onTap: () async {
                      try {
                        await _channel.invokeMethod(
                            'requestWriteSettingsPermission');
                      } catch (_) {}
                    }),
                _permissionButton(
                    icon: Icons.battery_alert_outlined,
                    title: 'Battery Optimization Exemption',
                    subtitle: 'Prevents service from being killed',
                    onTap: () async {
                      try {
                        await _channel.invokeMethod(
                            'requestBatteryExemption');
                      } catch (_) {}
                    }),
                const SizedBox(height: 20),
              ]),
        );
      },
    );
  }
}