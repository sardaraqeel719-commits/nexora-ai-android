import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/chat_service.dart';

class WritingAssistantScreen extends StatefulWidget {
  const WritingAssistantScreen({super.key});

  @override
  State<WritingAssistantScreen> createState() => _WritingAssistantScreenState();
}

class _WritingAssistantScreenState extends State<WritingAssistantScreen> {
  static const _tasks = <String>[
    'Improve writing',
    'Fix grammar',
    'Rewrite',
    'Make it shorter',
    'Expand with details',
    'Write an email',
    'Create a summary',
    'Create a title',
  ];
  static const _tones = <String>[
    'Professional',
    'Friendly',
    'Formal',
    'Simple',
    'Persuasive',
    'Academic',
    'Creative',
  ];

  final _input = TextEditingController();
  final _service = ChatService();
  String _task = _tasks.first;
  String _tone = _tones.first;
  String? _output;
  bool _working = false;

  @override
  void dispose() {
    _input.dispose();
    _service.close();
    super.dispose();
  }

  Future<void> _generate() async {
    final source = _input.text.trim();
    if (source.isEmpty || _working) return;
    if (source.length > 6500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please keep your text under 6,500 characters.')),
      );
      return;
    }
    setState(() {
      _working = true;
      _output = null;
    });
    try {
      final prompt = [
        'You are NEXZIN AI Writing Assistant.',
        'Task: $_task.',
        'Tone/style: $_tone.',
        'Follow the task accurately, preserve factual meaning, names and numbers.',
        'Return the finished writing first. Do not invent facts.',
        '',
        source,
      ].join('\n');
      final result = await _service.sendMessages([
        {'role': 'user', 'content': prompt},
      ]);
      if (!mounted) return;
      setState(() => _output = result.reply);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Writing Assistant')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Write clearly. Communicate confidently.',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Improve, rewrite, summarize, or create polished text with AI.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            value: _task,
            decoration: const InputDecoration(
              labelText: 'What would you like to do?',
              border: OutlineInputBorder(),
            ),
            items: _tasks.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: _working ? null : (v) {
              if (v != null) setState(() {
                _task = v;
                _output = null;
              });
            },
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _tone,
            decoration: const InputDecoration(
              labelText: 'Writing tone',
              border: OutlineInputBorder(),
            ),
            items: _tones.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: _working ? null : (v) {
              if (v != null) setState(() {
                _tone = v;
                _output = null;
              });
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _input,
            minLines: 6,
            maxLines: 10,
            maxLength: 6500,
            onChanged: (_) => setState(() => _output = null),
            decoration: const InputDecoration(
              hintText: 'Enter your text or describe what you want to write...',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _working ? null : _generate,
              icon: _working
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome),
              label: Text(_working ? 'Working...' : 'Generate'),
            ),
          ),
          if (_output != null) ...[
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF111D32),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Your result', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        tooltip: 'Copy result',
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _output!));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Copied to clipboard.')),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded),
                      ),
                    ],
                  ),
                  SelectableText(_output!, style: const TextStyle(fontSize: 15, height: 1.6)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
