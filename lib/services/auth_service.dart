import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class AuthService {
  AuthService({http.Client? client, FlutterSecureStorage? storage})
      : _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  static const String _baseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _tokenKey = 'nexora_access_token';
  final http.Client _client;
  final FlutterSecureStorage _storage;

  Future<Map<String, dynamic>> register(String email, String password) =>
      _authenticate('/v1/auth/register', email, password);

  Future<Map<String, dynamic>> login(String email, String password) =>
      _authenticate('/v1/auth/login', email, password);

  Future<void> requestPasswordReset(String email) async {
    await _postAction('/v1/auth/forgot-password', {'email': email.trim()});
  }

  Future<void> resetPassword(String token, String newPassword) async {
    await _postAction('/v1/auth/reset-password', {
      'token': token.trim(),
      'new_password': newPassword,
    });
  }

  Future<void> resendVerification(String email) async {
    await _postAction('/v1/auth/resend-verification', {'email': email.trim()});
  }

  Future<Map<String, dynamic>> verifyEmail(String token) async {
    final data = await _postAction('/v1/auth/verify-email', {
      'token': token.trim(),
    });
    final accessToken = data['access_token'];
    if (accessToken is! String || accessToken.isEmpty) {
      throw Exception('The server returned an invalid session.');
    }
    await _storage.write(key: _tokenKey, value: accessToken);
    return data;
  }

  Future<Map<String, dynamic>> _postAction(
    String path,
    Map<String, String> body,
  ) async {
    if (_baseUrl.isEmpty) {
      throw Exception('Account server is not configured yet.');
    }
    final response = await _client
        .post(
          Uri.parse('$_baseUrl$path'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _decode(response);
  }

  Future<Map<String, dynamic>> _authenticate(
    String path,
    String email,
    String password,
  ) async {
    if (_baseUrl.isEmpty) {
      throw Exception('Account server is not configured yet.');
    }
    final response = await _client
        .post(
          Uri.parse('$_baseUrl$path'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email.trim(), 'password': password}),
        )
        .timeout(const Duration(seconds: 20));
    final data = _decode(response);
    if (path == '/v1/auth/register') return data;
    final token = data['access_token'];
    if (token is! String || token.isEmpty) {
      throw Exception('The account server returned an invalid session.');
    }
    await _storage.write(key: _tokenKey, value: token);
    return data;
  }

  Future<Map<String, dynamic>> getSubscription() async {
    if (_baseUrl.isEmpty) {
      throw Exception('Account server is not configured yet.');
    }
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) {
      throw Exception('Please sign in to view your plan.');
    }
    final response = await _client.get(
      Uri.parse('$_baseUrl/v1/subscription'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 20));
    return _decode(response);
  }

  Future<Map<String, dynamic>?> currentUser() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) return null;
    if (_baseUrl.isEmpty) return null;
    final response = await _client
        .get(
          Uri.parse('$_baseUrl/v1/auth/me'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 401) {
      await signOut();
      return null;
    }
    return _decode(response);
  }

  Future<void> signOut() => _storage.delete(key: _tokenKey);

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

  void close() => _client.close();
}
