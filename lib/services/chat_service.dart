import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ChatResult {
  const ChatResult({
    required this.reply,
    required this.usageRemaining,
    required this.dailyLimit,
    this.wasStopped = false,
  });

  final String reply;
  final int usageRemaining;
  final int dailyLimit;
  final bool wasStopped;
}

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

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(migrateWithBackup: true),
  );

  static Future<String?> _readStoredToken() =>
      _storage.read(key: 'nexora_access_token');

  Uri _endpoint(String path) {
    final base = _baseUrl.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  void _validateMessages(List<Map<String, String>> messages) {
    if (messages.isEmpty || messages.length > 24) {
      throw Exception('A chat request must contain between 1 and 24 messages.');
    }
    for (final message in messages) {
      final role = message['role'];
      final body = message['content'];
      if ((role != 'user' && role != 'assistant') ||
          body == null ||
          body.trim().isEmpty ||
          body.length > 8000) {
        throw Exception('A chat message is invalid or exceeds 8,000 characters.');
      }
    }
  }

  Future<String> _requireToken() async {
    if (_baseUrl.isEmpty) {
      throw Exception(
        'The secure AI server is not connected yet. Backend deployment is required.',
      );
    }
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in again to use NEXZIN AI chat.');
    }
    return token;
  }

  // Backward-compatible non-streaming endpoint used by existing clients.
  Future<ChatResult> sendMessages(
    List<Map<String, String>> messages,
  ) async {
    _validateMessages(messages);
    final token = await _requireToken();
    final response = await _client
        .post(
          _endpoint('/v1/chat'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'messages': messages}),
        )
        .timeout(const Duration(seconds: 90));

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

  Future<Map<String, dynamic>> extractDocument(String filename, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      throw Exception('Document size must be between 1 byte and 10 MB.');
    }
    final isWord = filename.toLowerCase().endsWith('.docx');
    if (!isWord && !filename.toLowerCase().endsWith('.pdf')) {
      throw Exception('Only PDF and DOCX documents are supported.');
    }
    final token = await _requireToken();
    final endpoint = isWord ? '/v1/documents/extract-word' : '/v1/documents/extract';
    final request = http.MultipartRequest('POST', _endpoint(endpoint))
      ..headers['Authorization'] = 'Bearer $token'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await _client.send(request).timeout(const Duration(seconds: 90));
    final response = await http.Response.fromStream(streamed);
    return _decode(response);
  }

  Future<Map<String, dynamic>> extractPdf(String filename, Uint8List bytes) =>
      extractDocument(filename, bytes);

  Future<Uint8List> generateImage({required String prompt}) async {
    final normalized = prompt.trim();
    if (normalized.length < 3 || normalized.length > 1000) {
      throw Exception('Image prompts must be between 3 and 1,000 characters.');
    }
    final token = await _requireToken();
    final response = await _client
        .post(
          _endpoint('/v1/images/generate'),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'prompt': normalized}),
        )
        .timeout(const Duration(seconds: 110));
    final data = _decode(response);
    final encodedImage = data['image_base64'];
    if (encodedImage is! String || encodedImage.isEmpty) {
      throw Exception('The image service returned an invalid image.');
    }
    try {
      final bytes = base64Decode(encodedImage);
      if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) {
        throw Exception('The generated image is empty or too large.');
      }
      return bytes;
    } on FormatException {
      throw Exception('The image service returned invalid image data.');
    }
  }

  Future<String> understandImage({
    required Uint8List bytes,
    required String mimeType,
    required String prompt,
  }) async {
    if (bytes.isEmpty || bytes.length > 4 * 1024 * 1024) {
      throw Exception('Images must be between 1 byte and 4 MB.');
    }
    if (!const ['image/jpeg', 'image/png', 'image/webp'].contains(mimeType)) {
      throw Exception('Please choose a JPG, PNG, or WEBP image.');
    }
    final token = await _requireToken();
    final response = await _client
        .post(
          _endpoint('/v1/images/understand'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'prompt': prompt.trim().isEmpty
                ? 'Describe this image and identify its important details.'
                : prompt.trim(),
            'image_base64': base64Encode(bytes),
            'mime_type': mimeType,
          }),
        )
        .timeout(const Duration(seconds: 100));
    final data = _decode(response);
    final reply = data['reply'];
    if (reply is! String || reply.trim().isEmpty) {
      throw Exception('The image-understanding service returned an empty reply.');
    }
    return reply.trim();
  }

  Future<List<Map<String, String>>> searchWeb(
    String query, {
    int maxResults = 5,
  }) async {
    final normalized = query.trim();
    if (normalized.length < 2 || normalized.length > 500) {
      throw Exception('Search query must be between 2 and 500 characters.');
    }
    if (maxResults < 1 || maxResults > 8) {
      throw Exception('Search result count must be between 1 and 8.');
    }
    final token = await _requireToken();
    final response = await _client
        .post(
          _endpoint('/v1/search'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'query': normalized,
            'max_results': maxResults,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(response);
    final rawResults = data['results'];
    if (rawResults is! List) {
      throw Exception('The search service returned an invalid response.');
    }
    return rawResults
        .whereType<Map>()
        .map((item) => <String, String>{
              'title': item['title']?.toString() ?? '',
              'url': item['url']?.toString() ?? '',
              'snippet': item['snippet']?.toString() ?? '',
            })
        .where((item) =>
            item['title']!.isNotEmpty &&
            item['url']!.startsWith('https://'))
        .toList(growable: false);
  }

  Future<ChatResult> sendMessagesStreaming(
    List<Map<String, String>> messages,
    void Function(String fullText) onText, {
    void Function(String status)? onStatus,
    Completer<void>? abortTrigger,
    String mode = 'chat',
  }) async {
    _validateMessages(messages);
    final token = await _requireToken();
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
      'Authorization': 'Bearer $token',
    };
    if (mode != 'chat' && mode != 'study') {
      throw Exception('Unsupported chat mode.');
    }
    final body = jsonEncode({'messages': messages, 'mode': mode});
    final http.BaseRequest request;
    if (abortTrigger != null) {
      request = http.AbortableRequest(
        'POST',
        _endpoint('/v1/chat/stream'),
        abortTrigger: abortTrigger.future,
      )
        ..headers.addAll(headers)
        ..body = body;
    } else {
      request = http.Request('POST', _endpoint('/v1/chat/stream'))
        ..headers.addAll(headers)
        ..body = body;
    }

    var fullText = '';
    var remaining = 0;
    var limit = 0;
    try {
      final response =
          await _client.send(request).timeout(const Duration(seconds: 90));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final responseBody = await response.stream.bytesToString();
        final decoded = _decode(http.Response(responseBody, response.statusCode));
        throw Exception(
          decoded['detail']?.toString() ?? 'The AI server returned an error.',
        );
      }

      await for (final line in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        final raw = line.substring(5).trim();
        if (raw.isEmpty) continue;
        final event = jsonDecode(raw) as Map<String, dynamic>;
        if (event['type'] == 'status' && event['status'] is String) {
          onStatus?.call(event['status'] as String);
        } else if (event['type'] == 'delta' && event['text'] is String) {
          fullText += event['text'] as String;
          onText(fullText);
        } else if (event['type'] == 'done') {
          remaining = event['usage_remaining'] as int? ?? 0;
          limit = event['daily_limit'] as int? ?? 0;
        } else if (event['type'] == 'error') {
          throw Exception(event['message']?.toString() ?? 'The AI stream failed.');
        }
      }
    } catch (_) {
      if (abortTrigger?.isCompleted ?? false) {
        return ChatResult(
          reply: fullText.trim(),
          usageRemaining: remaining,
          dailyLimit: limit,
          wasStopped: true,
        );
      }
      rethrow;
    }

    final wasStopped = abortTrigger?.isCompleted ?? false;
    if (fullText.trim().isEmpty && !wasStopped) {
      throw Exception('The AI server returned an empty reply.');
    }
    return ChatResult(
      reply: fullText.trim(),
      usageRemaining: remaining,
      dailyLimit: limit,
      wasStopped: wasStopped,
    );
  }

  Future<void> submitFeedback({required String rating}) async {
    if (rating != 'like' && rating != 'dislike') {
      throw Exception('Invalid feedback selection.');
    }
    final token = await _requireToken();
    final result = await _client.post(
      _endpoint('/v1/feedback'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'rating': rating}),
    ).timeout(const Duration(seconds: 20));
    _decode(result);
  }

  Future<void> reportResponse(String response) async {
    final token = await _requireToken();
    final result = await _client.post(
      _endpoint('/v1/chat/report'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'response': response.length > 8000 ? response.substring(0, 8000) : response}),
    ).timeout(const Duration(seconds: 20));
    _decode(result);
  }

  Map<String, dynamic> _decode(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw Exception('The AI server returned an invalid response.');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail =
          decoded is Map<String, dynamic> ? decoded['detail'] : null;
      if (response.statusCode == 429 &&
          detail is Map<String, dynamic> &&
          detail['message'] is String) {
        throw Exception(detail['message'] as String);
      }
      if (detail is String && detail.trim().isNotEmpty) {
        throw Exception(detail.trim());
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
      throw Exception(
        'The AI server response was not in the expected format.',
      );
    }
    return decoded;
  }

  void close() => _client.close();
}
