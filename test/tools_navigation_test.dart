import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/main.dart';

void main() {
  testWidgets('translation tool opens its dedicated screen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(onSignOut: () {})),
    );

    await tester.tap(find.text('Tools').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    await tester.tap(find.text('Translation').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.text('AI Translation'), findsOneWidget);
    expect(find.text('Translate from'), findsOneWidget);
    expect(find.text('Translate to'), findsOneWidget);
    expect(find.text('Translate'), findsOneWidget);
  });
}
