import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ChatResult {
  const ChatResult({
    required this.reply,
    required this.usageRemaining,
    required this.dailyLimit,
  });

  final String reply;
  final int usageRemaining;
  final int dailyLimit;
}

/// Calls the authenticated NEXORA AI backend.
/// Provider API keys remain on the server, never in this app.
class ChatService {
  ChatService({
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? tokenProvider,
  })  : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _tokenProvider = tokenProvider ?? _readStoredToken;

  final http.Client _client;
  final String _baseUrl;
  final Future<String?> Function() _tokenProvider;
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<String?> _readStoredToken() =>
      _storage.read(key: 'nexora_access_token');

  Future<ChatResult> sendMessages(List<Map<String, String>> messages) async {
    if (_baseUrl.isEmpty) {
      throw Exception(
        'The secure AI server is not connected yet. Backend deployment is required.',
      );
    }
    if (messages.isEmpty || messages.length > 24) {
      throw Exception('A chat request must contain between 1 and 24 messages.');
    }
    for (final message in messages) {
      final role = message['role'];
      final content = message['content'];
      if ((role != 'user' && role != 'assistant') ||
          content == null ||
          content.trim().isEmpty ||
          content.length > 8000) {
        throw Exception('A chat message is invalid or exceeds 8,000 characters.');
      }
    }

    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in again to use NEXORA AI chat.');
    }

    final response = await _client
        .post(
          Uri.parse('${_baseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/chat'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'messages': messages}),
        )
        .timeout(const Duration(seconds: 45));

    final data = _decode(response);
    if (data['reply'] is! String ||
        (data['reply'] as String).trim().isEmpty) {
      throw Exception('The AI server response did not contain a valid reply.');
    }
    return ChatResult(
      reply: (data['reply'] as String).trim(),
      usageRemaining: data['usage_remaining'] as int? ?? 0,
      dailyLimit: data['daily_limit'] as int? ?? 0,
    );
  }

  Map<String, dynamic> _decode(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw Exception('The AI server returned an invalid response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map<String, dynamic> ? decoded['detail'] : null;
      if (response.statusCode == 429 &&
          detail is Map<String, dynamic> &&
          detail['message'] is String) {
        throw Exception(detail['message'] as String);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw Exception(
          'Your account session needs attention. Please sign in again.',
        );
      }
      if (response.statusCode == 503) {
        throw Exception(
          'The AI service is not configured yet. Please try again later.',
        );
      }
      throw Exception('The AI server returned an error. Please try again.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw Exception('The AI server response was not in the expected format.');
    }
    return decoded;
  }

  void close() => _client.close();
}
