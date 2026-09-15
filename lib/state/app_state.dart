// Volume Guard — central state. Single source of truth.
//
// Replaces per-field mutation inside _VolumeHomePageState. Anything that
// wants to read live volume / brightness / enabled flags subscribes via
// [ListenableBuilder] or `addListener`. Mutations are funnelled through
// setter methods (never set fields directly from outside) so the
// notifier-class can be reasoned about, and the [applyEvent] payload
// from the native AccessibilityService becomes the one place live
// state is updated.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VolumeGuardState extends ChangeNotifier {
  // Backing fields. Mutations always go through the matching setter so
  // [notifyListeners] is the single source of UI rebuilds.
  bool _isServiceEnabled = false;
  bool _mediaEnabled = false;
  double _mediaMin = 0, _mediaMax = 100;
  bool _callEnabled = false;
  double _callMin = 0, _callMax = 100;
  bool _ringEnabled = false;
  double _ringMin = 0, _ringMax = 100;
  bool _notifEnabled = false;
  double _notifMin = 0, _notifMax = 100;
  bool _alarmEnabled = false;
  double _alarmMin = 0, _alarmMax = 100;
  bool _btStartupEnabled = false;
  double _btStartupVolume = 30, _btStartupDuration = 5;
  bool _btContinuousEnabled = false;
  double _btContinuousMaxVol = 60;
  bool _brightnessEnabled = false;
  double _brightnessMax = 100;
  double _brightnessControl = 50;

  // Live values (driven by AccessibilityService broadcast).
  double liveMedia = 0, liveCall = 0, liveRing = 0, liveAlarm = 0,
      liveNotif = 0, liveBrightness = 0;
  bool brightnessAutoMode = false;
  bool _brightnessDragging = false;

  // Permission state.
  bool batteryOptimized = true;
  bool accessibilityEnabled = false;

  // Public read-only views.
  bool get isServiceEnabled => _isServiceEnabled;
  bool get mediaEnabled => _mediaEnabled;
  double get mediaMin => _mediaMin;
  double get mediaMax => _mediaMax;
  bool get callEnabled => _callEnabled;
  double get callMin => _callMin;
  double get callMax => _callMax;
  bool get ringEnabled => _ringEnabled;
  double get ringMin => _ringMin;
  double get ringMax => _ringMax;
  bool get notifEnabled => _notifEnabled;
  double get notifMin => _notifMin;
  double get notifMax => _notifMax;
  bool get alarmEnabled => _alarmEnabled;
  double get alarmMin => _alarmMin;
  double get alarmMax => _alarmMax;
  bool get btStartupEnabled => _btStartupEnabled;
  double get btStartupVolume => _btStartupVolume;
  double get btStartupDuration => _btStartupDuration;
  bool get btContinuousEnabled => _btContinuousEnabled;
  double get btContinuousMaxVol => _btContinuousMaxVol;
  bool get brightnessEnabled => _brightnessEnabled;
  double get brightnessMax => _brightnessMax;
  double get brightnessControl => _brightnessControl;

  SharedPreferences? _prefs;

  /// Load persisted values from [SharedPreferences]. Called once at startup.
  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    final p = _prefs!;
    _mediaEnabled = p.getBool('media_vol_enabled') ?? false;
    _mediaMin = (p.getInt('media_vol_min') ?? 0).toDouble();
    _mediaMax = (p.getInt('media_vol_max') ?? 100).toDouble();
    _callEnabled = p.getBool('call_vol_enabled') ?? false;
    _callMin = (p.getInt('call_vol_min') ?? 0).toDouble();
    _callMax = (p.getInt('call_vol_max') ?? 100).toDouble();
    _ringEnabled = p.getBool('ring_vol_enabled') ?? false;
    _ringMin = (p.getInt('ring_vol_min') ?? 0).toDouble();
    _ringMax = (p.getInt('ring_vol_max') ?? 100).toDouble();
    _notifEnabled = p.getBool('notif_vol_enabled') ?? false;
    _notifMin = (p.getInt('notif_vol_min') ?? 0).toDouble();
    _notifMax = (p.getInt('notif_vol_max') ?? 100).toDouble();
    _alarmEnabled = p.getBool('alarm_vol_enabled') ?? false;
    _alarmMin = (p.getInt('alarm_vol_min') ?? 0).toDouble();
    _alarmMax = (p.getInt('alarm_vol_max') ?? 100).toDouble();
    _btStartupEnabled = p.getBool('bt_startup_enabled') ?? false;
    _btStartupVolume = (p.getInt('bt_startup_volume') ?? 30).toDouble();
    _btStartupDuration = (p.getInt('bt_startup_duration') ?? 5).toDouble();
    _btContinuousEnabled = p.getBool('bt_continuous_enabled') ?? false;
    _btContinuousMaxVol = (p.getInt('bt_continuous_max_vol') ?? 60).toDouble();
    _brightnessEnabled = p.getBool('brightness_enabled') ?? false;
    _brightnessMax = (p.getInt('brightness_max') ?? 100).toDouble();
    _isServiceEnabled = p.getBool('master_service_enabled') ?? false;
    notifyListeners();
  }

  // -- Setters ------------------------------------------------------------

  void setMaster(bool v) {
    if (_isServiceEnabled == v) return;
    _isServiceEnabled = v;
    _prefs?.setBool('master_service_enabled', v);
    notifyListeners();
  }

  void setMediaEnabled(bool v) {
    _mediaEnabled = v;
    _prefs?.setBool('media_vol_enabled', v);
    notifyListeners();
  }

  void setMediaRange(double min, double max) {
    _mediaMin = min;
    _mediaMax = max;
    _prefs?.setInt('media_vol_min', min.round());
    _prefs?.setInt('media_vol_max', max.round());
    notifyListeners();
  }

  void setCallEnabled(bool v) {
    _callEnabled = v;
    _prefs?.setBool('call_vol_enabled', v);
    notifyListeners();
  }

  void setCallRange(double min, double max) {
    _callMin = min;
    _callMax = max;
    _prefs?.setInt('call_vol_min', min.round());
    _prefs?.setInt('call_vol_max', max.round());
    notifyListeners();
  }

  void setRingEnabled(bool v) {
    _ringEnabled = v;
    _prefs?.setBool('ring_vol_enabled', v);
    notifyListeners();
  }

  void setRingRange(double min, double max) {
    _ringMin = min;
    _ringMax = max;
    _prefs?.setInt('ring_vol_min', min.round());
    _prefs?.setInt('ring_vol_max', max.round());
    notifyListeners();
  }

  void setNotifEnabled(bool v) {
    _notifEnabled = v;
    _prefs?.setBool('notif_vol_enabled', v);
    notifyListeners();
  }

  void setNotifRange(double min, double max) {
    _notifMin = min;
    _notifMax = max;
    _prefs?.setInt('notif_vol_min', min.round());
    _prefs?.setInt('notif_vol_max', max.round());
    notifyListeners();
  }

  void setAlarmEnabled(bool v) {
    _alarmEnabled = v;
    _prefs?.setBool('alarm_vol_enabled', v);
    notifyListeners();
  }

  void setAlarmRange(double min, double max) {
    _alarmMin = min;
    _alarmMax = max;
    _prefs?.setInt('alarm_vol_min', min.round());
    _prefs?.setInt('alarm_vol_max', max.round());
    notifyListeners();
  }

  void setBtStartupEnabled(bool v) {
    _btStartupEnabled = v;
    _prefs?.setBool('bt_startup_enabled', v);
    notifyListeners();
  }

  void setBtStartupVolume(double v) {
    _btStartupVolume = v;
    _prefs?.setInt('bt_startup_volume', v.round());
    notifyListeners();
  }

  void setBtStartupDuration(double v) {
    _btStartupDuration = v;
    _prefs?.setInt('bt_startup_duration', v.round());
    notifyListeners();
  }

  void setBtContinuousEnabled(bool v) {
    _btContinuousEnabled = v;
    _prefs?.setBool('bt_continuous_enabled', v);
    notifyListeners();
  }

  void setBtContinuousMaxVol(double v) {
    _btContinuousMaxVol = v;
    _prefs?.setInt('bt_continuous_max_vol', v.round());
    notifyListeners();
  }

  void setBrightnessEnabled(bool v) {
    _brightnessEnabled = v;
    _prefs?.setBool('brightness_enabled', v);
    notifyListeners();
  }

  void setBrightnessMax(double v) {
    _brightnessMax = v;
    _prefs?.setInt('brightness_max', v.round());
    notifyListeners();
  }

  void setBrightnessControl(double v) {
    _brightnessControl = v;
    notifyListeners();
  }

  void setBrightnessDragging(bool v) {
    if (_brightnessDragging == v) return;
    _brightnessDragging = v;
    notifyListeners();
  }

  // -- Permission / system state ----------------------------------------

  void setBatteryOptimized(bool v) {
    batteryOptimized = v;
    notifyListeners();
  }

  void setAccessibilityEnabled(bool v) {
    accessibilityEnabled = v;
    notifyListeners();
  }

  // -- Apply native event payload ----------------------------------------

  /// Updates live values + enabled flags from the AccessibilityService
  /// broadcast. Mutates only the keys present in [event].
  void applyEvent(Map event) {
    bool changed = false;
    double read(String k, double cur) {
      final v = event[k];
      if (v is num) {
        final d = v.toDouble();
        if (d != cur) changed = true;
        return d;
      }
      return cur;
    }

    bool readB(String k, bool cur) {
      if (event.containsKey(k) && event[k] is bool) {
        final v = event[k] as bool;
        if (v != cur) changed = true;
        return v;
      }
      return cur;
    }

    liveMedia = read('music', liveMedia);
    liveCall = read('call', liveCall);
    liveRing = read('ring', liveRing);
    liveAlarm = read('alarm', liveAlarm);
    liveNotif = read('notification', liveNotif);
    liveBrightness = read('brightness', liveBrightness);

    if (event.containsKey('brightness_auto_mode') &&
        event['brightness_auto_mode'] is bool) {
      final v = event['brightness_auto_mode'] as bool;
      if (brightnessAutoMode != v) {
        brightnessAutoMode = v;
        changed = true;
      }
    }
    if (!_brightnessDragging) {
      if (_brightnessControl != liveBrightness) {
        _brightnessControl = liveBrightness;
        changed = true;
      }
    }

    if (event.containsKey('media_enabled')) {
      _mediaEnabled = readB('media_enabled', _mediaEnabled);
    }
    if (event.containsKey('call_enabled')) {
      _callEnabled = readB('call_enabled', _callEnabled);
    }
    if (event.containsKey('ring_enabled')) {
      _ringEnabled = readB('ring_enabled', _ringEnabled);
    }
    if (event.containsKey('alarm_enabled')) {
      _alarmEnabled = readB('alarm_enabled', _alarmEnabled);
    }
    if (event.containsKey('notif_enabled')) {
      _notifEnabled = readB('notif_enabled', _notifEnabled);
    }
    if (event.containsKey('brightness_enabled')) {
      _brightnessEnabled = readB('brightness_enabled', _brightnessEnabled);
    }
    if (event.containsKey('bt_startup_enabled')) {
      _btStartupEnabled = readB('bt_startup_enabled', _btStartupEnabled);
    }
    if (event.containsKey('bt_continuous_enabled')) {
      _btContinuousEnabled =
          readB('bt_continuous_enabled', _btContinuousEnabled);
    }
    if (event.containsKey('master_enabled')) {
      final m = readB('master_enabled', _isServiceEnabled);
      if (m != _isServiceEnabled) {
        _isServiceEnabled = m;
        _prefs?.setBool('master_service_enabled', m);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }
}
