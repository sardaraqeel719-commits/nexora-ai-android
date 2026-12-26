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
  ChatService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  Future<ChatResult> sendMessages(List<Map<String, String>> messages) async {
    if (_baseUrl.isEmpty) {
      throw Exception(
        'The secure AI server is not connected yet. Backend deployment is required.',
      );
    }
    final token = await _storage.read(key: 'nexora_access_token');
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in again to use NEXORA AI chat.');
    }

    final response = await _client
        .post(
          Uri.parse('$_baseUrl/v1/chat'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'messages': messages}),
        )
        .timeout(const Duration(seconds: 45));

    final data = _decode(response);
    if (data['reply'] is! String) {
      throw Exception('The AI server response was not in the expected format.');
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
        throw Exception('Your account session needs attention. Please sign in again.');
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
