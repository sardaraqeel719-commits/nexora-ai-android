import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/screens/text_to_voice_screen.dart';

void main() {
  const channel = MethodChannel('com.nexoraai.app/tts');

  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Text-to-Voice accepts arbitrary text and starts playback', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    await tester.pumpWidget(
      const MaterialApp(home: TextToVoiceScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Convert any written text into spoken audio'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'This is a text to voice test.');
    await tester.pump();
    await tester.tap(find.text('Listen'));
    await tester.pumpAndSettle();

    expect(calls.any((call) => call.method == 'initialize'), isTrue);
    expect(
      calls.any((call) =>
          call.method == 'speak' &&
          (call.arguments as Map)['text'] == 'This is a text to voice test.'),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
