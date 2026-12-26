import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/main.dart';

void main() {
  testWidgets('NEXORA AI home screen renders', (WidgetTester tester) async {
    await tester.pumpWidget(const NexoraApp());

    expect(find.text('NEXORA AI'), findsOneWidget);
    expect(find.text('Your AI, All in One Place'), findsOneWidget);
    expect(find.text('Explore Features'), findsOneWidget);
  });
}
