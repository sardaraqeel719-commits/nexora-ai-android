import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../services/chat_history_service.dart';
import '../services/chat_service.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.previewOnly = false,
    this.conversationId,
    this.initialPrompt,
    this.onConversationChanged,
    this.onBranchNewChat,
    this.preserveToolLayout = false,
  });

  final bool previewOnly;
  final String? conversationId;
  final String? initialPrompt;
  final ValueChanged<String?>? onConversationChanged;
  final ValueChanged<String>? onBranchNewChat;
  final bool preserveToolLayout;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _service = ChatService();
  static const MethodChannel _ttsChannel = MethodChannel('com.nexoraai.app/tts');
  final stt.SpeechToText _speech = stt.SpeechToText();
  final List<_ChatMessage> _messages = [];
  late String? _conversationId = widget.conversationId;
  bool _isSending = false;
  bool _isListening = false;
  String _voicePrefix = '';
  bool _isLoading = true;
  String? _usageLabel;
  String? _documentName;
  String? _documentContext;
  bool _isUploadingDocument = false;
  bool _searchingWeb = false;
  Timer? _streamUpdateTimer;
  String? _pendingStreamText;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialPrompt ?? '';
    _loadConversation();
  }

  Future<void> _loadConversation() async {
    final id = _conversationId;
    if (id != null) {
      final saved = await ChatHistoryService.getConversation(id);
      if (!mounted) return;
      final savedMessages = (saved?['messages'] as List?)
              ?.whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList() ??
          [];
      setState(() {
        _messages
          ..clear()
          ..addAll(savedMessages.map((message) => _ChatMessage(
                text: message['content'] as String? ?? '',
                isUser: message['role'] == 'user',
              )));
        _isLoading = false;
      });
    } else if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _streamUpdateTimer?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    _speech.stop();
    _ttsChannel.invokeMethod<void>('stop');
    _service.close();
    super.dispose();
  }

  Future<void> _saveMessages() async {
    final id = _conversationId;
    if (id == null) return;
    final messages = _messages
        .where((message) => !message.isError && message.text.trim().isNotEmpty)
        .map((message) => <String, String>{
              'role': message.isUser ? 'user' : 'assistant',
              'content': message.text,
            })
        .toList(growable: false);
    await ChatHistoryService.saveConversation(id: id, messages: messages);
  }

  void _branchNewChat(String response) {
    final excerpt = response.length > 7600 ? response.substring(0, 7600) : response;
    widget.onBranchNewChat?.call('Continue from this response:\n\n$excerpt');
  }

  Future<void> _copyResponse(String response) async {
    await Clipboard.setData(ClipboardData(text: response));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Response copied.')),
      );
    }
  }

  Future<void> _submitResponseFeedback(String rating) async {
    try {
      await _service.submitFeedback(rating: rating);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Thanks for your feedback.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _reportResponse(String response) async {
    try {
      await _service.reportResponse(response);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Report submitted.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  void _startNewChat() {
    setState(() {
      _conversationId = null;
      _messages.clear();
      _controller.clear();
    });
    widget.onConversationChanged?.call(null);
  }

  Future<void> _pickPdf() async {
    if (_isSending || _isUploadingDocument) return;
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      );
      if (selection == null || selection.files.isEmpty) return;
      final file = selection.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw Exception('Could not read the selected PDF file.');
      }
      if (bytes.length > 10 * 1024 * 1024) {
        throw Exception('PDF size must not exceed 10 MB.');
      }
      setState(() => _isUploadingDocument = true);
      final extracted = await _service.extractPdf(file.name, bytes);
      final text = extracted['text'] as String? ?? '';
      if (text.trim().isEmpty) {
        throw Exception('No selectable text was found. Scanned PDFs need OCR, which is not available yet.');
      }
      if (!mounted) return;
      setState(() {
        _documentName = extracted['filename'] as String? ?? file.name;
        _documentContext = text.length > 6000 ? text.substring(0, 6000) : text;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF is ready. Ask a question about its contents.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingDocument = false);
    }
  }

  Future<void> _sendMessage() async {
    final prompt = _controller.text.trim();
    if (prompt.isEmpty || _isSending || _isLoading) return;
    if (widget.previewOnly) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Live AI chat is not connected in preview mode. Sign in after the backend is configured.'),
        ),
      );
      return;
    }
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
    }
    _conversationId ??= DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _messages.add(_ChatMessage(text: prompt, isUser: true));
      _messages.add(const _ChatMessage(text: '', isUser: false));
      _controller.clear();
      _isSending = true;
    });
    await _saveMessages();
    _scrollToBottom();
    try {
      final history = _messages
          .where((message) => !message.isError && message.text.trim().isNotEmpty)
          .toList(growable: false);
      final recent = history.length > 24
          ? history.sublist(history.length - 24)
          : history;
      final requestMessages = recent
          .map((message) => <String, String>{
                'role': message.isUser ? 'user' : 'assistant',
                'content': message.text,
              })
          .toList(growable: false);
      final documentContext = _documentContext;
      if (documentContext != null && requestMessages.isNotEmpty) {
        final lastUserIndex = requestMessages.lastIndexWhere((item) => item['role'] == 'user');
        if (lastUserIndex >= 0) {
          final currentPrompt = requestMessages[lastUserIndex]['content'] ?? '';
          final contextHeader = '\n\nPDF context ($_documentName):\n';
          final availableContext = 8000 - currentPrompt.length - contextHeader.length;
          if (availableContext <= 0) {
            throw Exception('Please shorten your question so the PDF context can be included.');
          }
          requestMessages[lastUserIndex]['content'] =
              '$currentPrompt$contextHeader'
              '${documentContext.substring(0, documentContext.length > availableContext ? availableContext : documentContext.length)}';
        }
      }
      final result = await _service.sendMessagesStreaming(
        requestMessages,
        _queueStreamUpdate,
        onStatus: (status) {
          if (mounted && !widget.preserveToolLayout) setState(() => _searchingWeb = status == 'searching_web');
        },
      );
      _streamUpdateTimer?.cancel();
      _streamUpdateTimer = null;
      _pendingStreamText = null;
      if (!mounted) return;
      setState(() {
        _searchingWeb = false;
        if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError) {
          _messages[_messages.length - 1] = _ChatMessage(text: result.reply, isUser: false);
        }
        _usageLabel = 'Daily messages remaining: ${result.usageRemaining} / ${result.dailyLimit}';
      });
      await _saveMessages();
    } catch (error) {
      _streamUpdateTimer?.cancel();
      _streamUpdateTimer = null;
      _pendingStreamText = null;
      if (!mounted) return;
      setState(() {
        _searchingWeb = false;
        if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError && _messages.last.text.isEmpty) {
          _messages.removeLast();
        }
        _messages.add(_ChatMessage(
          text: error.toString().replaceFirst('Exception: ', ''),
          isUser: false,
          isError: true,
        ));
      });
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
      return;
    }
    try {
      // Keep any text already in the composer and preserve the recognized draft
      // when Android's speech service ends a recognition session automatically.
      _voicePrefix = _controller.text.trim();
      final available = await _speech.initialize(
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') && mounted) {
            // Recognition may stop after a pause or an OS timeout. Never clear
            // the draft; the user can review it and press Send manually.
            setState(() => _isListening = false);
          }
        },
        onError: (_) {
          // Keep all recognized words in the message field after an error.
          if (mounted) setState(() => _isListening = false);
        },
      );
      if (!available) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Speech recognition is unavailable. Check microphone permission and device speech services.')),
          );
        }
        return;
      }
      await _speech.listen(
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            final recognized = result.recognizedWords.trim();
            _controller.text = [
              if (_voicePrefix.isNotEmpty) _voicePrefix,
              if (recognized.isNotEmpty) recognized,
            ].join(' ');
            _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
          });
        },
        listenOptions: stt.SpeechListenOptions(
          // Give the user plenty of time; sending always remains a separate action.
          listenFor: const Duration(minutes: 5),
          pauseFor: const Duration(seconds: 30),
        ),
      );
      if (mounted) setState(() => _isListening = true);
    } catch (_) {
      if (mounted) {
        setState(() => _isListening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not start voice input. Please check microphone permission.')),
        );
      }
    }
  }

  Future<void> _speak(String text) async {
    try {
      await _ttsChannel.invokeMethod<void>('speak', {'text': text});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Text-to-speech is unavailable on this device.')),
        );
      }
    }
  }

  void _queueStreamUpdate(String partialText) {
    _pendingStreamText = partialText;
    if (_searchingWeb) _searchingWeb = false;
    if (_streamUpdateTimer?.isActive ?? false) return;
    _streamUpdateTimer = Timer(const Duration(milliseconds: 80), () {
      _streamUpdateTimer = null;
      final text = _pendingStreamText;
      if (!mounted || text == null) return;
      setState(() {
        if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError) {
          _messages[_messages.length - 1] = _ChatMessage(text: text, isUser: false);
        }
      });
      _scrollToBottom(animate: false);
    });
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (animate) {
        _scrollController.animateTo(
          position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (widget.preserveToolLayout)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome, color: Color(0xFF9CB0FF)),
                const SizedBox(width: 10),
                const Expanded(child: Text('AI Assistant', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold))),
                if (_usageLabel != null)
                  SizedBox(width: 112, child: Text(_usageLabel!, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 10, color: Colors.white60))),
                IconButton(onPressed: _startNewChat, tooltip: 'New chat', icon: const Icon(Icons.add_comment_outlined)),
              ],
            ),
          ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.forum_outlined,
                                size: 54, color: Color(0xFF9CB0FF)),
                            SizedBox(height: 16),
                            Text('Start a conversation',
                                style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold)),
                            SizedBox(height: 8),
                            Text(
                              'Ask a question. Chats save on this device and sync to your account when online.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: _messages.length + (_isSending && _messages.isNotEmpty && _messages.last.text.isEmpty ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (_isSending && _messages.isNotEmpty && _messages.last.text.isEmpty && index == _messages.length) {
                          return Padding(
                            padding: EdgeInsets.fromLTRB(8, 12, 8, 16),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _ThinkingIndicator(searchingWeb: _searchingWeb),
                            ),
                          );
                        }
                        final message = _messages[index];
                        return Align(
                          alignment: message.isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 330),
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: message.isUser
                                  ? const Color(0xFF304B8D)
                                  : const Color(0xFF14213A),
                              borderRadius: BorderRadius.circular(18),
                              border: message.isError
                                  ? Border.all(color: Colors.orangeAccent)
                                  : null,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (message.isUser || message.isError)
                                  SelectableText(
                                    message.text,
                                    style: TextStyle(fontSize: widget.preserveToolLayout ? 14 : 16, color: Colors.white),
                                  )
                                else
                                  MarkdownBody(
                                    data: message.text,
                                    selectable: true,
                                    styleSheet: MarkdownStyleSheet(
                                      p: TextStyle(color: Colors.white, fontSize: widget.preserveToolLayout ? 14 : 16, height: 1.6),
                                      h1: const TextStyle(color: Color(0xFF65D9FF), fontSize: 23, fontWeight: FontWeight.w800, height: 1.3),
                                      h2: const TextStyle(color: Color(0xFF83B9FF), fontSize: 20, fontWeight: FontWeight.w800, height: 1.3),
                                      h3: const TextStyle(color: Color(0xFFB6A0FF), fontSize: 17, fontWeight: FontWeight.w800, height: 1.3),
                                      strong: const TextStyle(color: Color(0xFF8FE6FF), fontWeight: FontWeight.w800),
                                      em: const TextStyle(color: Color(0xFFD5C7FF), fontStyle: FontStyle.italic),
                                      listBullet: const TextStyle(color: Color(0xFF65D9FF), fontSize: 14),
                                      code: const TextStyle(color: Color(0xFFFFD68A), backgroundColor: Color(0xFF0B1425), fontSize: 13),
                                    ),
                                  ),
                                if (!message.isUser && !message.isError && message.text.trim().isNotEmpty && !widget.preserveToolLayout)
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 2,
                                    children: [
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'Read response aloud',
                                        onPressed: () => _speak(message.text),
                                        icon: const Icon(Icons.volume_up_outlined, size: 19),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'Like response',
                                        onPressed: () => _submitResponseFeedback('like'),
                                        icon: const Icon(Icons.thumb_up_alt_outlined, size: 18),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'Dislike response',
                                        onPressed: () => _submitResponseFeedback('dislike'),
                                        icon: const Icon(Icons.thumb_down_alt_outlined, size: 18),
                                      ),
                                      PopupMenuButton<String>(
                                        tooltip: 'More response actions',
                                        icon: const Icon(Icons.more_horiz_rounded, size: 21),
                                        onSelected: (action) {
                                          if (action == 'copy') _copyResponse(message.text);
                                          if (action == 'report') _reportResponse(message.text);
                                          if (action == 'branch') _branchNewChat(message.text);
                                        },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'copy', child: Text('Copy')),
                                          PopupMenuItem(value: 'report', child: Text('Report')),
                                          PopupMenuItem(value: 'branch', child: Text('Branch to new chat')),
                                        ],
                                      ),
                                    ],
                                  ),
                                if (!message.isUser && !message.isError && message.text.trim().isNotEmpty && widget.preserveToolLayout)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Read response aloud',
                                      onPressed: () => _speak(message.text),
                                      icon: const Icon(Icons.volume_up_outlined, size: 19),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
        if (_usageLabel != null && !widget.preserveToolLayout)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(_usageLabel!, style: const TextStyle(fontSize: 10, color: Colors.white60)),
            ),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: widget.preserveToolLayout ? const EdgeInsets.fromLTRB(14, 4, 14, 8) : const EdgeInsets.fromLTRB(12, 2, 12, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_documentName != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        const Icon(Icons.picture_as_pdf, size: 17, color: Color(0xFF9CB0FF)),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(_documentName!, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Remove PDF',
                          onPressed: _isSending ? null : () => setState(() {
                            _documentName = null;
                            _documentContext = null;
                          }),
                          icon: const Icon(Icons.close, size: 17),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    IconButton(
                      onPressed: _isSending || _isUploadingDocument ? null : _pickPdf,
                      tooltip: 'Attach PDF',
                      icon: _isUploadingDocument
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.attach_file_rounded),
                    ),
                    Expanded(
                      child: TextField(
                    controller: _controller,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    decoration: InputDecoration(
                      hintText: 'Message NEXZIN...',
                      filled: true,
                      fillColor: const Color(0xFF14213A),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  onPressed: _isSending ? null : _toggleListening,
                  tooltip: _isListening ? 'Stop voice input' : 'Voice input',
                  icon: Icon(_isListening ? Icons.stop_circle_outlined : Icons.mic_none_rounded),
                ),
                const SizedBox(width: 4),
                IconButton.filled(
                  onPressed: _isSending || _isLoading ? null : _sendMessage,
                  icon: const Icon(Icons.send_rounded),
                  tooltip: 'Send message',
                ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ThinkingIndicator extends StatefulWidget {
  const _ThinkingIndicator({this.searchingWeb = false});

  final bool searchingWeb;

  @override
  State<_ThinkingIndicator> createState() => _ThinkingIndicatorState();
}

class _ThinkingIndicatorState extends State<_ThinkingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF14213A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF354B80)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (index) {
                  final phase = (_controller.value + index / 3) % 1;
                  final lift = phase < 0.5
                      ? phase * 2
                      : (1 - phase) * 2;
                  return Transform.translate(
                    offset: Offset(0, -7 * lift),
                    child: Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: index == 0
                            ? const Color(0xFFB18CFF)
                            : index == 1
                                ? const Color(0xFF829EFF)
                                : const Color(0xFF42D9F5),
                        shape: BoxShape.circle,
                      ),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(height: 7),
          Text(
            widget.searchingWeb ? 'Searching websites...' : 'Thinking...',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatMessage {
  const _ChatMessage({
    required this.text,
    required this.isUser,
    this.isError = false,
  });

  final String text;
  final bool isUser;
  final bool isError;
}
