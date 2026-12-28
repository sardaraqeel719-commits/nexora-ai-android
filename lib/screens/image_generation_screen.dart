import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../services/pollinations_auth_service.dart';

class ImageGenerationScreen extends StatefulWidget {
  const ImageGenerationScreen({super.key});

  @override
  State<ImageGenerationScreen> createState() => _ImageGenerationScreenState();
}

class _ImageGenerationScreenState extends State<ImageGenerationScreen> {
  static const String _apiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  final _controller = TextEditingController();
  final _pollinationsAuth = PollinationsAuthService();
  bool _isConnectingPollinations = false;
  bool _isPollinationsConnected = false;
  Uint8List? _imageBytes;
  String? _imageUrl;
  String? _errorMessage;
  bool _isLoading = false;
  int _retrySeconds = 0;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _restorePollinationsConnection();
  }

  Future<void> _restorePollinationsConnection() async {
    try {
      final token = await _pollinationsAuth.validAccessToken;
      if (mounted) setState(() => _isPollinationsConnected = token != null);
    } catch (_) {
      if (mounted) setState(() => _isPollinationsConnected = false);
    }
  }

  Future<void> _connectPollinations() async {
    if (!_pollinationsAuth.isConfigured || _isConnectingPollinations) return;
    setState(() => _isConnectingPollinations = true);
    try {
      await _pollinationsAuth.connect();
      if (mounted) {
        setState(() {
          _isPollinationsConnected = true;
          _errorMessage = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pollinations connected securely.')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isConnectingPollinations = false);
    }
  }

  Future<void> _disconnectPollinations() async {
    await _pollinationsAuth.disconnect();
    if (mounted) {
      setState(() => _isPollinationsConnected = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pollinations disconnected.')),
      );
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _pollinationsAuth.close();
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
      // An explicitly connected Pollinations account remains an optional
      // Quest-only route. The default route is the server-side free FLUX model.
      final pollinationsToken = await _pollinationsAuth.validAccessToken;
      if (mounted) {
        setState(() => _isPollinationsConnected = pollinationsToken != null);
      }

      if (pollinationsToken != null) {
        final encodedPrompt = Uri.encodeComponent(prompt);
        final url =
            'https://gen.pollinations.ai/image/$encodedPrompt?model=tongyi-mai/z-image-turbo&width=768&height=768';
        final response = await http.get(
          Uri.parse(url),
          headers: {
            'Accept': 'image/*',
            'Authorization': 'Bearer $pollinationsToken',
          },
        ).timeout(const Duration(seconds: 120));
        final contentType = response.headers['content-type'] ?? '';
        if (response.statusCode == 200 && contentType.startsWith('image/')) {
          if (!mounted) return;
          setState(() {
            _imageBytes = response.bodyBytes;
            _imageUrl = url;
            _isLoading = false;
          });
          return;
        }
        if (response.statusCode == 429) {
          _startRetryCountdown(
            int.tryParse(response.headers['retry-after'] ?? '') ?? 15,
          );
          throw Exception('Pollinations is temporarily rate-limited. Please try later.');
        }
        if (response.statusCode == 402 || response.statusCode == 403) {
          throw Exception(
            'Pollinations rejected this Quest-only request. Disconnect Pollinations to use the free FLUX generator.',
          );
        }
        throw Exception('Pollinations image generation failed (HTTP ${response.statusCode}).');
      }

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
      ).timeout(const Duration(seconds: 75));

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
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _imageUrl = 'data:image/png;base64,$encodedImage';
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Pollinations account',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_isPollinationsConnected)
                      const Icon(
                      Icons.verified_rounded,
                      color: Colors.greenAccent,
                      size: 19,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _isPollinationsConnected
                      ? 'Connected with verified Quest-only access. Image requests cannot use your paid balance. If Quest credits run out, generation stops.'
                      : 'Optional: connect Pollinations for Quest-funded image generation. Select Quest-only access on the approval screen. The app rejects the connection unless Quest-only access is verified; paid balance is not allowed. The free FLUX generator remains available without connecting.',
                  style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: 10),
                if (_isPollinationsConnected)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _disconnectPollinations,
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: const Text('Disconnect'),
                    ),
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed:
                          _isConnectingPollinations || !_pollinationsAuth.isConfigured
                              ? null
                              : _connectPollinations,
                      icon: _isConnectingPollinations
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.link_rounded),
                      label: Text(
                        _isConnectingPollinations
                            ? 'Connecting...'
                            : _pollinationsAuth.isConfigured
                                ? 'Connect Pollinations'
                                : 'Pollinations setup pending',
                      ),
                    ),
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
            _isPollinationsConnected
                ? 'Quest-only image generation • Uses available Quest credits; paid balance is blocked.'
                : 'Free high-quality FLUX.2 image generation • 1024 × 1024 images • Free daily allowance applies.',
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
