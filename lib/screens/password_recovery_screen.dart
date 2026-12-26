import 'package:flutter/material.dart';

import '../services/auth_service.dart';

class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({super.key});

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _token = TextEditingController();
  final _password = TextEditingController();
  final _auth = AuthService();
  bool _sent = false;
  bool _completed = false;
  bool _busy = false;
  String? _message;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _token.dispose();
    _password.dispose();
    _auth.close();
    super.dispose();
  }

  Future<void> _requestReset() async {
    if (!_formKey.currentState!.validate() || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await _auth.requestPasswordReset(_email.text);
      if (mounted) {
        setState(() {
          _sent = true;
          _message = 'If an account exists for this email, a reset token has been sent. Check your inbox.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updatePassword() async {
    if (!_formKey.currentState!.validate() || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await _auth.resetPassword(_token.text, _password.text);
      if (mounted) {
        setState(() {
          _completed = true;
          _message = 'Your password has been changed. Return to Sign In.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Password Recovery')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.lock_reset, size: 64, color: Color(0xFF9CB0FF)),
                  const SizedBox(height: 20),
                  Text(
                    _completed ? 'Password updated' : 'Reset your password',
                    style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'We will send a secure, one-time reset token to your registered email address.',
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 24),
                  if (!_completed) ...[
                    TextFormField(
                      controller: _email,
                      enabled: !_sent,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email address',
                        prefixIcon: Icon(Icons.mail_outline),
                      ),
                      validator: (value) {
                        final email = value?.trim() ?? '';
                        if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                          return 'Enter a valid email address.';
                        }
                        return null;
                      },
                    ),
                    if (_sent) ...[
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _token,
                        decoration: const InputDecoration(
                          labelText: 'Reset token',
                          prefixIcon: Icon(Icons.key),
                        ),
                        validator: (value) => (value?.trim().length ?? 0) < 32
                            ? 'Enter the token from your email.'
                            : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _password,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'New password',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                        validator: (value) => (value?.length ?? 0) < 10
                            ? 'Use at least 10 characters.'
                            : null,
                      ),
                    ],
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, style: const TextStyle(color: Color(0xFF9CB0FF))),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 24),
                  if (!_completed)
                    FilledButton(
                      onPressed: _busy ? null : (_sent ? _updatePassword : _requestReset),
                      child: _busy
                          ? const CircularProgressIndicator()
                          : Text(_sent ? 'Update Password' : 'Send Reset Email'),
                    )
                  else
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Back to Sign In'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
