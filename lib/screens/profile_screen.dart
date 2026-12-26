import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'premium_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _auth = AuthService();
  Map<String, dynamic>? _user;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _auth.close();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    try {
      final user = await _auth.currentUser();
      if (mounted) setState(() => _user = user);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signOut() async {
    await _auth.signOut();
    if (mounted) widget.onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    final email = _user?['email'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('Your Profile')),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircleAvatar(
                      radius: 42,
                      backgroundColor: Color(0xFF263D78),
                      child: Icon(Icons.person_outline, size: 42),
                    ),
                    const SizedBox(height: 18),
                    const Text('NEXORA AI Account', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text(email ?? _error ?? 'Profile unavailable', style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const PremiumScreen()),
                        ),
                        icon: const Icon(Icons.workspace_premium_outlined),
                        label: const Text('Plans & Usage'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _signOut,
                        icon: const Icon(Icons.logout),
                        label: const Text('Sign Out'),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
