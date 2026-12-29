import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

/// Pollinations BYOP OAuth client for Android.
///
/// The publishable App Key is supplied at build time. It is not a secret.
/// User-issued secret keys are stored only in Android secure storage.
class PollinationsAuthService {
  PollinationsAuthService({
    FlutterSecureStorage? storage,
    http.Client? client,
  })  : _storage = storage ?? const FlutterSecureStorage(
          aOptions: AndroidOptions(migrateWithBackup: true),
        ),
        _client = client ?? http.Client();

  static const String appKey =
      String.fromEnvironment('POLLINATIONS_APP_KEY');
  static const String _tokenStorageKey = 'pollinations_user_access_token';
  static const String _expiryStorageKey = 'pollinations_user_token_expiry';
  static const String _tokenEndpoint =
      'https://enter.pollinations.ai/api/oauth/token';

  final FlutterSecureStorage _storage;
  final http.Client _client;

  bool get isConfigured => appKey.startsWith('pk_');

  Future<String?> get validAccessToken async {
    final token = await _storage.read(key: _tokenStorageKey);
    final expiryText = await _storage.read(key: _expiryStorageKey);
    final expiry = int.tryParse(expiryText ?? '');
    if (token == null || token.isEmpty || expiry == null) return null;

    // Pollinations does not issue refresh tokens. Expired or unverifiable keys
    // are never used; generation safely falls back to the no-key free route.
    if (DateTime.now().millisecondsSinceEpoch >= expiry) {
      await disconnect();
      return null;
    }

    try {
      final response = await _client
          .get(
            Uri.https('gen.pollinations.ai', '/account/key'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) return null;
      final info = jsonDecode(response.body);
      if (info is Map &&
          info['valid'] == true &&
          info['questPollenOnly'] == true) {
        return token;
      }
      await disconnect();
      return null;
    } catch (_) {
      // Fail closed when the account key cannot be verified.
      return null;
    }
  }

  Future<void> connect() async {
    if (!isConfigured) {
      throw StateError(
        'Pollinations App Key is not configured in this build.',
      );
    }

    final verifier = _randomUrlSafe(48);
    final state = _randomUrlSafe(32);
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');

    // Pollinations accepts a variable port for registered localhost callbacks.
    // Listen only on the Android device loopback interface.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = Uri(
      scheme: 'http',
      host: 'localhost',
      port: server.port,
      path: '/callback',
    );

    final authUri = Uri.https(
      'enter.pollinations.ai',
      '/authorize',
      <String, String>{
        'response_type': 'code',
        'client_id': appKey,
        'redirect_uri': redirectUri.toString(),
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'models': 'image',
        'budget': '0.25',
        'expiry': '7',
      },
    );

    final callback = Completer<Uri>();
    final subscription = server.listen((request) async {
      if (request.uri.path != '/callback') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!doctype html><html><head><meta name="viewport" '
        'content="width=device-width, initial-scale=1"></head>'
        '<body style="font-family:sans-serif;text-align:center;padding:32px">'
        '<h3>NEXZIN AI</h3><p>You can return to the app now.</p>'
        '</body></html>',
      );
      await request.response.close();

      if (!callback.isCompleted) callback.complete(request.uri);
    });

    try {
      final launched = await launchUrl(
        authUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw StateError('Could not open the Pollinations authorization page.');
      }

      final callbackUri = await callback.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () => throw TimeoutException(
          'Authorization timed out. Please try connecting again.',
        ),
      );

      final returnedState = callbackUri.queryParameters['state'];
      final oauthError = callbackUri.queryParameters['error'];
      if (oauthError != null) {
        throw StateError(
          callbackUri.queryParameters['error_description'] ??
              'Pollinations authorization was cancelled.',
        );
      }
      if (returnedState != state) {
        throw StateError('OAuth state validation failed. Please retry.');
      }

      final code = callbackUri.queryParameters['code'];
      if (code == null || code.isEmpty) {
        throw StateError('Pollinations did not return an authorization code.');
      }

      final response = await _client
          .post(
            Uri.parse(_tokenEndpoint),
            headers: const {
              'Content-Type': 'application/x-www-form-urlencoded',
              'Accept': 'application/json',
            },
            body: {
              'grant_type': 'authorization_code',
              'code': code,
              'client_id': appKey,
              'redirect_uri': redirectUri.toString(),
              'code_verifier': verifier,
            },
          )
          .timeout(const Duration(seconds: 30));

      Map<String, dynamic> payload = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) payload = decoded;
      } catch (_) {
        // A non-JSON response is handled by the status check below.
      }

      if (response.statusCode != HttpStatus.ok) {
        final detail = (payload['error_description'] ??
                payload['error'] ??
                'HTTP ${response.statusCode}')
            .toString();
        throw StateError('Pollinations token exchange failed: $detail');
      }

      final accessToken = payload['access_token']?.toString();
      if (accessToken == null || !accessToken.startsWith('sk_')) {
        throw StateError('Pollinations returned an invalid user access token.');
      }

      // Fail closed: never keep or use a key unless Pollinations confirms it
      // can spend Quest Pollen only. A small budget is not a hard billing cap.
      final keyInfoResponse = await _client
          .get(
            Uri.https('gen.pollinations.ai', '/account/key'),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 20));
      if (keyInfoResponse.statusCode != HttpStatus.ok) {
        throw StateError(
          'Could not verify Quest-only permission. The key was not saved; '
          'please revoke it in Pollinations and try again.',
        );
      }
      final keyInfo = jsonDecode(keyInfoResponse.body);
      if (keyInfo is! Map || keyInfo['questPollenOnly'] != true) {
        throw StateError(
          'Pollinations did not confirm Quest-only access. The key was not '
          'saved or used, to protect your paid balance. Revoke this key in '
          'Pollinations and reconnect only if Quest-only access is available.',
        );
      }

      final expiresIn = int.tryParse(payload['expires_in']?.toString() ?? '') ??
          const Duration(days: 7).inSeconds;
      final expiry = DateTime.now()
          .add(Duration(seconds: expiresIn))
          .millisecondsSinceEpoch;

      await _storage.write(key: _tokenStorageKey, value: accessToken);
      await _storage.write(
        key: _expiryStorageKey,
        value: expiry.toString(),
      );
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  Future<void> disconnect() async {
    await _storage.delete(key: _tokenStorageKey);
    await _storage.delete(key: _expiryStorageKey);
  }

  void close() {
    _client.close();
  }

  String _randomUrlSafe(int byteCount) {
    final random = Random.secure();
    final bytes = List<int>.generate(byteCount, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}
