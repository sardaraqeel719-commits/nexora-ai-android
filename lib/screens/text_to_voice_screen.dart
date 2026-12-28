import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TextToVoiceScreen extends StatefulWidget {
  const TextToVoiceScreen({super.key});

  @override
  State<TextToVoiceScreen> createState() => _TextToVoiceScreenState();
}

class _TextToVoiceScreenState extends State<TextToVoiceScreen> {
  static const MethodChannel _ttsChannel = MethodChannel('com.nexoraai.app/tts');
  final TextEditingController _controller = TextEditingController();
  bool _ready = false;
  bool _busy = false;
  bool _speaking = false;

  @override
  void initState() {
    super.initState();
    _initializeEngine();
  }

  Future<void> _initializeEngine() async {
    try {
      await _ttsChannel.invokeMethod<bool>('initialize');
      if (mounted) setState(() => _ready = true);
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Could not start the device voice engine.')),
        );
      }
    }
  }

  Future<void> _speak() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await _ttsChannel.invokeMethod<bool>('speak', {'text': text});
      if (mounted) setState(() => _speaking = true);
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Could not read this text aloud.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    try {
      await _ttsChannel.invokeMethod<bool>('stop');
    } catch (_) {
      // The native engine may already be stopped.
    }
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _saveAudio() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    if (text.length > 3500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('For audio-file export, please use up to 3,500 characters at a time. Playback supports longer text.')),
      );
      return;
    }

    setState(() => _busy = true);
    String? generatedPath;
    try {
      generatedPath = await _ttsChannel.invokeMethod<String>(
        'synthesizeToFile',
        {'text': text},
      );
      if (generatedPath == null || generatedPath.isEmpty) {
        throw Exception('The device did not create an audio file.');
      }
      final audioBytes = await File(generatedPath).readAsBytes();
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save generated voice audio',
        fileName: 'nexora-voice.wav',
        type: FileType.custom,
        allowedExtensions: const ['wav'],
        bytes: audioBytes,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(savedPath == null ? 'Audio export cancelled.' : 'Audio file saved successfully.'),
        ),
      );
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message ?? 'Could not create the audio file.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (generatedPath != null) {
        try {
          await File(generatedPath).delete();
        } catch (_) {
          // Cache cleanup is best-effort.
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteText() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (pasted == null || pasted.isEmpty || !mounted) return;
    setState(() {
      _controller
        ..text = pasted
        ..selection = TextSelection.collapsed(offset: pasted.length);
    });
  }

  @override
  void dispose() {
    _ttsChannel.invokeMethod<void>('stop');
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1425),
      appBar: AppBar(
        title: const Text('Text to Voice'),
        backgroundColor: const Color(0xFF101D34),
        actions: [
          IconButton(
            tooltip: 'Paste text',
            onPressed: _pasteText,
            icon: const Icon(Icons.content_paste_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Convert any written text into spoken audio',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Urdu and English voice selection is detected from the text when supported by your Android speech engine. Voice data may need to be installed in Android settings.',
                style: TextStyle(color: Colors.white70, height: 1.45),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: TextField(
                  controller: _controller,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  onChanged: (_) => setState(() {}),
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(color: Colors.white, height: 1.5),
                  decoration: InputDecoration(
                    hintText: 'Write or paste your text here...',
                    hintStyle: const TextStyle(color: Colors.white54),
                    filled: true,
                    fillColor: const Color(0xFF14213A),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: Color(0xFF354B80)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: Color(0xFF354B80)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: Color(0xFF829EFF)),
                    ),
                    contentPadding: const EdgeInsets.all(16),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${_controller.text.length} characters',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: !_ready || _busy || _controller.text.trim().isEmpty
                          ? null
                          : (_speaking ? _stop : _speak),
                      icon: Icon(_speaking ? Icons.stop_rounded : Icons.volume_up_rounded),
                      label: Text(_speaking ? 'Stop' : 'Listen'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: !_ready || _busy || _controller.text.trim().isEmpty
                          ? null
                          : _saveAudio,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('Save audio'),
                    ),
                  ),
                ],
              ),
              if (_busy || !_ready)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}
