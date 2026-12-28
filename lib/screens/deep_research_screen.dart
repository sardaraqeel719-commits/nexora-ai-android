import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/chat_service.dart';

class DeepResearchScreen extends StatefulWidget {
  const DeepResearchScreen({super.key});

  @override
  State<DeepResearchScreen> createState() => _DeepResearchScreenState();
}

class _DeepResearchScreenState extends State<DeepResearchScreen> {
  final _controller = TextEditingController();
  final _service = ChatService();
  bool _isWorking = false;
  String _status = '';
  String? _report;
  List<Map<String, String>> _sources = [];

  @override
  void dispose() {
    _controller.dispose();
    _service.close();
    super.dispose();
  }

  Future<void> _research() async {
    final topic = _controller.text.trim();
    if (topic.length < 3 || _isWorking) return;
    setState(() {
      _isWorking = true;
      _status = 'Searching trusted public sources...';
      _report = null;
      _sources = [];
    });
    try {
      final queries = [
        topic,
        '$topic latest developments',
        '$topic evidence and challenges',
      ];
      final batches = await Future.wait(
        queries.map((query) => _service.searchWeb(query, maxResults: 4)),
      );
      final unique = <String, Map<String, String>>{};
      for (final batch in batches) {
        for (final item in batch) {
          unique.putIfAbsent(item['url']!, () => item);
        }
      }
      final sources = unique.values.take(6).toList(growable: false);
      if (sources.isEmpty) {
        throw Exception('No public sources were found. Please try a more specific topic.');
      }
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _status = 'Analyzing sources and preparing your report...';
      });

      final sourceText = sources.asMap().entries.map((entry) {
        final index = entry.key + 1;
        final source = entry.value;
        final title = source['title']!;
        final url = source['url']!;
        final snippet = source['snippet']!;
        return '[$index] ${title.length > 180 ? title.substring(0, 180) : title}\n'
            'URL: ${url.length > 350 ? url.substring(0, 350) : url}\n'
            'Excerpt: ${snippet.length > 500 ? snippet.substring(0, 500) : snippet}';
      }).join('\n\n');

      final result = await _service.sendMessages([
        {
          'role': 'user',
          'content': 'Prepare a clear, structured deep research report about: $topic\n\n'
              'Use only supplied search excerpts that directly relate to the exact research topic. '
              'Ignore unrelated results, including poetry, poets, lyrics, biographies, or celebrity pages, '
              'unless the topic explicitly asks about them. Never turn a non-poetry topic into a poem. '
              'Explain key findings, important context, recent developments where available, disagreements or gaps, '
              'and a concise conclusion. Do not invent facts or claim to have read full pages. '
              'Add inline source citations such as [1] and [2] only for supported claims. '
              'If sources are irrelevant or insufficient, say so plainly. Finish with a short limitations note.\n\n'
              'PUBLIC WEB SOURCES:\n$sourceText',
        }
      ]);
      if (!mounted) return;
      setState(() {
        _report = result.reply;
        _status = 'Research complete';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _openSource(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this source link.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Web Search & Deep Research')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Research a topic using multiple public-web searches, then build an AI report with source links.',
            style: TextStyle(color: Colors.white70, height: 1.45),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            minLines: 2,
            maxLines: 4,
            maxLength: 350,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _research(),
            decoration: InputDecoration(
              hintText: 'Enter a research topic...',
              filled: true,
              fillColor: const Color(0xFF14213A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _isWorking ? null : _research,
            icon: _isWorking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.travel_explore_rounded),
            label: Text(_isWorking ? 'Researching...' : 'Start Deep Research'),
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_status, style: const TextStyle(color: Color(0xFF9CB8E8))),
          ],
          if (_report != null) ...[
            const SizedBox(height: 22),
            const Text(
              'Research Report',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF14213A),
                borderRadius: BorderRadius.circular(16),
              ),
              child: MarkdownBody(
                data: _report!,
                selectable: true,
                styleSheet: MarkdownStyleSheet(
                  p: const TextStyle(color: Colors.white, height: 1.5),
                  h1: const TextStyle(color: Color(0xFF65D9FF), fontSize: 22, fontWeight: FontWeight.bold),
                  h2: const TextStyle(color: Color(0xFF83B9FF), fontSize: 19, fontWeight: FontWeight.bold),
                  h3: const TextStyle(color: Color(0xFFB6A0FF), fontSize: 17, fontWeight: FontWeight.bold),
                  strong: const TextStyle(color: Color(0xFF8FE6FF), fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
          if (_sources.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text(
              'Sources',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _sources.length; i++)
              Card(
                color: const Color(0xFF111D32),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFF263D78),
                    child: Text('${i + 1}'),
                  ),
                  title: Text(_sources[i]['title']!, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_sources[i]['url']!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openSource(_sources[i]['url']!),
                ),
              ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Research quality depends on the public search results available at the time. Verify important claims with original sources.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    );
  }
}
