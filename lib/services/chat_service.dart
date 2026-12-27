import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ChatResult {
  const ChatResult({required this.reply, required this.usageRemaining, required this.dailyLimit});
  final String reply;
  final int usageRemaining;
  final int dailyLimit;
}

class ChatService {
  ChatService({http.Client? client, String? baseUrl, Future<String?> Function()? tokenProvider})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _tokenProvider = tokenProvider ?? _readStoredToken;

  final http.Client _client;
  final String _baseUrl;
  final Future<String?> Function() _tokenProvider;
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static Future<String?> _readStoredToken() => _storage.read(key: 'nexora_access_token');

  // Backward-compatible non-streaming endpoint used by existing clients/tests.
  Future<ChatResult> sendMessages(List<Map<String, String>> messages) async {
    if (_baseUrl.isEmpty) {
      throw Exception('The secure AI server is not connected yet. Backend deployment is required.');
    }
    if (messages.isEmpty || messages.length > 24) {
      throw Exception('A chat request must contain between 1 and 24 messages.');
    }
    for (final message in messages) {
      final role = message['role'];
      final body = message['content'];
      if ((role != 'user' && role != 'assistant') ||
          body == null || body.trim().isEmpty || body.length > 8000) {
        throw Exception('A chat message is invalid or exceeds 8,000 characters.');
      }
    }
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in again to use NEXORA AI chat.');
    }
    final response = await _client.post(
      Uri.parse(_baseUrl.replaceFirst(RegExp(r'/+
    List<Map<String, String>> messages,
    void Function(String fullText) onText,
  ) async {
    if (_baseUrl.isEmpty) throw Exception('The secure AI server is not connected yet. Backend deployment is required.');
    if (messages.isEmpty || messages.length > 24) throw Exception('A chat request must contain between 1 and 24 messages.');
    for (final message in messages) {
      final role = message['role'];
      final body = message['content'];
      if ((role != 'user' && role != 'assistant') || body == null || body.trim().isEmpty || body.length > 8000) {
        throw Exception('A chat message is invalid or exceeds 8,000 characters.');
      }
    }
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) throw Exception('Please sign in again to use NEXORA AI chat.');
    final request = http.Request(
      'POST',
      Uri.parse('${_baseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/chat/stream'),
    )
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'Authorization': 'Bearer $token',
      })
      ..body = jsonEncode({'messages': messages});
    final response = await _client.send(request).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      final decoded = _decode(http.Response(body, response.statusCode));
      throw Exception(decoded['detail']?.toString() ?? 'The AI server returned an error.');
    }
    var fullText = '';
    var remaining = 0;
    var limit = 0;
    await for (final line in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final raw = line.substring(5).trim();
      if (raw.isEmpty) continue;
      final event = jsonDecode(raw) as Map<String, dynamic>;
      if (event['type'] == 'delta' && event['text'] is String) {
        fullText += event['text'] as String;
        onText(fullText);
      } else if (event['type'] == 'done') {
        remaining = event['usage_remaining'] as int? ?? 0;
        limit = event['daily_limit'] as int? ?? 0;
      } else if (event['type'] == 'error') {
        throw Exception(event['message']?.toString() ?? 'The AI stream failed.');
      }
    }
    if (fullText.trim().isEmpty) throw Exception('The AI server returned an empty reply.');
    return ChatResult(reply: fullText.trim(), usageRemaining: remaining, dailyLimit: limit);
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
      if (response.statusCode == 429 && detail is Map<String, dynamic> && detail['message'] is String) {
        throw Exception(detail['message'] as String);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw Exception('Your account session needs attention. Please sign in again.');
      }
      if (response.statusCode == 503) throw Exception('The AI service is not configured yet. Please try again later.');
      throw Exception('The AI server returned an error. Please try again.');
    }
    if (decoded is! Map<String, dynamic>) throw Exception('The AI server response was not in the expected format.');
    return decoded;
  }

  void close() => _client.close();
}
), '') + '/v1/chat'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ' + token,
      },
      body: jsonEncode({'messages': messages}),
    ).timeout(const Duration(seconds: 90));
    final data = _decode(response);
    final reply = data['reply'];
    if (reply is! String || reply.trim().isEmpty) {
      throw Exception('The AI server returned an empty reply.');
    }
    return ChatResult(
      reply: reply.trim(),
      usageRemaining: data['usage_remaining'] as int? ?? 0,
      dailyLimit: data['daily_limit'] as int? ?? 0,
    );
  }

  Future<ChatResult> sendMessagesStreaming(
    List<Map<String, String>> messages,
    void Function(String fullText) onText,
  ) async {
    if (_baseUrl.isEmpty) throw Exception('The secure AI server is not connected yet. Backend deployment is required.');
    if (messages.isEmpty || messages.length > 24) throw Exception('A chat request must contain between 1 and 24 messages.');
    for (final message in messages) {
      final role = message['role'];
      final body = message['content'];
      if ((role != 'user' && role != 'assistant') || body == null || body.trim().isEmpty || body.length > 8000) {
        throw Exception('A chat message is invalid or exceeds 8,000 characters.');
      }
    }
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) throw Exception('Please sign in again to use NEXORA AI chat.');
    final request = http.Request(
      'POST',
      Uri.parse('${_baseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/chat/stream'),
    )
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'Authorization': 'Bearer $token',
      })
      ..body = jsonEncode({'messages': messages});
    final response = await _client.send(request).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      final decoded = _decode(http.Response(body, response.statusCode));
      throw Exception(decoded['detail']?.toString() ?? 'The AI server returned an error.');
    }
    var fullText = '';
    var remaining = 0;
    var limit = 0;
    await for (final line in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final raw = line.substring(5).trim();
      if (raw.isEmpty) continue;
      final event = jsonDecode(raw) as Map<String, dynamic>;
      if (event['type'] == 'delta' && event['text'] is String) {
        fullText += event['text'] as String;
        onText(fullText);
      } else if (event['type'] == 'done') {
        remaining = event['usage_remaining'] as int? ?? 0;
        limit = event['daily_limit'] as int? ?? 0;
      } else if (event['type'] == 'error') {
        throw Exception(event['message']?.toString() ?? 'The AI stream failed.');
      }
    }
    if (fullText.trim().isEmpty) throw Exception('The AI server returned an empty reply.');
    return ChatResult(reply: fullText.trim(), usageRemaining: remaining, dailyLimit: limit);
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
      if (response.statusCode == 429 && detail is Map<String, dynamic> && detail['message'] is String) {
        throw Exception(detail['message'] as String);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw Exception('Your account session needs attention. Please sign in again.');
      }
      if (response.statusCode == 503) throw Exception('The AI service is not configured yet. Please try again later.');
      throw Exception('The AI server returned an error. Please try again.');
    }
    if (decoded is! Map<String, dynamic>) throw Exception('The AI server response was not in the expected format.');
    return decoded;
  }

  void close() => _client.close();
}
