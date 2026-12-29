import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nexora_ai/screens/agent_workspace_screen.dart';
import 'package:nexora_ai/services/agent_service.dart';

class _FakeAgentService extends AgentService {
  _FakeAgentService() : super(baseUrl: 'https://example.invalid', tokenProvider: _token);
  static Future<String?> _token() async => 'test-token';

  int researchCalls = 0;

  @override
  Future<AgentTaskList> listTasks() async => const AgentTaskList(
        tasks: [],
        executionAvailable: false,
        message: 'Execution is not configured.',
      );

  @override
  Future<AgentChatResponse> researchMessage(String message, {List<String> context = const []}) async {
    researchCalls++;
    return const AgentChatResponse(
      reply: '## تحقیق کا خلاصہ\nسولر توانائی سورج کی روشنی سے بجلی بناتی ہے۔',
      sources: [
        AgentChatSource(
          title: 'Solar source',
          url: 'https://example.com/solar',
          snippet: 'Solar energy facts.',
        ),
      ],
      message: 'یہ عوامی سرچ نتائج پر مبنی ہے۔',
    );
  }
}

class _FailingAgentService extends AgentService {
  _FailingAgentService() : super(baseUrl: 'https://example.invalid', tokenProvider: _token);
  static Future<String?> _token() async => 'test-token';

  @override
  Future<AgentTaskList> listTasks() async => const AgentTaskList(
        tasks: [],
        executionAvailable: false,
      );

  @override
  Future<AgentChatResponse> researchMessage(String message, {List<String> context = const []}) async {
    throw Exception('No safe public results were found.');
  }
}

void main() {
  testWidgets('Agent workspace provides a chat composer and sends a research question', (tester) async {
    final service = _FakeAgentService();
    await tester.pumpWidget(MaterialApp(home: AgentWorkspaceScreen(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('بات کریں، Agent تحقیق کرے گا'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'پاکستان میں سولر انرجی کے فوائد بتاؤ');
    await tester.tap(find.byTooltip('Send to Agent'));
    await tester.pumpAndSettle();

    expect(service.researchCalls, 1);
    expect(find.text('پاکستان میں سولر انرجی کے فوائد بتاؤ'), findsOneWidget);
    expect(find.textContaining('سولر توانائی سورج کی روشنی سے بجلی بناتی ہے۔'), findsOneWidget);
    expect(find.text('Solar source'), findsOneWidget);
  });

  testWidgets('Agent workspace shows a clear error without inventing an answer', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AgentWorkspaceScreen(service: _FailingAgentService())));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Find public information about a topic');
    await tester.tap(find.byTooltip('Send to Agent'));
    await tester.pumpAndSettle();

    expect(find.textContaining('No safe public results were found.'), findsOneWidget);
  });
}
