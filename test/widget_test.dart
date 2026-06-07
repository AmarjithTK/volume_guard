import 'package:flutter_test/flutter_test.dart';
import 'package:volume_guard/main.dart';

void main() {
  testWidgets('App renders without crashing', (WidgetTester tester) async {
    await tester.pumpWidget(const VolumeApp());
    expect(find.byType(VolumeApp), findsOneWidget);
  });
}
