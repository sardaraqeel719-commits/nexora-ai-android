import 'package:flutter/material.dart';

import '../services/chat_history_service.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.onOpenConversation,
    this.isActive = false,
  });

  final ValueChanged<String> onOpenConversation;
  final bool isActive;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late Future<List<Map<String, dynamic>>> _conversations;

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      setState(_refresh);
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _conversations = ChatHistoryService.getConversations();
  }

  Future<void> _delete(String id) async {
    await ChatHistoryService.deleteConversation(id);
    if (!mounted) return;
    setState(_refresh);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _conversations,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final conversations = snapshot.data ?? [];
        if (conversations.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, size: 54, color: Color(0xFF9CB0FF)),
                  SizedBox(height: 14),
                  Text('No conversations yet',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Text('Your saved chats will appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70)),
                ],
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: conversations.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final conversation = conversations[index];
            final id = conversation['id'] as String;
            final title = conversation['title'] as String? ?? 'Conversation';
            final updatedAt = DateTime.fromMillisecondsSinceEpoch(
              conversation['updatedAt'] as int? ?? 0,
            );
            return Card(
              color: const Color(0xFF14213A),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF263D78),
                  child: Icon(Icons.chat_bubble_outline),
                ),
                title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${updatedAt.day}/${updatedAt.month}/${updatedAt.year}',
                ),
                onTap: () => widget.onOpenConversation(id),
                trailing: IconButton(
                  tooltip: 'Delete conversation',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(id),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
