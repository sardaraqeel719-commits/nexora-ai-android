import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nexora_ai/screens/agent_workspace_screen.dart';
import 'package:nexora_ai/services/agent_service.dart';

class _FakeAgentService extends AgentService {
  _FakeAgentService() : super(baseUrl: 'https://example.invalid', tokenProvider: _token);

  static Future<String?> _token() async => 'test-token';

  final List<AgentTask> saved = [];

  @override
  Future<AgentTaskList> listTasks() async => AgentTaskList(
        tasks: List.unmodifiable(saved),
        executionAvailable: false,
        message: 'Execution is not configured.',
      );

  @override
  Future<Map<String, dynamic>> plan(String goal) async => {
        'goal': goal,
        'actions': [
          {'kind': 'read_page', 'description': 'Read a public page', 'requires_approval': false},
        ],
        'execution_available': false,
      };

  @override
  Future<AgentTask> createTask(String goal) async {
    final task = AgentTask(
      id: 'task-1',
      goal: goal,
      status: 'queued',
      createdAt: '2026-12-29T00:00:00Z',
    );
    saved.add(task);
    return task;
  }
}


class _PollingAgentService extends AgentService {
  _PollingAgentService() : super(baseUrl: 'https://example.invalid', tokenProvider: _token);

  static Future<String?> _token() async => 'test-token';

  int listCalls = 0;

  @override
  Future<AgentTaskList> listTasks() async {
    listCalls++;
    final task = AgentTask(
      id: 'task-poll',
      goal: 'Track a running research task',
      status: listCalls == 1 ? 'running' : 'completed',
      stepsCompleted: listCalls == 1 ? 1 : 2,
      stepsTotal: 2,
      createdAt: '2026-12-29T00:00:00Z',
    );
    return AgentTaskList(
      tasks: [task],
      executionAvailable: false,
      message: 'Execution is not configured.',
    );
  }
}

void main() {

  testWidgets('Agent workspace automatically refreshes active tasks', (tester) async {
    final service = _PollingAgentService();
    await tester.pumpWidget(MaterialApp(home: AgentWorkspaceScreen(service: service)));
    await tester.pumpAndSettle();

    expect(find.text('RUNNING'), findsOneWidget);
    expect(service.listCalls, 1);

    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();

    expect(service.listCalls, 2);
    expect(find.text('COMPLETED'), findsOneWidget);
  });

  testWidgets('Agent workspace previews a plan without executing it', (tester) async {
    final service = _FakeAgentService();
    await tester.pumpWidget(MaterialApp(home: AgentWorkspaceScreen(service: service)));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'Research public solar energy sources and summarize them.',
    );
    await tester.tap(find.text('Preview plan'));
    await tester.pumpAndSettle();

    expect(find.text('Proposed plan (not executed)'), findsOneWidget);
    expect(find.text('Read a public page'), findsOneWidget);
    expect(find.text('A plan is only a proposal. No website action has been performed.'), findsOneWidget);
  });

  testWidgets('Agent workspace saves a task and clearly shows execution is disabled', (tester) async {
    final service = _FakeAgentService();
    await tester.pumpWidget(MaterialApp(home: AgentWorkspaceScreen(service: service)));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'Research public solar energy sources and summarize them.',
    );
    await tester.tap(find.text('Save task'));
    await tester.pumpAndSettle();

    expect(service.saved, hasLength(1));
    expect(find.text('Execution not configured'), findsOneWidget);
    expect(find.text('Task saved. Execution will remain disabled until the free providers are configured.'), findsOneWidget);
    expect(find.text('QUEUED'), findsOneWidget);
    expect(find.text('Start'), findsNothing);
  });
}
