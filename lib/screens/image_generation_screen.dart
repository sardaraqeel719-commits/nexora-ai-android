import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class ImageGenerationScreen extends StatefulWidget {
  const ImageGenerationScreen({super.key});

  @override
  State<ImageGenerationScreen> createState() => _ImageGenerationScreenState();
}

class _ImageGenerationScreenState extends State<ImageGenerationScreen> {
  final _controller = TextEditingController();
  Uint8List? _imageBytes;
  String? _imageUrl;
  String? _errorMessage;
  bool _isLoading = false;
  int _retrySeconds = 0;
  Timer? _retryTimer;

  @override
  void dispose() {
    _retryTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startRetryCountdown(int seconds) {
    _retryTimer?.cancel();
    if (seconds <= 0) return;
    setState(() => _retrySeconds = seconds);
    _retryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_retrySeconds <= 1) {
        timer.cancel();
        setState(() => _retrySeconds = 0);
      } else {
        setState(() => _retrySeconds--);
      }
    });
  }

  Future<void> _generate() async {
    final prompt = _controller.text.trim();
    if (prompt.length < 3 || _isLoading || _retrySeconds > 0) return;

    // Use the documented no-key Classic endpoint. The old implementation
    // added an undocumented seed parameter and hid all HTTP failure details.
    final encodedPrompt = Uri.encodeComponent(prompt);
    final url =
        'https://image.pollinations.ai/prompt/$encodedPrompt?width=768&height=768';

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _imageBytes = null;
      _imageUrl = url;
    });

    try {
      final response = await http
          .get(Uri.parse(url), headers: const {'Accept': 'image/*'})
          .timeout(const Duration(seconds: 120));

      final contentType = response.headers['content-type'] ?? '';
      if (response.statusCode == 200 && contentType.startsWith('image/')) {
        if (!mounted) return;
        setState(() {
          _imageBytes = response.bodyBytes;
          _isLoading = false;
          _errorMessage = null;
        });
        return;
      }

      var serviceMessage = '';
      if (contentType.contains('application/json') ||
          contentType.contains('text/plain')) {
        final body = response.body;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map) {
            serviceMessage = (decoded['message'] ?? decoded['error'] ?? '')
                .toString();
          } else {
            serviceMessage = body;
          }
        } catch (_) {
          serviceMessage = body;
        }
      }

      final retryHeader = response.headers['retry-after'];
      final retryValue = retryHeader == null ? null : int.tryParse(retryHeader);
      if (response.statusCode == 402 ||
          response.statusCode == 429 ||
          serviceMessage.toLowerCase().contains('free_limit')) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMessage =
                'Free image limit reached. Please wait before generating another image.';
          });
          _startRetryCountdown(retryValue ?? 45);
        }
      } else if (response.statusCode == 502 ||
          response.statusCode == 503 ||
          response.statusCode == 504) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMessage =
                'The free image server is busy right now. Please try again shortly.';
          });
          _startRetryCountdown(retryValue ?? 15);
        }
      } else {
        throw Exception(
          'Image service returned HTTP ${response.statusCode}'
          '${serviceMessage.isEmpty ? '' : ': $serviceMessage'}',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = error is TimeoutException
            ? 'Image generation timed out. Please try again.'
            : 'Could not generate the image. Please check your internet connection and try again.';
      });
    }
  }

  Future<void> _openImage() async {
    final url = _imageUrl;
    if (url == null || _imageBytes == null) return;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the generated image.')),
        );
      }
    }
  }

  Future<void> _copyImageLink() async {
    final url = _imageUrl;
    if (url == null || _imageBytes == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Image link copied.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI Image Generator')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Describe the image you want to create. Be specific about the subject, setting, lighting, and style.',
            style: TextStyle(color: Colors.white70, height: 1.45),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            minLines: 3,
            maxLines: 5,
            maxLength: 500,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _generate(),
            decoration: InputDecoration(
              hintText: 'A futuristic city at sunset, cinematic lighting...',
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
            onPressed:
                _isLoading || _retrySeconds > 0 ? null : _generate,
            icon: const Icon(Icons.auto_awesome),
            label: Text(
              _isLoading
                  ? 'Generating...'
                  : _retrySeconds > 0
                      ? 'Try again in ${_retrySeconds}s'
                      : 'Generate Image',
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Free image generation • Up to 768px • One image every 45 seconds per IP.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
          const Text(
            'Your prompt is sent to the image-generation service. Do not include private or sensitive information.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
          if (_isLoading) ...[
            const SizedBox(height: 22),
            Container(
              height: 240,
              decoration: BoxDecoration(
                color: const Color(0xFF14213A),
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    'Creating your image...',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF14213A),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
            ),
          ],
          if (_imageBytes != null) ...[
            const SizedBox(height: 22),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 1,
                child: Image.memory(
                  _imageBytes!,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _copyImageLink,
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy Image Link'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _openImage,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open Image'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
