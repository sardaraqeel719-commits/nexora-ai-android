import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class AuthService {
  AuthService({
    http.Client? client,
    FlutterSecureStorage? storage,
    FirebaseAuth? firebaseAuth,
  })  : _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage(
          aOptions: AndroidOptions(migrateWithBackup: true),
        ),
        _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance {
    _messagingTokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen(
      (token) async {
        try {
          await _registerDeviceTokenValue(token);
          debugPrint('NEXZIN FCM: refreshed device token registered.');
        } catch (error) {
          debugPrint('NEXZIN FCM: refreshed token registration failed: $error');
        }
      },
      onError: (Object error) {
        debugPrint('NEXZIN FCM: token refresh stream error: $error');
      },
    );
  }

  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _tokenKey = 'nexora_access_token';
  final http.Client _client;
  final FlutterSecureStorage _storage;
  final FirebaseAuth _firebaseAuth;
  StreamSubscription<String>? _messagingTokenSubscription;

  Future<Map<String, dynamic>> register(String email, String password, {String? displayName}) async {
    try {
      final credential = await _firebaseAuth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user;
      final name = displayName?.trim();
      if (user != null && name != null && name.isNotEmpty) {
        await user.updateDisplayName(name);
      }
      await user?.sendEmailVerification();
      return {'status': 'verification_sent'};
    } on FirebaseAuthException catch (error) {
      throw Exception(_friendlyAuthError(error));
    }
  }

  Future<Map<String, dynamic>> login(String email, String password) async {
    try {
      final credential = await _firebaseAuth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user;
      if (user == null) throw Exception('Unable to sign in to this account.');
      await user.reload();
      if (_firebaseAuth.currentUser?.emailVerified != true) {
        throw Exception('Please verify your email before signing in. Check your inbox.');
      }
      final session = await _exchangeFirebaseSession();
      await _registerDeviceToken();
      return session;
    } on FirebaseAuthException catch (error) {
      throw Exception(_friendlyAuthError(error));
    }
  }

  Future<void> verifyEmail() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      throw Exception('Please sign in again, then verify your email.');
    }
    await user.reload();
    if (_firebaseAuth.currentUser?.emailVerified != true) {
      throw Exception('Email is not verified yet. Open the verification link in your inbox first.');
    }
    await _exchangeFirebaseSession();
    await _registerDeviceToken();
  }

  Future<void> resendVerification(String email) async {
    try {
      var user = _firebaseAuth.currentUser;
      if (user == null) {
        throw Exception('Please sign in again to resend verification.');
      }
      if (user.email?.toLowerCase() != email.trim().toLowerCase()) {
        throw Exception('The signed-in email does not match this account.');
      }
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (error) {
      throw Exception(_friendlyAuthError(error));
    }
  }

  Future<void> requestPasswordReset(String email) async {
    try {
      await _firebaseAuth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (error) {
      throw Exception(_friendlyAuthError(error));
    }
  }


  Future<Map<String, dynamic>> _exchangeFirebaseSession() async {
    if (_baseUrl.isEmpty) {
      throw Exception('Account server is not configured yet.');
    }
    final user = _firebaseAuth.currentUser;
    if (user == null || user.emailVerified != true) {
      throw Exception('Please verify your email before continuing.');
    }
    final idToken = await user.getIdToken(true);
    if (idToken == null || idToken.isEmpty) {
      throw Exception('Firebase could not provide a sign-in token.');
    }
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/v1/auth/firebase-session'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'id_token': idToken}),
        )
        .timeout(const Duration(seconds: 20));
    final data = _decode(response);
    final token = data['access_token'];
    if (token is! String || token.isEmpty) {
      throw Exception('The account server returned an invalid session.');
    }
    await _storage.write(key: _tokenKey, value: token);
    return data;
  }


  Future<Map<String, dynamic>> signInWithGoogle() async {
    try {
      final googleUser = await GoogleSignIn().signIn();
      if (googleUser == null) {
        throw Exception('Google sign-in was cancelled.');
      }
      final googleAuth = await googleUser.authentication;
      if (googleAuth.idToken == null || googleAuth.idToken!.isEmpty) {
        throw Exception('Google did not provide a valid sign-in token.');
      }
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      await _firebaseAuth.signInWithCredential(credential);
      final session = await _exchangeFirebaseSession();
      await _registerDeviceToken();
      return session;
    } on FirebaseAuthException catch (error) {
      throw Exception(_friendlyAuthError(error));
    }
  }

  Future<void> _registerDeviceToken() async {
    if (_baseUrl.isEmpty) {
      debugPrint('NEXZIN FCM: API_BASE_URL is empty; cannot register device.');
      return;
    }
    try {
      await FirebaseMessaging.instance.setAutoInitEnabled(true);
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true, badge: true, sound: true,
      );
      debugPrint('NEXZIN FCM: permission status=${settings.authorizationStatus}.');
      for (var attempt = 0; attempt < 6; attempt++) {
        try {
          final deviceToken = await FirebaseMessaging.instance.getToken();
          if (deviceToken != null && deviceToken.isNotEmpty) {
            debugPrint('NEXZIN FCM: token acquired; registering with backend.');
            await _registerDeviceTokenValue(deviceToken);
            debugPrint('NEXZIN FCM: backend confirmed device registration.');
            return;
          }
          debugPrint('NEXZIN FCM: token unavailable on attempt ${attempt + 1}/6.');
        } catch (error) {
          debugPrint('NEXZIN FCM: attempt ${attempt + 1}/6 failed: $error');
        }
        if (attempt < 5) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
        }
      }
      debugPrint('NEXZIN FCM: device registration exhausted all retries.');
    } catch (error) {
      debugPrint('NEXZIN FCM: could not initialize messaging: $error');
    }
  }


  Future<void> _registerDeviceTokenValue(String deviceToken) async {
    if (_baseUrl.isEmpty || deviceToken.isEmpty) return;
    final accessToken = await _storage.read(key: _tokenKey);
    if (accessToken == null || accessToken.isEmpty) return;
    final response = await _client.post(
      Uri.parse('$_baseUrl/v1/devices/token'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $accessToken',
      },
      body: jsonEncode({'token': deviceToken}),
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Device registration HTTP ${response.statusCode}: ${response.body}');
    }
    debugPrint('NEXZIN FCM: /v1/devices/token returned ${response.statusCode}.');
  }

  Future<List<Map<String, dynamic>>> getAdminUsers() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) throw Exception('Please sign in again.');
    final response = await _client.get(
      Uri.parse('$_baseUrl/v1/admin/users'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 20));
    final data = _decode(response);
    final users = data['users'];
    if (users is! List) return [];
    return users.whereType<Map<String, dynamic>>().toList();
  }

  Future<Map<String, dynamic>> sendAdminNotification({
    required String title,
    required String body,
  }) async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) throw Exception('Please sign in again.');
    final response = await _client.post(
      Uri.parse('$_baseUrl/v1/admin/notifications'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'title': title, 'body': body}),
    ).timeout(const Duration(seconds: 30));
    return _decode(response);
  }

  Future<Map<String, dynamic>> getAdminFeedback() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) throw Exception('Please sign in again.');
    final response = await _client.get(
      Uri.parse('$_baseUrl/v1/admin/feedback'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 20));
    return _decode(response);
  }

  Future<Map<String, dynamic>> sendUserAdminNotification({
    required int userId,
    required String title,
    required String body,
  }) async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) throw Exception('Please sign in again.');
    final response = await _client.post(
      Uri.parse('$_baseUrl/v1/admin/users/$userId/notifications'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'title': title, 'body': body}),
    ).timeout(const Duration(seconds: 30));
    return _decode(response);
  }

  Future<Map<String, dynamic>> getSubscription() async {
    if (_baseUrl.isEmpty) throw Exception('Account server is not configured yet.');
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) throw Exception('Please sign in to view your plan.');
    final response = await _client.get(
      Uri.parse('$_baseUrl/v1/subscription'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 20));
    return _decode(response);
  }

  Future<Map<String, dynamic>?> currentUser() async {
    final firebaseUser = _firebaseAuth.currentUser;
    if (firebaseUser == null) {
      await _storage.delete(key: _tokenKey);
      return null;
    }
    await firebaseUser.reload();
    final refreshedUser = _firebaseAuth.currentUser;
    if (refreshedUser == null || !refreshedUser.emailVerified) {
      await _storage.delete(key: _tokenKey);
      return null;
    }
    if (_baseUrl.isEmpty) return null;
    try {
      final session = await _exchangeFirebaseSession();
      await _registerDeviceToken();
      final token = session['access_token'] as String;
      final response = await _client.get(
        Uri.parse('$_baseUrl/v1/auth/me'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      return _decode(response);
    } catch (_) {
      await _storage.delete(key: _tokenKey);
      rethrow;
    }
  }

  Future<void> signOut() async {
    await _storage.delete(key: _tokenKey);
    await GoogleSignIn().signOut();
    await _firebaseAuth.signOut();
  }

  String _friendlyAuthError(FirebaseAuthException error) {
    switch (error.code) {
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'invalid-email':
        return 'Enter a valid email address.';
      case 'weak-password':
        return 'Choose a stronger password with at least 10 characters.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Email or password is incorrect.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network connection failed. Check your internet and try again.';
      default:
        return error.message ?? 'Authentication failed. Please try again.';
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    Map<String, dynamic> data = {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) data = decoded;
    } catch (_) {
      throw Exception('Unable to read the account server response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = data['detail'];
      throw Exception(detail is String ? detail : 'Account request failed.');
    }
    return data;
  }

  void close() {
    _messagingTokenSubscription?.cancel();
    _client.close();
  }
}
