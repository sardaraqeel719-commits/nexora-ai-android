import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexora_ai/services/chat_service.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.statusCode, this.body);

  final int statusCode;
  final String body;
  http.BaseRequest? lastRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastRequest = request;
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      statusCode,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  group('ChatService', () {
    test('sends Study Assist mode with streaming requests', () async {
      final client = _FakeClient(
        200,
        'data: ${jsonEncode({'type': 'delta', 'text': 'Detailed'})}\n\n'
        'data: ${jsonEncode({'type': 'done', 'usage_remaining': 1, 'daily_limit': 50, 'plan': 'free'})}\n\n',
      );
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'study-session-token',
      );
      final result = await service.sendMessagesStreaming(
        [{'role': 'user', 'content': 'Explain gravity'}],
        (_) {},
        mode: 'study',
      );
      expect(result.reply, 'Detailed');
      expect(
        jsonDecode((client.lastRequest as http.Request).body)['mode'],
        'study',
      );
      service.close();
    });


    test('generates an image through the authenticated chat image endpoint', () async {
      final image = base64Encode([1, 2, 3, 4]);
      final client = _FakeClient(
        200,
        jsonEncode({'image_base64': image, 'model': 'FLUX.2 Klein 9B'}),
      );
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test/',
        tokenProvider: () async => 'image-session-token',
      );

      final bytes = await service.generateImage(
        prompt: 'Create a cinematic picture of a mountain lake',
      );

      expect(bytes, [1, 2, 3, 4]);
      expect(client.lastRequest?.url.toString(),
          'https://api.example.test/v1/images/generate');
      expect(client.lastRequest?.headers['Authorization'],
          'Bearer image-session-token');
      expect(
        jsonDecode((client.lastRequest as http.Request).body),
        {'prompt': 'Create a cinematic picture of a mountain lake'},
      );
      service.close();
    });

    test('submits authenticated like and dislike feedback', () async {
      for (final rating in ['like', 'dislike']) {
        final client = _FakeClient(200, jsonEncode({'status': 'recorded'}));
        final service = ChatService(
          client: client,
          baseUrl: 'https://api.example.test',
          tokenProvider: () async => 'feedback-session-token',
        );

        await service.submitFeedback(rating: rating);

        expect(client.lastRequest?.url.toString(),
            'https://api.example.test/v1/feedback');
        expect(client.lastRequest?.headers['Authorization'],
            'Bearer feedback-session-token');
        expect(
          jsonDecode((client.lastRequest as http.Request).body),
          {'rating': rating},
        );
        service.close();
      }
    });

    test('rejects unsupported feedback without making a request', () async {
      final client = _FakeClient(200, jsonEncode({'status': 'recorded'}));
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'feedback-session-token',
      );

      await expectLater(
        service.submitFeedback(rating: 'neutral'),
        throwsException,
      );
      expect(client.lastRequest, isNull);
      service.close();
    });

    test('sends authenticated conversation and parses usage', () async {
      final client = _FakeClient(
        200,
        jsonEncode({
          'reply': '  Hello from NEXORA  ',
          'usage_remaining': 49,
          'daily_limit': 50,
          'plan': 'free',
        }),
      );
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test/',
        tokenProvider: () async => 'test-session-token',
      );

      final result = await service.sendMessages([
        {'role': 'user', 'content': 'Hello'},
      ]);

      expect(result.reply, 'Hello from NEXORA');
      expect(result.usageRemaining, 49);
      expect(result.dailyLimit, 50);
      expect(client.lastRequest?.url.toString(),
          'https://api.example.test/v1/chat');
      expect(client.lastRequest?.headers['Authorization'],
          'Bearer test-session-token');
      expect(
        jsonDecode((client.lastRequest as http.Request).body)['messages'],
        [
          {'role': 'user', 'content': 'Hello'}
        ],
      );
      service.close();
    });

    test('searches public web with the signed-in session', () async {
      final client = _FakeClient(
        200,
        jsonEncode({
          'query': 'latest science news',
          'result_count': 1,
          'results': [
            {
              'title': 'Example science source',
              'url': 'https://example.com/science',
              'snippet': 'A short source excerpt.',
            }
          ],
        }),
      );
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'search-session-token',
      );

      final results = await service.searchWeb('latest science news');

      expect(results, hasLength(1));
      expect(results.single['title'], 'Example science source');
      expect(client.lastRequest?.url.toString(),
          'https://api.example.test/v1/search');
      expect(client.lastRequest?.headers['Authorization'],
          'Bearer search-session-token');
      expect(
        jsonDecode((client.lastRequest as http.Request).body),
        {'query': 'latest science news', 'max_results': 5},
      );
      service.close();
    });

    test('explains when backend URL is not configured', () async {
      final service = ChatService(
        client: _FakeClient(200, '{}'),
        baseUrl: '',
        tokenProvider: () async => 'token',
      );

      await expectLater(
        service.sendMessages([
          {'role': 'user', 'content': 'Hello'}
        ]),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('Backend deployment is required'),
        )),
      );
      service.close();
    });

    test('requires a signed-in session', () async {
      final service = ChatService(
        client: _FakeClient(200, '{}'),
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => null,
      );

      await expectLater(
        service.sendMessages([
          {'role': 'user', 'content': 'Hello'}
        ]),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('Please sign in again'),
        )),
      );
      service.close();
    });

    test('shows the backend daily limit message', () async {
      final service = ChatService(
        client: _FakeClient(
          429,
          jsonEncode({
            'detail': {'message': 'Daily limit reached'}
          }),
        ),
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'token',
      );

      await expectLater(
        service.sendMessages([
          {'role': 'user', 'content': 'Hello'}
        ]),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('Daily limit reached'),
        )),
      );
      service.close();
    });

    test('shows safe server error detail instead of a generic error', () async {
      final service = ChatService(
        client: _FakeClient(
          502,
          jsonEncode({'detail': 'The AI service could not complete this request.'}),
        ),
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'token',
      );

      await expectLater(
        service.sendMessages([
          {'role': 'user', 'content': 'Hello'}
        ]),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('The AI service could not complete this request.'),
        )),
      );
      service.close();
    });

    test('rejects messages beyond the API size limit before sending',
        () async {
      final client = _FakeClient(200, '{}');
      final service = ChatService(
        client: client,
        baseUrl: 'https://api.example.test',
        tokenProvider: () async => 'token',
      );

      await expectLater(
        service.sendMessages([
          {'role': 'user', 'content': List.filled(8001, 'x').join()}
        ]),
        throwsA(isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('8,000 characters'),
        )),
      );
      expect(client.lastRequest, isNull);
      service.close();
    });
  });
}
