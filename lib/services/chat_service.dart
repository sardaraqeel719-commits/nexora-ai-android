import 'dart:convert';

import 'package:http/http.dart' as http;

/// Calls the NEXORA AI backend. Configure the base URL at build time with
/// --dart-define=API_BASE_URL=https://your-api.example.com
///
/// Provider API keys must remain on the backend and must never be shipped
/// inside this Android application.
class ChatService {
  ChatService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');

  Future<String> sendMessage(String message) async {
    if (_baseUrl.isEmpty) {
      throw Exception(
        'The secure AI server is not connected yet. Backend setup is the next step.',
      );
    }

    final uri = Uri.parse('$_baseUrl/v1/chat');
    final response = await _client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'message': message}),
        )
        .timeout(const Duration(seconds: 45));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('The AI server returned an error. Please try again.');
    }

    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic> || data['reply'] is! String) {
      throw Exception('The AI server response was not in the expected format.');
    }
    return data['reply'] as String;
  }
}
