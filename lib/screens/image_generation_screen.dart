import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';


class ImageGenerationScreen extends StatefulWidget {
  const ImageGenerationScreen({super.key});

  @override
  State<ImageGenerationScreen> createState() => _ImageGenerationScreenState();
}

class _ImageGenerationScreenState extends State<ImageGenerationScreen> {
  static const String _apiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static const MethodChannel _galleryChannel = MethodChannel('com.nexoraai.app/gallery');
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

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _imageBytes = null;
      _imageUrl = null;
    });

    try {
      if (_apiBaseUrl.isEmpty) {
        throw Exception('The secure image server is not configured in this app build.');
      }
      final accessToken =
          await _secureStorage.read(key: 'nexora_access_token');
      if (accessToken == null || accessToken.isEmpty) {
        throw Exception('Please sign in again to use free image generation.');
      }
      final response = await http.post(
        Uri.parse('${_apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/images/generate'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
        body: jsonEncode({'prompt': prompt}),
      ).timeout(const Duration(seconds: 100));

      if (response.statusCode != 200) {
        String detail = 'The free image service could not complete the request.';
        try {
          final data = jsonDecode(response.body);
          if (data is Map && data['detail'] is String) {
            detail = data['detail'] as String;
          }
        } catch (_) {}
        if (response.statusCode == 429) _startRetryCountdown(30);
        if (response.statusCode == 404 || detail.toLowerCase() == 'not found') {
          detail = 'The image service update is not active on the server yet. Please try again after the backend update.';
        }
        throw Exception(detail);
      }

      final data = jsonDecode(response.body);
      final encodedImage = data is Map ? data['image_base64'] : null;
      if (encodedImage is! String || encodedImage.isEmpty) {
        throw Exception('The image service returned an invalid image.');
      }
      final bytes = base64Decode(encodedImage);
      final isJpeg = bytes.length >= 3 &&
          bytes[0] == 0xFF &&
          bytes[1] == 0xD8 &&
          bytes[2] == 0xFF;
      final mimeType = isJpeg ? 'image/jpeg' : 'image/png';
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _imageUrl = 'data:$mimeType;base64,$encodedImage';
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _downloadImage() async {
    final bytes = _imageBytes;
    if (bytes == null) return;
    final isJpeg = bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;
    final extension = isJpeg ? 'jpg' : 'png';
    final mimeType = isJpeg ? 'image/jpeg' : 'image/png';
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Downloading image to Gallery...')),
    );
    try {
      await _galleryChannel.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'mimeType': mimeType,
        'fileName': 'NEXORA_AI_${DateTime.now().millisecondsSinceEpoch}.$extension',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Image saved to Gallery / Pictures/NEXORA AI.')),
      );
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Could not save the image to Gallery.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the image to Gallery. Please try again.')),
        );
      }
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
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF14213A),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FLUX.2 Klein 9B',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 6),
                Text(
                  'High-quality AI image generation • 1024 × 1024 resolution • Free daily usage limit.',
                  style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.4),
                ),
              ],
            ),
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
          Text(
            'Free FLUX.2 Klein 9B image generation • 1024 × 1024 images • Daily free allowance applies.',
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
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _downloadImage,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Download Image'),
              ),
            ),
            const SizedBox(height: 8),
            if (_imageUrl != null)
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
