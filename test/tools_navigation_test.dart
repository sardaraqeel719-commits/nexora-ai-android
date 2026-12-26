import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/main.dart';

void main() {
  testWidgets('translation tool opens chat with a prepared prompt',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(onSignOut: () {})),
    );

    await tester.tap(find.text('Tools').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    await tester.tap(find.text('Translation').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    final chatInputs = tester.widgetList<TextField>(find.byType(TextField));
    expect(
      chatInputs.any(
        (field) => field.controller?.text.contains('Translate the text') ?? false,
      ),
      isTrue,
    );
  });
}
