import 'package:flutter/material.dart';

import '../services/auth_service.dart';

const _adminAccent = Color(0xFF91A9FF);
const _adminSurface = Color(0xFF111D32);

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  final _auth = AuthService();
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _auth.close();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await _auth.getAdminUsers();
      if (mounted) setState(() => _users = users);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _composeNotification() async {
    final title = TextEditingController();
    final body = TextEditingController();
    final shouldSend = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Send notification to all users'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Notification title'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: body,
                maxLength: 1000,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Message'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              title.text.trim().isNotEmpty && body.text.trim().isNotEmpty,
            ),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (shouldSend != true) {
      title.dispose();
      body.dispose();
      return;
    }
    setState(() => _sending = true);
    try {
      final result = await _auth.sendAdminNotification(
        title: title.text.trim(),
        body: body.text.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sent to ${result['sent'] ?? 0} devices. Failed: ${result['failed'] ?? 0}.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      title.dispose();
      body.dispose();
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('NEXORA Admin'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _loadUsers,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh users',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadUsers,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _adminSurface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.admin_panel_settings_rounded, color: _adminAccent, size: 30),
                  const SizedBox(height: 10),
                  const Text('Administrator dashboard', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 5),
                  const Text('Signed in as sardaraqeel701@gmail.com', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 16),
                  Text('${_users.length} registered users', style: const TextStyle(color: _adminAccent, fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _sending ? null : _composeNotification,
                      icon: _sending
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.notifications_active_outlined),
                      label: const Text('Send notification to all users'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const Text('USERS', style: TextStyle(color: _adminAccent, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Card(
                color: _adminSurface,
                child: ListTile(
                  leading: const Icon(Icons.error_outline, color: Colors.orangeAccent),
                  title: const Text('Could not load users'),
                  subtitle: Text(_error!),
                  trailing: IconButton(onPressed: _loadUsers, icon: const Icon(Icons.refresh)),
                ),
              )
            else if (_users.isEmpty)
              const Card(
                color: _adminSurface,
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('No user profiles are available in Firestore yet.'),
                ),
              )
            else
              ..._users.map((user) {
                final name = (user['name'] ?? 'NEXORA user').toString();
                final email = (user['email'] ?? '').toString();
                final verified = user['verified'] == true;
                return Card(
                  color: _adminSurface,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFF263D78),
                      child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?'),
                    ),
                    title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(email, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Icon(
                      verified ? Icons.verified_rounded : Icons.info_outline,
                      color: verified ? Colors.greenAccent : Colors.white54,
                      size: 19,
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
