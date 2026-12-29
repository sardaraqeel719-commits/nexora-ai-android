import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/agent_service.dart';

class _AgentChatEntry {
  const _AgentChatEntry({
    required this.text,
    required this.isUser,
    this.sources = const [],
    this.note,
  });
  final String text;
  final bool isUser;
  final List<AgentChatSource> sources;
  final String? note;
}

class AgentWorkspaceScreen extends StatefulWidget {
  const AgentWorkspaceScreen({super.key, AgentService? service})
      : _service = service;

  final AgentService? _service;

  @override
  State<AgentWorkspaceScreen> createState() => _AgentWorkspaceScreenState();
}

class _AgentWorkspaceScreenState extends State<AgentWorkspaceScreen> {
  static const _accent = Color(0xFF91A9FF);
  late final AgentService _service = widget._service ?? AgentService();
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final List<_AgentChatEntry> _messages = [
    const _AgentChatEntry(
      text: 'السلام علیکم! میں NEXORA Agent ہوں۔ آپ مجھ سے کوئی سوال پوچھیں یا کہیں کہ ویب پر تلاش کر کے معلومات، تازہ خبریں، موازنہ یا خلاصہ بتاؤں۔ میں دستیاب عوامی سرچ ذرائع سے تحقیق کر کے جواب اور اصل لنکس دوں گا۔',
      isUser: false,
      note: 'فی الحال تحقیق عوامی سرچ نتائج کے snippets پر مبنی ہے؛ مکمل ویب صفحات پڑھنے کے لیے الگ مفت browser provider درکار ہے۔',
    ),
  ];
  AgentTaskList? _taskList;
  bool _loading = true;
  bool _busy = false;
  String? _taskError;
  String? _taskNotice;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _refreshTasks();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _pollTimer?.cancel();
    if (widget._service == null) _service.close();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final message = _messageController.text.trim();
    if (message.length < 2 || _busy) return;
    _messageController.clear();
    setState(() {
      _messages.add(_AgentChatEntry(text: message, isUser: true));
      _busy = true;
    });
    _scrollToBottom();
    try {
      final previousUserMessages = _messages
          .where((entry) => entry.isUser)
          .map((entry) => entry.text)
          .toList();
      if (previousUserMessages.isNotEmpty) previousUserMessages.removeLast();
      final context = previousUserMessages.length > 4
          ? previousUserMessages.sublist(previousUserMessages.length - 4)
          : previousUserMessages;
      final result = await _service.researchMessage(message, context: context);
      if (!mounted) return;
      setState(() {
        _messages.add(_AgentChatEntry(
          text: result.reply,
          isUser: false,
          sources: result.sources,
          note: result.message,
        ));
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _messages.add(_AgentChatEntry(
          text: 'معذرت، اس سوال پر قابلِ اعتماد عوامی نتائج حاصل نہیں ہو سکے۔\n\n${error.toString().replaceFirst('Exception: ', '')}',
          isUser: false,
        ));
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _refreshTasks() async {
    if (mounted) setState(() => _loading = true);
    try {
      final result = await _service.listTasks();
      if (!mounted) return;
      setState(() {
        _taskList = result;
        _loading = false;
        _taskError = null;
      });
      _syncTaskPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _taskError = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _syncTaskPolling() {
    final hasActiveTask = _taskList?.tasks.any(
          (task) => const {'planning', 'running', 'verifying', 'awaiting_approval'}.contains(task.status),
        ) ?? false;
    if (hasActiveTask && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
        if (!mounted || _loading || _busy) return;
        _refreshTasks();
      });
    } else if (!hasActiveTask) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _taskRun(Future<void> Function() action, String successMessage) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _taskError = null;
      _taskNotice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() => _taskNotice = successMessage);
      await _refreshTasks();
    } catch (error) {
      if (!mounted) return;
      setState(() => _taskError = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'completed':
        return const Color(0xFF5BD6A0);
      case 'failed':
        return const Color(0xFFFF7777);
      case 'running':
      case 'planning':
      case 'verifying':
        return const Color(0xFFFFD479);
      default:
        return _accent;
    }
  }

  Widget _sourceList(List<AgentChatSource> sources) {
    if (sources.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        const Text('ذرائع / Sources', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
        const SizedBox(height: 5),
        ...sources.map((source) => Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: InkWell(
            onTap: () async {
              final uri = Uri.tryParse(source.url);
              if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.open_in_new_rounded, size: 15, color: _accent),
                const SizedBox(width: 7),
                Expanded(child: Text(source.title, style: const TextStyle(color: _accent, fontSize: 12, decoration: TextDecoration.underline))),
              ],
            ),
          ),
        )),
      ],
    );
  }

  Widget _chatBubble(_AgentChatEntry entry) {
    return Align(
      alignment: entry.isUser ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: entry.isUser ? const Color(0xFF253C73) : const Color(0xFF111D32),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entry.isUser)
              SelectableText(entry.text)
            else
              MarkdownBody(data: entry.text, selectable: true),
            _sourceList(entry.sources),
            if (entry.note?.isNotEmpty == true) ...[
              const SizedBox(height: 10),
              Text(entry.note!, style: const TextStyle(color: Colors.white54, fontSize: 10)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _taskCard(AgentTask task) {
    final status = task.status;
    final canCancel = !const {'completed', 'failed', 'cancelled'}.contains(status);
    final canPause = status == 'queued';
    final canResume = status == 'paused';
    final canStart = status == 'queued' && (_taskList?.executionAvailable ?? false);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF111D32),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(task.goal, style: const TextStyle(fontWeight: FontWeight.w600))),
            Text(status.toUpperCase(), style: TextStyle(color: _statusColor(status), fontSize: 10, fontWeight: FontWeight.bold)),
          ]),
          if (task.currentStep?.isNotEmpty == true) ...[
            const SizedBox(height: 7),
            Text(task.currentStep!, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
          if (task.stepsTotal > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: (task.stepsCompleted / task.stepsTotal).clamp(0.0, 1.0).toDouble()),
          ],
          if (task.result?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            MarkdownBody(data: task.result!, selectable: true),
          ],
          if (task.error?.isNotEmpty == true)
            Text(task.error!, style: const TextStyle(color: Color(0xFFFF8B8B), fontSize: 12)),
          Wrap(spacing: 6, children: [
            if (canStart) TextButton(onPressed: _busy ? null : () => _taskRun(() => _service.startTask(task.id), 'Task started.'), child: const Text('Start')),
            if (canPause) TextButton(onPressed: _busy ? null : () => _taskRun(() => _service.pauseTask(task.id), 'Task paused.'), child: const Text('Pause')),
            if (canResume) TextButton(onPressed: _busy ? null : () => _taskRun(() => _service.resumeTask(task.id), 'Task resumed.'), child: const Text('Resume')),
            if (canCancel) TextButton(onPressed: _busy ? null : () => _taskRun(() => _service.cancelTask(task.id), 'Task cancelled.'), child: const Text('Cancel')),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasks = _taskList?.tasks ?? const <AgentTask>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Autonomous Agent'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _refreshTasks,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh tasks',
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF263D78), Color(0xFF17294D)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.travel_explore_rounded, size: 27),
                      SizedBox(height: 8),
                      Text('بات کریں، Agent تحقیق کرے گا', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      SizedBox(height: 5),
                      Text('اپنا سوال عام چیٹ کی طرح لکھیں۔ Agent عوامی ویب سرچ کرے گا، دستیاب شواہد کا خلاصہ دے گا اور اصل ذرائع کے لنکس دکھائے گا۔', style: TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                ..._messages.map(_chatBubble),
                if (_busy)
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(width: 9),
                        Text('Agent ویب پر تلاش کر رہا ہے…', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                    ),
                  ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Saved tasks and workflows', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                  subtitle: Text(_taskList?.executionAvailable == true ? 'Execution ready' : 'Research task execution status', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  children: [
                    if (_taskNotice != null) Align(alignment: Alignment.centerLeft, child: Text(_taskNotice!, style: const TextStyle(color: Color(0xFF5BD6A0), fontSize: 12))),
                    if (_taskError != null) Align(alignment: Alignment.centerLeft, child: Text(_taskError!, style: const TextStyle(color: Color(0xFFFF8B8B), fontSize: 12))),
                    if (_loading)
                      const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())
                    else if (tasks.isEmpty)
                      const Padding(padding: EdgeInsets.all(12), child: Text('No saved tasks yet.', style: TextStyle(color: Colors.white60)))
                    else
                      ...tasks.map(_taskCard),
                  ],
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              decoration: const BoxDecoration(
                color: Color(0xFF101A2C),
                border: Border(top: BorderSide(color: Color(0x22FFFFFF))),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'Agent سے کچھ پوچھیں…',
                        filled: true,
                        fillColor: const Color(0xFF111D32),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _busy ? null : _sendMessage,
                    icon: const Icon(Icons.send_rounded),
                    tooltip: 'Send to Agent',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
