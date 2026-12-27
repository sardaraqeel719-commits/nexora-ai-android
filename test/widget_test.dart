import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/screens/auth_screen.dart';
import 'package:nexora_ai/screens/chat_screen.dart';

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

  testWidgets('preview chat blocks live AI requests', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ChatScreen(previewOnly: true))),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.enterText(find.byType(TextField), 'Test preview message');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();

    expect(
      find.text('Live AI chat is not connected in preview mode. Sign in after the backend is configured.'),
      findsOneWidget,
    );
    expect(find.text('Start a conversation'), findsOneWidget);
  });
}
