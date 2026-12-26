import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ChatHistoryService {
  static const _storageKey = 'nexora_chat_history_v1';

  static Future<List<Map<String, dynamic>>> getConversations() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final conversations = decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      conversations.sort((a, b) =>
          (b['updatedAt'] as int? ?? 0).compareTo(a['updatedAt'] as int? ?? 0));
      return conversations;
    } catch (_) {
      return [];
    }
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
    required List<Map<String, String>> messages,
  }) async {
    if (messages.isEmpty) return;
    final conversations = await getConversations();
    final firstUserMessage = messages.firstWhere(
      (message) => message['role'] == 'user',
      orElse: () => const {'content': 'New conversation'},
    );
    final rawTitle = firstUserMessage['content'] ?? 'New conversation';
    final title = rawTitle.length > 48
        ? '${rawTitle.substring(0, 48)}…'
        : rawTitle;
    final entry = <String, dynamic>{
      'id': id,
      'title': title,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'messages': messages,
    };
    final index =
        conversations.indexWhere((conversation) => conversation['id'] == id);
    if (index >= 0) {
      conversations[index] = entry;
    } else {
      conversations.insert(0, entry);
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_storageKey, jsonEncode(conversations));
  }

  static Future<void> deleteConversation(String id) async {
    final conversations = await getConversations();
    conversations.removeWhere((conversation) => conversation['id'] == id);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_storageKey, jsonEncode(conversations));
  }
}
