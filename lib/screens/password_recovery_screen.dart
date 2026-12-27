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
  final _auth = AuthService();
  bool _sent = false;
  bool _busy = false;
  String? _message;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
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
          _message = 'If an account exists for this email, Firebase has sent a secure password-reset link. Check your inbox.';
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
                    _sent ? 'Check your email' : 'Reset your password',
                    style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Enter your account email and Firebase will send a secure password-reset link.',
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 24),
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
                      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+) {
                        return 'Enter a valid email address.';
                      }
                      return null;
                    },
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, style: const TextStyle(color: Color(0xFF9CB0FF))),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 24),
                  if (!_sent)
                    FilledButton(
                      onPressed: _busy ? null : _requestReset,
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const Text('Send Reset Link'),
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
).hasMatch(email)) {
                        return 'Enter a valid email address.';
                      }
                      return null;
                    },
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, style: const TextStyle(color: Color(0xFF9CB0FF))),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 24),
                  if (!_sent)
                    FilledButton(
                      onPressed: _busy ? null : _requestReset,
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const Text('Send Reset Link'),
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
).hasMatch(email)) {
                        return 'Enter a valid email address.';
                      }
                      return null;
                    },
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, style: const TextStyle(color: Color(0xFF9CB0FF))),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 24),
                  if (!_sent)
                    FilledButton(
                      onPressed: _busy ? null : _requestReset,
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const Text('Send Reset Link'),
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
).hasMatch(email)) {
                        return 'Enter a valid email address.';
                      }
                      return null;
                    },
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Text(_message!, style: const TextStyle(color: Color(0xFF9CB0FF))),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 24),
                  if (!_sent)
                    FilledButton(
                      onPressed: _busy ? null : _requestReset,
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const Text('Send Reset Link'),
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
