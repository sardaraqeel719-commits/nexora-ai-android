import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'password_recovery_screen.dart' show PasswordRecoveryScreen;

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.onAuthenticated, this.onPreview});

  final VoidCallback onAuthenticated;
  final VoidCallback? onPreview;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _auth = AuthService();
  bool _isLogin = true;
  bool _isBusy = false;
  bool _hidePassword = true;
  bool _awaitingVerification = false;
  bool _canResendVerification = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _password.dispose();
    _auth.close();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _isBusy) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      if (_awaitingVerification) {
        await _auth.verifyEmail();
        if (mounted) widget.onAuthenticated();
      } else if (_isLogin) {
        await _auth.login(_email.text, _password.text);
        if (mounted) widget.onAuthenticated();
      } else {
        await _auth.register(_email.text, _password.text, displayName: _name.text.trim());
        if (mounted) setState(() => _awaitingVerification = true);
      }
    } catch (error) {
      if (mounted) {
        final message = error.toString().replaceFirst('Exception: ', '');
        final normalizedMessage = message.toLowerCase();
        setState(() {
          _error = message;
          _canResendVerification =
              normalizedMessage.contains('verify your email') ||
              normalizedMessage.contains('email could not be delivered') ||
              normalizedMessage.contains('email delivery is not configured');
        });
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }


  Future<void> _signInWithGoogle() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      await _auth.signInWithGoogle();
      if (mounted) widget.onAuthenticated();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 28),
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF718EFF), Color(0xFF8D65E8)],
                      ),
                    ),
                    child: const Icon(Icons.auto_awesome, size: 38, color: Colors.white),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'NEXZIN AI',
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 1.2),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Intelligence Without Limits.',
                    style: TextStyle(color: Color(0xFF9CB0FF), fontSize: 15),
                  ),
                  const SizedBox(height: 34),
                  Text(
                    _awaitingVerification
                        ? 'Verify your email'
                        : (_isLogin ? 'Welcome back' : 'Create your account'),
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _awaitingVerification
                        ? 'We sent a verification link to your email. Open that link, return here, and tap the button below.'
                        : (_isLogin ? 'Sign in to continue to your AI workspace.' : 'Join NEXZIN AI and keep your workspace close.'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 24),
                  Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        if (!_awaitingVerification && !_isLogin)
                        TextFormField(
                          controller: _name,
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          decoration: _decoration('Full name', Icons.person_outline),
                          validator: (value) {
                            if (!_isLogin && (value?.trim().length ?? 0) < 2) {
                              return 'Enter your name.';
                            }
                            return null;
                          },
                        ),
                        if (!_awaitingVerification && !_isLogin)
                          const SizedBox(height: 14),
                        if (!_awaitingVerification)
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: _decoration('Email address', Icons.mail_outline),
                          validator: (value) {
                            final email = value?.trim() ?? '';
                            if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                              return 'Enter a valid email address.';
                            }
                            return null;
                          },
                        ),
                        if (!_awaitingVerification) ...[
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          obscureText: _hidePassword,
                          autofillHints: _isLogin ? const [AutofillHints.password] : const [AutofillHints.newPassword],
                          decoration: _decoration('Password', Icons.lock_outline).copyWith(
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _hidePassword = !_hidePassword),
                              icon: Icon(_hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            ),
                          ),
                          validator: (value) {
                            final password = value ?? '';
                            if (_isLogin && password.isEmpty) return 'Enter your password.';
                            if (!_isLogin && password.length < 10) return 'Use at least 10 characters.';
                            if (password.length > 128) return 'Password is too long.';
                            return null;
                          },
                        ),
                        ],
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  if (_canResendVerification && !_awaitingVerification) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _isBusy
                          ? null
                          : () async {
                              setState(() {
                                _isBusy = true;
                                _error = null;
                              });
                              try {
                                await _auth.resendVerification(_email.text);
                                if (mounted) {
                                  setState(() {
                                    _awaitingVerification = true;
                                    _canResendVerification = false;
                                    _error = 'A verification email has been sent. Check your inbox.';
                                  });
                                }
                              } catch (error) {
                                if (mounted) {
                                  setState(() => _error = error
                                      .toString()
                                      .replaceFirst('Exception: ', ''));
                                }
                              } finally {
                                if (mounted) setState(() => _isBusy = false);
                              }
                            },
                      child: const Text('Resend verification email'),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    height: 54,
                    child: FilledButton(
                      onPressed: _isBusy ? null : _submit,
                      child: _isBusy
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_awaitingVerification
                              ? 'Verify Email'
                              : (_isLogin ? 'Sign In' : 'Create Account')),
                    ),
                  ),
                  if (!_awaitingVerification) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 52,
                      child: OutlinedButton.icon(
                        onPressed: _isBusy ? null : _signInWithGoogle,
                        icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
                        label: const Text('Continue with Google'),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (_awaitingVerification)
                    TextButton(
                      onPressed: _isBusy
                          ? null
                          : () async {
                              try {
                                await _auth.resendVerification(_email.text);
                                if (mounted) setState(() => _error = 'A verification email has been sent. Check your inbox.');
                              } catch (error) {
                                if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
                              }
                            },
                      child: const Text('Resend verification email'),
                    )
                  else ...[
                    if (_isLogin)
                      TextButton(
                        onPressed: _isBusy
                            ? null
                            : () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const PasswordRecoveryScreen(),
                                  ),
                                ),
                        child: const Text('Forgot password?'),
                      ),
                    TextButton(
                      onPressed: _isBusy
                          ? null
                          : () => setState(() {
                                _isLogin = !_isLogin;
                                _error = null;
                                _canResendVerification = false;
                              }),
                      child: Text(_isLogin ? "Don't have an account? Sign up" : 'Already have an account? Sign in'),
                    ),
                  ],
                  if (widget.onPreview != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : widget.onPreview,
                      icon: const Icon(Icons.visibility_outlined),
                      label: const Text('Explore app preview'),
                    ),
                  ],
                  const SizedBox(height: 22),
                  const Text(
                    'Your password is protected and never stored in plain text.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(String label, IconData icon) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        filled: true,
        fillColor: const Color(0xFF111D32),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
      );
}
