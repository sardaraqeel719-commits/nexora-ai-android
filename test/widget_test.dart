import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/screens/auth_screen.dart';

void _noop() {}

void main() {
  testWidgets('NEXORA AI sign-in screen renders', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AuthScreen(onAuthenticated: _noop, onPreview: _noop),
      ),
    );

    expect(find.text('NEXORA AI'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Explore app preview'), findsOneWidget);
  });
}
