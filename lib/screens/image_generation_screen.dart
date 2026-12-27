import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class ImageGenerationScreen extends StatefulWidget {
  const ImageGenerationScreen({super.key});

  @override
  State<ImageGenerationScreen> createState() => _ImageGenerationScreenState();
}

class _ImageGenerationScreenState extends State<ImageGenerationScreen> {
  final _controller = TextEditingController();
  String? _imageUrl;
  bool _isLoading = false;
  int _generationSeed = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _generate() {
    final prompt = _controller.text.trim();
    if (prompt.length < 3 || _isLoading) return;
    final seed = DateTime.now().millisecondsSinceEpoch;
    final encodedPrompt = Uri.encodeComponent(prompt);
    setState(() {
      _isLoading = true;
      _generationSeed = seed;
      _imageUrl =
          'https://image.pollinations.ai/prompt/$encodedPrompt?width=768&height=768&seed=$seed';
    });
  }

  Future<void> _openImage() async {
    final url = _imageUrl;
    if (url == null) return;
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
    if (url == null) return;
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
            onPressed: _isLoading ? null : _generate,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Generate Image'),
          ),
          const SizedBox(height: 10),
          const Text(
            'Free image generation • Up to 768px • Public service limit: one image every 45 seconds per IP.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
          const Text(
            'Your prompt is sent to the image-generation service. Do not include private or sensitive information.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
          if (_imageUrl != null) ...[
            const SizedBox(height: 22),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 1,
                child: Image.network(
                  _imageUrl!,
                  key: ValueKey(_generationSeed),
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) {
                      if (_isLoading) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _isLoading) {
                            setState(() => _isLoading = false);
                          }
                        });
                      }
                      return child;
                    }
                    return Container(
                      color: const Color(0xFF14213A),
                      alignment: Alignment.center,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            progress.expectedTotalBytes == null
                                ? 'Creating your image...'
                                : 'Loading image...',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) {
                    if (_isLoading) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _isLoading) {
                          setState(() => _isLoading = false);
                        }
                      });
                    }
                    return Container(
                      color: const Color(0xFF14213A),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(20),
                      child: const Text(
                        'Image generation is temporarily unavailable. Please wait before trying again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70),
                      ),
                    );
                  },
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
