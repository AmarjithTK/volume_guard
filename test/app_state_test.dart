import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:atherpulse_volume_guard/state/app_state.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('setMaster toggles value, persists, notifies', () async {
    final s = VolumeGuardState();
    await s.load();
    var notifyCount = 0;
    s.addListener(() => notifyCount++);

    s.setMaster(true);
    expect(s.isServiceEnabled, isTrue);
    expect(notifyCount, 1);

    final p = await SharedPreferences.getInstance();
    expect(p.getBool('master_service_enabled'), isTrue);

    // No-op: same value should not double-notify.
    s.setMaster(true);
    expect(notifyCount, 1);

    s.setMaster(false);
    expect(s.isServiceEnabled, isFalse);
    expect(notifyCount, 2);
    expect(p.getBool('master_service_enabled'), isFalse);
  });

  test('applyEvent flips master_enabled and persists', () async {
    final s = VolumeGuardState();
    await s.load();
    s.applyEvent(<String, dynamic>{
      'master_enabled': true,
      'music': 42.0, 'call': 0, 'ring': 0, 'alarm': 0, 'notification': 0,
      'brightness': 0, 'brightness_auto_mode': false,
      'media_enabled': false, 'call_enabled': false, 'ring_enabled': false,
      'alarm_enabled': false, 'notif_enabled': false,
      'brightness_enabled': false,
      'bt_startup_enabled': false, 'bt_continuous_enabled': false,
    });
    expect(s.isServiceEnabled, isTrue);
    expect(s.liveMedia, 42.0);

    final p = await SharedPreferences.getInstance();
    expect(p.getBool('master_service_enabled'), isTrue);
  });

  test('setMediaRange persists min/max as int', () async {
    final s = VolumeGuardState();
    await s.load();
    s.setMediaRange(12.7, 65.3);
    final p = await SharedPreferences.getInstance();
    expect(p.getInt('media_vol_min'), 13);
    expect(p.getInt('media_vol_max'), 65);
    expect(s.mediaMin, 12.7);
    expect(s.mediaMax, 65.3);
  });

  test('setBrightnessDragging no-ops on same value', () async {
    final s = VolumeGuardState();
    await s.load();
    var n = 0;
    s.addListener(() => n++);
    s.setBrightnessDragging(false);
    expect(n, 0);
    s.setBrightnessDragging(true);
    expect(n, 1);
  });
}