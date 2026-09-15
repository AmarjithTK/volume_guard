import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:atherpulse_volume_guard/main.dart';
import 'package:atherpulse_volume_guard/state/app_state.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('App renders without crashing', (WidgetTester tester) async {
    final state = VolumeGuardState();
    await state.load();
    await tester.pumpWidget(VolumeApp(state: state));
    expect(find.byType(VolumeApp), findsOneWidget);
  });
}