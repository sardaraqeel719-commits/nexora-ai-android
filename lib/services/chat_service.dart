import 'dart:convert';

import 'package:http/http.dart' as http;

/// Calls the NEXORA AI backend. Configure the URL with:
/// --dart-define=API_BASE_URL=https://your-api.example.com
///
/// Provider API keys must remain on the backend, never in this app.
class ChatService {
  ChatService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');

  Future<String> sendMessages(List<Map<String, String>> messages) async {
    if (_baseUrl.isEmpty) {
      throw Exception(
        'The secure AI server is not connected yet. Backend deployment is required.',
      );
    }

    final response = await _client
        .post(
          Uri.parse('$_baseUrl/v1/chat'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'messages': messages}),
        )
        .timeout(const Duration(seconds: 45));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('The AI server returned an error. Please try again.');
    }

    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic> || data['reply'] is! String) {
      throw Exception('The AI server response was not in the expected format.');
    }
    return (data['reply'] as String).trim();
  }

  void close() => _client.close();
}
