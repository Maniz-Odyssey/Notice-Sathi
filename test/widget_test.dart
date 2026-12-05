import 'package:flutter_test/flutter_test.dart';

import 'package:notice_sathi/main.dart';

void main() {
  testWidgets('Launches in guest mode and reports missing Gemini key', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Notice Saathi'), findsOneWidget);
    expect(find.text('Mode: Guest mode (no account required)'), findsOneWidget);
    expect(find.text('Test Gemini'), findsOneWidget);

    await tester.tap(find.text('Test Gemini'));
    await tester.pumpAndSettle();

    expect(find.textContaining('GEMINI_API_KEY is not configured'), findsOneWidget);
  });
}
