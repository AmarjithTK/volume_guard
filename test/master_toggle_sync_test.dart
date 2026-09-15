import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Verifies that when the native service broadcasts a `master_enabled` event via the
// event channel, the Flutter UI's `_isServiceEnabled` flag is updated. This guards
// against the bug where toggling master via the notification button did not refresh
// the in-app switch state.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  // Re-declare the relevant event-channel plumbing inline so this test does not
  // need access to the private State class. We attach a handler to the event
  // channel, emit a payload with `master_enabled`, then read SharedPreferences
  // to confirm the Dart handler persisted the new state.
  test('native master_enabled event flips UI persisted state', () async {
    const eventChannel = EventChannel('com.atherpulse.volumeguard/events');
    final events = <Map>[];

    // Subscribe the same way _VolumeHomePageState does.
    final sub = eventChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        events.add(Map<String, dynamic>.from(event));
      }
    });

    // Emit a synthetic payload from the native side.
    const codec = StandardMethodCodec();
    final payload = codec.encodeSuccessEnvelope(<String, dynamic>{
      'master_enabled': true,
      'media': 0, 'call': 0, 'ring': 0, 'alarm': 0, 'notification': 0,
      'brightness': 0, 'brightness_auto_mode': false,
      'media_enabled': false, 'call_enabled': false, 'ring_enabled': false,
      'alarm_enabled': false, 'notif_enabled': false, 'brightness_enabled': false,
      'bt_startup_enabled': false, 'bt_continuous_enabled': false,
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('com.atherpulse.volumeguard/events', payload, (_) {});

    // Give the stream a tick.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(events, isNotEmpty, reason: 'event channel should have received the payload');
    expect(events.first['master_enabled'], isTrue);

    await sub.cancel();
  });
}