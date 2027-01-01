import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ChatHistoryService {
  static const _guestStorageKey = 'nexora_chat_history_v1_guest';
  static const _tokenKey = 'nexora_access_token';
  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(migrateWithBackup: true),
  );
  static final http.Client _client = http.Client();

  static Future<String?> _token() => _secureStorage.read(key: _tokenKey);

  static String _localKeyForToken(String? token) {
    if (token != null && token.isNotEmpty) {
      try {
        final parts = token.split('.');
        if (parts.length == 3) {
          final payload = jsonDecode(
            utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
          ) as Map<String, dynamic>;
          final userId = payload['sub']?.toString();
          if (userId != null && userId.isNotEmpty) {
            return 'nexora_chat_history_v1_user_$userId';
          }
        }
      } catch (_) {
        // Fall back to guest-only storage for an unreadable token.
      }
    }
    return _guestStorageKey;
  }

  static Future<List<Map<String, dynamic>>> _readLocal() async {
    final token = await _token();
    final preferences = await SharedPreferences.getInstance();
    final localKey = _localKeyForToken(token);
    var raw = preferences.getString(localKey);
    if (raw == null && (token == null || token.isEmpty)) {
      // Preserve pre-account local history in the guest-only space.
      raw = preferences.getString('nexora_chat_history_v1');
      if (raw != null) {
        await preferences.setString(localKey, raw);
        await preferences.remove('nexora_chat_history_v1');
      }
    }
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeLocal(
    List<Map<String, dynamic>> conversations,
  ) async {
    final token = await _token();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _localKeyForToken(token),
      jsonEncode(conversations),
    );
  }

  static Future<List<Map<String, dynamic>>> getConversations() async {
    final local = await _readLocal();
    final token = await _token();
    if (token != null && token.isNotEmpty && _baseUrl.isNotEmpty) {
      try {
        final response = await _client
            .get(
              Uri.parse('$_baseUrl/v1/conversations'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body) as Map<String, dynamic>;
          final remote = (decoded['conversations'] as List? ?? [])
              .whereType<Map>()
              .map((item) {
            final value = Map<String, dynamic>.from(item);
            return <String, dynamic>{
              'id': value['id'],
              'title': value['title'],
              'updatedAt': value['updated_at'],
              'messages': value['messages'],
            };
          }).toList();
          final merged = <String, Map<String, dynamic>>{};
          for (final item in local) {
            final id = item['id'];
            if (id is String) merged[id] = item;
          }
          for (final item in remote) {
            final id = item['id'];
            if (id is String) {
              final previous = merged[id];
              final oldTime = previous?['updatedAt'] as int? ?? 0;
              final newTime = item['updatedAt'] as int? ?? 0;
              if (previous == null || newTime >= oldTime) {
                // The server stores text conversation history only. Preserve
                // locally cached generated images when refreshing its messages.
                final localMessages = previous?['messages'];
                final remoteMessages = item['messages'];
                if (localMessages is List && remoteMessages is List) {
                  final count = localMessages.length < remoteMessages.length
                      ? localMessages.length
                      : remoteMessages.length;
                  for (var index = 0; index < count; index++) {
                    final localMessage = localMessages[index];
                    final remoteMessage = remoteMessages[index];
                    if (localMessage is Map &&
                        remoteMessage is Map &&
                        localMessage['role'] == remoteMessage['role'] &&
                        localMessage['content'] == remoteMessage['content'] &&
                        localMessage['image_base64'] is String &&
                        !remoteMessage.containsKey('image_base64')) {
                      remoteMessage['image_base64'] = localMessage['image_base64'];
                    }
                  }
                }
                merged[id] = item;
              }
            }
          }
          final result = merged.values.toList()
            ..sort((a, b) => (b['updatedAt'] as int? ?? 0)
                .compareTo(a['updatedAt'] as int? ?? 0));
          await _writeLocal(result);
          return result;
        }
      } catch (_) {
        // Keep the local history available when the server is offline.
      }
    }
    local.sort((a, b) => (b['updatedAt'] as int? ?? 0)
        .compareTo(a['updatedAt'] as int? ?? 0));
    return local;
  }

  static Future<Map<String, dynamic>?> getConversation(String id) async {
    final conversations = await getConversations();
    for (final conversation in conversations) {
      if (conversation['id'] == id) return conversation;
    }
    return null;
  }

  static Future<void> saveConversation({
    required String id,
    required List<Map<String, dynamic>> messages,
  }) async {
    if (messages.isEmpty) return;
    final conversations = await _readLocal();
    final firstUserMessage = messages.firstWhere(
      (message) => message['role'] == 'user',
      orElse: () => const {'content': 'New conversation'},
    );
    final rawTitle = firstUserMessage['content']?.toString() ?? 'New conversation';
    final title = rawTitle.length > 48
        ? '${rawTitle.substring(0, 48)}…'
        : rawTitle;
    final updatedAt = DateTime.now().millisecondsSinceEpoch;
    final entry = <String, dynamic>{
      'id': id,
      'title': title,
      'updatedAt': updatedAt,
      'messages': messages,
    };
    final index =
        conversations.indexWhere((conversation) => conversation['id'] == id);
    if (index >= 0) {
      conversations[index] = entry;
    } else {
      conversations.insert(0, entry);
    }
    await _writeLocal(conversations);

    final token = await _token();
    if (token == null || token.isEmpty || _baseUrl.isEmpty) return;
    try {
      await _client
          .put(
            Uri.parse('$_baseUrl/v1/conversations/$id'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'title': title,
              'updated_at': updatedAt,
              'messages': messages.map((message) {
                // Generated image bytes stay in local chat history; do not send
                // multi-megabyte base64 payloads to the text conversation API.
                final remoteMessage = Map<String, dynamic>.from(message)
                  ..remove('image_base64');
                return remoteMessage;
              }).toList(),
            }),
          )
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      // Local save remains successful; a later refresh can retry sync.
    }
  }

  static Future<void> deleteConversation(String id) async {
    final conversations = await _readLocal();
    conversations.removeWhere((conversation) => conversation['id'] == id);
    await _writeLocal(conversations);
    final token = await _token();
    if (token == null || token.isEmpty || _baseUrl.isEmpty) return;
    try {
      await _client
          .delete(
            Uri.parse('$_baseUrl/v1/conversations/$id'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      // Local deletion remains effective if the server is unreachable.
    }
  }
}
