import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../services/chat_history_service.dart';
import '../services/chat_service.dart';
import 'text_to_voice_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.previewOnly = false,
    this.conversationId,
    this.initialPrompt,
    this.onConversationChanged,
    this.onBranchNewChat,
    this.preserveToolLayout = false,
    this.studyAssistantMode = false,
  });

  final bool previewOnly;
  final String? conversationId;
  final String? initialPrompt;
  final ValueChanged<String?>? onConversationChanged;
  final ValueChanged<String>? onBranchNewChat;
  final bool preserveToolLayout;
  final bool studyAssistantMode;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _service = ChatService();
  static const MethodChannel _ttsChannel = MethodChannel('com.nexoraai.app/tts');
  static const MethodChannel _galleryChannel = MethodChannel('com.nexoraai.app/gallery');
  final stt.SpeechToText _speech = stt.SpeechToText();
  final List<_ChatMessage> _messages = [];
  late String? _conversationId = widget.conversationId;
  bool _isSending = false;
  bool _isListening = false;
  String _voicePrefix = '';
  Timer? _voiceRestartTimer;
  bool _isLoading = true;
  String? _usageLabel;
  bool _searchingWeb = false;
  bool _generatingImage = false;
  bool _isPickingDocument = false;
  Uint8List? _attachedImageBytes;
  String? _attachedImageName;
  String? _attachedImageMime;
  String? _attachedDocumentName;
  String? _attachedDocumentText;
  Timer? _streamUpdateTimer;
  String? _pendingStreamText;
  Completer<void>? _streamAbort;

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
                imageBytes: message['image_base64'] is String
                    ? _decodeStoredImage(message['image_base64'] as String)
                    : null,
              )));
        _isLoading = false;
      });
    } else if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Uint8List? _decodeStoredImage(String encoded) {
    try {
      if (encoded.isEmpty || encoded.length > 8 * 1024 * 1024) return null;
      return base64Decode(encoded);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _streamUpdateTimer?.cancel();
    _voiceRestartTimer?.cancel();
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
        .map((message) => <String, dynamic>{
              'role': message.isUser ? 'user' : 'assistant',
              'content': message.text,
              if (message.imageBytes != null)
                'image_base64': base64Encode(message.imageBytes!),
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

  Future<void> _pickDocumentFile() async {
    if (_isPickingDocument || _isSending || widget.previewOnly) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'docx'],
      );
      if (file == null) return;
      final fileSize = await file.length();
      if (fileSize <= 0 || fileSize > 10 * 1024 * 1024) {
        throw Exception('Document size must be between 1 byte and 10 MB.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('Could not read this document. Please choose it again.');
      }
      if (mounted) setState(() => _isPickingDocument = true);
      final extracted = await _service.extractDocument(file.name, bytes);
      final text = extracted['text']?.toString() ?? '';
      if (text.trim().isEmpty) {
        throw Exception(
          'No selectable text was found. Scanned/image-only PDFs and image-only Word files are not supported yet.',
        );
      }
      if (!mounted) return;
      setState(() {
        _attachedDocumentName = file.name;
        _attachedDocumentText = text;
      });
      final pageCount = extracted['page_count'] ?? 0;
      final wasTruncated = extracted['truncated'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(
            wasTruncated
                ? 'Document ready. Only the first 40,000 extracted characters are available; later text was omitted. Use a smaller document for complete coverage.'
                : (file.name.toLowerCase().endsWith('.pdf') ? 'PDF ready: $pageCount pages. Ask a question or send to summarize.' : 'Word document ready. Ask a question or send to summarize.'),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPickingDocument = false);
    }
  }

  Future<void> _captureCameraImage() async {
    if (_isPickingDocument || _isSending || widget.previewOnly) return;
    try {
      final captured = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (captured == null) return;
      final bytes = await captured.readAsBytes();
      if (bytes.isEmpty || bytes.length > 4 * 1024 * 1024) {
        throw Exception('The captured image is empty or larger than 4 MB.');
      }
      final name = captured.name.isNotEmpty ? captured.name : 'camera_photo.jpg';
      if (mounted) {
        setState(() {
          _attachedImageBytes = bytes;
          _attachedImageName = name;
          _attachedImageMime = 'image/jpeg';
          _attachedDocumentName = null;
          _attachedDocumentText = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Photo captured and attached. Tap Send to continue.')),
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

  Future<void> _pickImageFile() async {
    if (_isPickingDocument || _isSending || widget.previewOnly) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null) return;
      final fileSize = await file.length();
      if (fileSize <= 0 || fileSize > 4 * 1024 * 1024) {
        throw Exception('Images must be between 1 byte and 4 MB.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('Could not read this image. Please choose it again.');
      }
      final extension = file.extension?.toLowerCase();
      final mime = (extension == 'jpg' || extension == 'jpeg')
          ? 'image/jpeg'
          : (extension == 'png' ? 'image/png' : 'image/webp');
      if (mounted) {
        setState(() {
          _attachedImageBytes = bytes;
          _attachedImageName = file.name;
          _attachedImageMime = mime;
          _attachedDocumentName = null;
          _attachedDocumentText = null;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  bool _isImageGenerationRequest(String prompt) {
    final value = prompt.toLowerCase();
    final hasImageWord = RegExp(
      r'\b(image|picture|pic|photo|wallpaper|illustration|artwork|poster|logo|drawing|sketch|painting|portrait|thumbnail|banner|cover art)\b|\b(tasveer|tasvir|tasweer)\b|تصویر|تصویری|پکچر|تصوير|فوٹو|خاکہ|پینٹنگ|پورٹریٹ|पिक्चर|तस्वीर|फोटो|चित्र|रेखाचित्र|इमेज',
      caseSensitive: false,
    ).hasMatch(value);
    final hasCreateAction = RegExp(
      r'\b(generate|create|draw|make|design|paint|produce|sketch)\b|\b(bana|banao|banado|banana|banaane|bana\s+do|bana\s+de|bana\s+ke|bana\s+kar|tayyar\s+kar)\b|بناؤ|بناؤ|بنائیں|بنانا|بنانے|بنادو|بنا\s*دو|بنا\s*دیں|تیار\s*کرو|تیار\s*کریں|बना|बनाओ|बनाना|बनाने|बनादो|बना\s*दो|बनाके|बनाएं|तैयार\s*करो|ड्रॉ',
      caseSensitive: false,
    ).hasMatch(value);
    final isDirectDrawingRequest = RegExp(
      r'\b(draw|sketch|paint)\b|\b(drawing|sketch|painting)\b',
      caseSensitive: false,
    ).hasMatch(value);
    return (hasImageWord && hasCreateAction) || isDirectDrawingRequest;
  }

  Future<void> _generateImageInChat(String prompt) async {
    if (mounted) setState(() => _generatingImage = true);
    try {
      final bytes = await _service.generateImage(prompt: prompt);
      if (!mounted) return;
      setState(() {
        _searchingWeb = false;
        if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError) {
          _messages[_messages.length - 1] = _ChatMessage(
            text: 'Here is the image you requested.',
            isUser: false,
            imageBytes: bytes,
          );
        }
      });
      await _saveMessages();
    } finally {
      if (mounted) setState(() => _generatingImage = false);
    }
  }

  Future<void> _showGeneratedImage(Uint8List bytes) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF101B30),
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: 'Close image',
                onPressed: () => Navigator.of(dialogContext).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
            Flexible(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _downloadChatImage(bytes),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Download Image'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadChatImage(Uint8List bytes) async {
    final isJpeg = bytes.length >= 3 &&
        bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final extension = isJpeg ? 'jpg' : 'png';
    final mimeType = isJpeg ? 'image/jpeg' : 'image/png';
    try {
      await _galleryChannel.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'mimeType': mimeType,
        'fileName': 'NEXORA_AI_CHAT_${DateTime.now().millisecondsSinceEpoch}.$extension',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image saved to Gallery / Pictures/NEXORA AI.')),
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Could not save the image.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the image. Please try again.')),
        );
      }
    }
  }

  Future<void> _sendMessage() async {
    final typedPrompt = _controller.text.trim();
    final prompt = typedPrompt.isEmpty && _attachedDocumentText != null
        ? 'Please read this attached document and provide a clear summary.'
        : (typedPrompt.isEmpty && _attachedImageBytes != null
            ? 'Describe this image and identify its important details.'
            : typedPrompt);
    if (prompt.isEmpty || _isSending || _isLoading || _isPickingDocument) return;
    if (widget.previewOnly) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Live AI chat is not connected in preview mode. Sign in after the backend is configured.'),
        ),
      );
      return;
    }
    if (_isListening) {
      // Stop explicitly before sending so a late speech callback or pending
      // restart cannot repopulate the composer with text that was just sent.
      if (mounted) setState(() => _isListening = false);
      _voiceRestartTimer?.cancel();
      _voicePrefix = '';
      await _speech.stop();
    }
    _conversationId ??= DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _messages.add(_ChatMessage(text: prompt, isUser: true));
      _messages.add(const _ChatMessage(text: '', isUser: false));
      _controller.clear();
      _voicePrefix = '';
      _isSending = true;
    });
    await _saveMessages();
    _scrollToBottom();
    _streamAbort = Completer<void>();
    try {
      final imageBytes = _attachedImageBytes;
      if (imageBytes != null) {
        final answer = await _service.understandImage(
          bytes: imageBytes,
          mimeType: _attachedImageMime ?? 'image/jpeg',
          prompt: prompt,
        );
        if (!mounted) return;
        setState(() {
          _searchingWeb = false;
          if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError) {
            _messages[_messages.length - 1] = _ChatMessage(text: answer, isUser: false);
          }
          _attachedImageBytes = null;
          _attachedImageName = null;
          _attachedImageMime = null;
        });
        await _saveMessages();
        return;
      }
      if (_isImageGenerationRequest(prompt)) {
        await _generateImageInChat(prompt);
        return;
      }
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
          .toList(growable: true);
      if (_attachedDocumentText != null && requestMessages.isNotEmpty) {
        final lastUserIndex = requestMessages.lastIndexWhere(
          (message) => message['role'] == 'user',
        );
        if (lastUserIndex >= 0) {
          final document = _attachedDocumentText!;
          const chunkSize = 6500;
          final chunks = <String>[];
          for (var offset = 0; offset < document.length; offset += chunkSize) {
            final end = (offset + chunkSize < document.length)
                ? offset + chunkSize
                : document.length;
            chunks.add(document.substring(offset, end));
          }
          final documentMessages = <Map<String, String>>[];
          for (var i = 0; i < chunks.length; i++) {
            documentMessages.add({
              'role': 'user',
              'content': 'Attached document: ${_attachedDocumentName ?? 'document'} '
                  '(part ${i + 1} of ${chunks.length}). '
                  'Read and retain this document section; do not answer until the final question.\n'
                  '${chunks[i]}',
            });
          }
          documentMessages.add({
            'role': 'user',
            'content': 'I have provided all ${chunks.length} parts of the attached document. '
                'Consider the complete document and answer this question: $prompt',
          });
          requestMessages
            ..removeAt(lastUserIndex)
            ..insertAll(lastUserIndex, documentMessages);
          // Keep every PDF section and the latest question. Drop only the
          // oldest chat history if the 24-message API limit would be exceeded.
          while (requestMessages.length > 24) {
            requestMessages.removeAt(0);
          }
        }
      }
      final result = await _service.sendMessagesStreaming(
        requestMessages,
        _queueStreamUpdate,
        mode: widget.studyAssistantMode ? 'study' : 'chat',
        onStatus: (status) {
          if (mounted && !widget.preserveToolLayout) setState(() => _searchingWeb = status == 'searching_web');
        },
        abortTrigger: _streamAbort,
      );
      _streamUpdateTimer?.cancel();
      _streamUpdateTimer = null;
      _pendingStreamText = null;
      if (!mounted) return;
      setState(() {
        _searchingWeb = false;
        if (_messages.isNotEmpty && !_messages.last.isUser && !_messages.last.isError) {
          if (result.reply.trim().isEmpty) {
            _messages.removeLast();
          } else {
            _messages[_messages.length - 1] = _ChatMessage(text: result.reply, isUser: false);
          }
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
      _streamAbort = null;
      if (mounted) {
        setState(() => _isSending = false);
        _scrollToBottom();
      }
    }
  }

  void _stopMessageGeneration() {
    final abort = _streamAbort;
    if (abort != null && !abort.isCompleted) {
      abort.complete();
    }
  }

  Future<void> _toggleListening() async {
    if (_isListening) {
      // Mark the user's explicit stop before stopping the platform recognizer,
      // so its final status callback cannot restart the microphone.
      setState(() => _isListening = false);
      _voiceRestartTimer?.cancel();
      await _speech.stop();
      _voicePrefix = _controller.text.trim();
      return;
    }
    try {
      _voicePrefix = _controller.text.trim();
      final available = await _speech.initialize(
        onStatus: (status) {
          if (!mounted || !_isListening) return;
          if (status == 'done' || status == 'notListening') {
            // Android speech services often end one recognition segment after
            // a pause. Preserve the transcript and open another segment until
            // the user taps the microphone button to stop.
            _voicePrefix = _controller.text.trim();
            _scheduleVoiceRestart();
          }
        },
        onError: (_) {
          if (!mounted || !_isListening) return;
          // Keep the accumulated words and recover from transient recognizer
          // interruptions without sending or clearing the user's draft.
          _voicePrefix = _controller.text.trim();
          _scheduleVoiceRestart();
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
      if (!mounted) return;
      setState(() => _isListening = true);
      await _startVoiceRecognitionSegment();
    } catch (_) {
      if (mounted) {
        setState(() => _isListening = false);
        _voiceRestartTimer?.cancel();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not start voice input. Please check microphone permission.')),
        );
      }
    }
  }

  Future<void> _startVoiceRecognitionSegment() async {
    if (!mounted || !_isListening) return;
    await _speech.listen(
      onResult: (result) {
        if (!mounted || !_isListening) return;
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
        listenFor: const Duration(minutes: 5),
        pauseFor: const Duration(seconds: 30),
      ),
    );
  }

  void _scheduleVoiceRestart() {
    _voiceRestartTimer?.cancel();
    _voiceRestartTimer = Timer(const Duration(milliseconds: 650), () async {
      if (!mounted || !_isListening) return;
      try {
        await _startVoiceRecognitionSegment();
      } catch (_) {
        if (mounted && _isListening) {
          _voicePrefix = _controller.text.trim();
          _scheduleVoiceRestart();
        }
      }
    });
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
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                      itemCount: _messages.length + (_isSending && _messages.isNotEmpty && _messages.last.text.isEmpty ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (_isSending && _messages.isNotEmpty && _messages.last.text.isEmpty && index == _messages.length) {
                          return Padding(
                            padding: EdgeInsets.fromLTRB(8, 12, 8, 16),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _ThinkingIndicator(searchingWeb: _searchingWeb, generatingImage: _generatingImage),
                            ),
                          );
                        }
                        final message = _messages[index];
                        return Align(
                          alignment: message.isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * (message.isUser ? 0.76 : 0.90)),
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: EdgeInsets.all(message.isUser ? 12 : 14),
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
                                if (message.imageBytes != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: GestureDetector(
                                      onTap: () => _showGeneratedImage(message.imageBytes!),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Stack(
                                          alignment: Alignment.bottomRight,
                                          children: [
                                            Image.memory(
                                              message.imageBytes!,
                                              width: MediaQuery.sizeOf(context).width * 0.68,
                                              fit: BoxFit.contain,
                                              gaplessPlayback: true,
                                            ),
                                            Container(
                                              margin: const EdgeInsets.all(8),
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.72),
                                                borderRadius: BorderRadius.circular(20),
                                              ),
                                              child: const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.open_in_full, size: 14, color: Colors.white),
                                                  SizedBox(width: 5),
                                                  Text('View & Download', style: TextStyle(color: Colors.white, fontSize: 11)),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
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
            padding: widget.preserveToolLayout ? const EdgeInsets.fromLTRB(14, 4, 14, 8) : const EdgeInsets.fromLTRB(10, 2, 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!widget.preserveToolLayout && _attachedDocumentName != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6, left: 4),
                      child: InputChip(
                        avatar: Icon(_attachedDocumentName!.toLowerCase().endsWith('.docx') ? Icons.description_outlined : Icons.picture_as_pdf_rounded, size: 18),
                        label: Text(
                          _attachedDocumentName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted: _isSending
                            ? null
                            : () => setState(() {
                                  _attachedDocumentName = null;
                                  _attachedDocumentText = null;
                                }),
                      ),
                    ),
                  ),
                if (!widget.preserveToolLayout && _attachedImageName != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6, left: 4),
                      child: InputChip(
                        avatar: const Icon(Icons.image_outlined, size: 18),
                        label: Text(_attachedImageName!, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onDeleted: _isSending ? null : () => setState(() {
                          _attachedImageBytes = null;
                          _attachedImageName = null;
                          _attachedImageMime = null;
                        }),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    if (!widget.preserveToolLayout)
                      PopupMenuButton<String>(
                        tooltip: 'Add attachment',
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        itemBuilder: (context) => [
                          PopupMenuItem<String>(
                            value: 'camera',
                            onTap: _isPickingDocument ? null : _captureCameraImage,
                            child: Row(
                              children: [
                                Icon(Icons.camera_alt_outlined, size: 20),
                                SizedBox(width: 10),
                                Text('Camera'),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'file',
                            onTap: _isPickingDocument ? null : _pickDocumentFile,
                            child: Row(
                              children: [
                                Icon(Icons.attach_file_rounded, size: 20),
                                SizedBox(width: 10),
                                Text(_isPickingDocument ? 'Reading document...' : 'File (PDF/DOCX)'),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'image',
                            onTap: _isPickingDocument ? null : _pickImageFile,
                            child: Row(
                              children: [
                                Icon(Icons.image_outlined, size: 20),
                                SizedBox(width: 10),
                                Text('Image (JPG/PNG/WEBP)'),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'text_to_voice',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const TextToVoiceScreen(),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.record_voice_over_outlined, size: 20),
                                SizedBox(width: 10),
                                Text('Text to Voice'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    Expanded(
                      child: TextField(
                    controller: _controller,
                    minLines: 1,
                    maxLines: 4,
                    readOnly: false,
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
                if (_isSending && !widget.preserveToolLayout)
                  IconButton.filled(
                    onPressed: _stopMessageGeneration,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFB83D4B),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.stop_rounded),
                    tooltip: 'Stop generating',
                  )
                else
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
  const _ThinkingIndicator({this.searchingWeb = false, this.generatingImage = false});

  final bool searchingWeb;
  final bool generatingImage;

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
            widget.generatingImage
                ? 'Creating your image...'
                : (widget.searchingWeb ? 'Searching websites...' : 'Thinking...'),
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
    this.imageBytes,
  });

  final String text;
  final bool isUser;
  final bool isError;
  final Uint8List? imageBytes;
}
