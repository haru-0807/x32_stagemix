import 'package:flutter_test/flutter_test.dart';
import 'package:x32_stagemix/main.dart';

void main() {
  testWidgets('App launches smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const X32StageMixApp());
    expect(find.text('OFFLINE'), findsOneWidget);
  });
}