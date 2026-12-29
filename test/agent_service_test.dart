import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:nexora_ai/services/agent_service.dart';

void main() {
  test('Agent task list sends the saved bearer token and parses availability', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/agent/tasks');
      expect(request.headers['Authorization'], 'Bearer test-token');
      return http.Response(jsonEncode({
        'tasks': [
          {
            'id': 'task-1',
            'goal': 'Research public sources',
            'status': 'queued',
            'steps_completed': 0,
            'steps_total': 0,
            'requires_approval': false,
          }
        ],
        'execution_available': false,
        'message': 'Execution is not configured.',
      }), 200);
    });
    final service = AgentService(
      client: client,
      baseUrl: 'https://api.example.test',
      tokenProvider: () async => 'test-token',
    );

    final result = await service.listTasks();

    expect(result.tasks, hasLength(1));
    expect(result.tasks.single.id, 'task-1');
    expect(result.executionAvailable, isFalse);
    expect(result.message, 'Execution is not configured.');
    service.close();
  });

  test('Agent task creation posts only the requested goal', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/agent/tasks');
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(jsonDecode(request.body), {
        'goal': 'Research public sources and summarize the findings.',
      });
      return http.Response(jsonEncode({
        'id': 'task-2',
        'goal': 'Research public sources and summarize the findings.',
        'status': 'queued',
      }), 202);
    });
    final service = AgentService(
      client: client,
      baseUrl: 'https://api.example.test/',
      tokenProvider: () async => 'test-token',
    );

    final task = await service.createTask('Research public sources and summarize the findings.');

    expect(task.id, 'task-2');
    expect(task.status, 'queued');
    service.close();
  });

  test('Agent service refuses requests without an access token', () async {
    final client = MockClient((request) async => http.Response('{}', 200));
    final service = AgentService(
      client: client,
      baseUrl: 'https://api.example.test',
      tokenProvider: () async => null,
    );

    await expectLater(service.listTasks(), throwsException);
    service.close();
  });

  test('Agent conversational research posts the message and parses source links', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/agent/chat');
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(jsonDecode(request.body), {'message': 'Research solar energy', 'context': []});
      return http.Response(jsonEncode({
        'reply': 'Solar energy summary.',
        'sources': [
          {'title': 'Solar source', 'url': 'https://example.com/solar', 'snippet': 'Solar facts.'}
        ],
        'research_mode': 'public_search_snippets',
        'message': 'Snippet-based research.',
      }), 200);
    });
    final service = AgentService(
      client: client,
      baseUrl: 'https://api.example.test',
      tokenProvider: () async => 'test-token',
    );
    final result = await service.researchMessage('Research solar energy');
    expect(result.reply, 'Solar energy summary.');
    expect(result.sources, hasLength(1));
    expect(result.sources.single.title, 'Solar source');
    expect(result.sources.single.url, 'https://example.com/solar');
    expect(result.message, 'Snippet-based research.');
    service.close();
  });
}
