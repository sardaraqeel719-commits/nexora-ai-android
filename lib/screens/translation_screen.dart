import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/chat_service.dart';

class TranslationScreen extends StatefulWidget {
  const TranslationScreen({super.key});

  @override
  State<TranslationScreen> createState() => _TranslationScreenState();
}

class _TranslationScreenState extends State<TranslationScreen> {
  static const _languages = <String>[
    'Auto-detect',
    'Arabic',
    'Bengali',
    'Chinese (Simplified)',
    'English',
    'French',
    'German',
    'Hindi',
    'Indonesian',
    'Japanese',
    'Persian',
    'Portuguese',
    'Punjabi',
    'Russian',
    'Spanish',
    'Turkish',
    'Urdu',
  ];

  final _sourceController = TextEditingController();
  final _service = ChatService();
  String _sourceLanguage = 'Auto-detect';
  String _targetLanguage = 'English';
  String? _translation;
  bool _translating = false;

  @override
  void dispose() {
    _sourceController.dispose();
    _service.close();
    super.dispose();
  }

  Future<void> _translate() async {
    final source = _sourceController.text.trim();
    if (source.isEmpty || _translating) return;
    if (source.length > 7000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please keep the text under 7,000 characters.')),
      );
      return;
    }
    setState(() {
      _translating = true;
      _translation = null;
    });
    try {
      final instruction = [
        'Translate the following text into $_targetLanguage.',
        if (_sourceLanguage != 'Auto-detect') 'The source language is $_sourceLanguage.',
        'Preserve the original meaning, tone, names, numbers, and formatting.',
        'Return only the translated text. Do not add explanations or quotation marks.',
        '',
        source,
      ].join('\n');
      final result = await _service.sendMessages([
        {'role': 'user', 'content': instruction},
      ]);
      if (!mounted) return;
      setState(() => _translation = result.reply);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  void _swapLanguages() {
    if (_sourceLanguage == 'Auto-detect') return;
    setState(() {
      final oldSource = _sourceLanguage;
      _sourceLanguage = _targetLanguage;
      _targetLanguage = oldSource;
      _translation = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI Translation')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Translate naturally with NEXORA AI',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Choose languages, enter your text, and get a translation.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            value: _sourceLanguage,
            decoration: const InputDecoration(
              labelText: 'Translate from',
              border: OutlineInputBorder(),
            ),
            items: _languages.map((language) => DropdownMenuItem(
              value: language,
              child: Text(language),
            )).toList(),
            onChanged: _translating ? null : (value) {
              if (value != null) setState(() {
                _sourceLanguage = value;
                _translation = null;
              });
            },
          ),
          Align(
            alignment: Alignment.center,
            child: IconButton(
              onPressed: _translating || _sourceLanguage == 'Auto-detect' ? null : _swapLanguages,
              tooltip: 'Swap languages',
              icon: const Icon(Icons.swap_vert_rounded),
            ),
          ),
          DropdownButtonFormField<String>(
            value: _targetLanguage,
            decoration: const InputDecoration(
              labelText: 'Translate to',
              border: OutlineInputBorder(),
            ),
            items: _languages.where((language) => language != 'Auto-detect')
                .map((language) => DropdownMenuItem(
                  value: language,
                  child: Text(language),
                )).toList(),
            onChanged: _translating ? null : (value) {
              if (value != null) setState(() {
                _targetLanguage = value;
                _translation = null;
              });
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _sourceController,
            minLines: 5,
            maxLines: 9,
            maxLength: 7000,
            onChanged: (_) => setState(() => _translation = null),
            decoration: const InputDecoration(
              hintText: 'Enter or paste text to translate...',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _translating ? null : _translate,
              icon: _translating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.translate_rounded),
              label: Text(_translating ? 'Translating...' : 'Translate'),
            ),
          ),
          if (_translation != null) ...[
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
                        child: Text(
                          'Translation',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy translation',
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _translation!));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Translation copied.')),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded),
                      ),
                    ],
                  ),
                  SelectableText(
                    _translation!,
                    style: const TextStyle(fontSize: 15, height: 1.6),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
