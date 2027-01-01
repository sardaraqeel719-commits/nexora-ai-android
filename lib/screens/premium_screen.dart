import 'package:flutter/material.dart';

import '../services/auth_service.dart';

class PremiumScreen extends StatefulWidget {
  const PremiumScreen({super.key});

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> {
  final _auth = AuthService();
  Map<String, dynamic>? _subscription;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _auth.close();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final value = await _auth.getSubscription();
      if (mounted) setState(() => _subscription = value);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showPlanComingSoon(String name) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('$name — Coming Soon'),
        content: const Text(
          'This paid plan is not available yet. We are preparing secure payment options. You can continue using the Free plan for now. No payment or credit card is required.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Widget _planCard(String name, String allowance, String description, bool current) {
    final isPaidPlan = name.toLowerCase() != 'free';
    return InkWell(
      onTap: isPaidPlan ? () => _showPlanComingSoon(name) : null,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: current ? const Color(0xFF1B2E57) : const Color(0xFF111D32),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: current ? const Color(0xFF829CFF) : Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text(name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
              if (current) const Text('CURRENT PLAN', style: TextStyle(fontSize: 10, color: Color(0xFFB8C8FF))),
              if (isPaidPlan)
                const Text('COMING SOON', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFB8C8FF))),
            ]),
            const SizedBox(height: 8),
            Text(allowance, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            Text(description, style: const TextStyle(color: Colors.white70)),
            if (isPaidPlan) ...[
              const SizedBox(height: 10),
              const Row(
                children: [
                  Icon(Icons.info_outline, size: 16, color: Color(0xFFB8C8FF)),
                  SizedBox(width: 6),
                  Text('Tap to learn more', style: TextStyle(fontSize: 12, color: Color(0xFFB8C8FF))),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _subscription?['plan'] as String? ?? 'free';
    final limit = _subscription?['daily_limit']?.toString() ?? '—';
    final used = _subscription?['usage_today']?.toString() ?? '—';
    final remaining = _subscription?['usage_remaining']?.toString() ?? '—';
    final expiry = _subscription?['expires_at'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('Plans & Usage')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF263D78), Color(0xFF17294D)]),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.auto_awesome, size: 30),
                    const SizedBox(height: 12),
                    const Text('Your NEXORA membership', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text('Current plan: ${plan.toUpperCase()}'),
                    Text('Today: $used / $limit requests used'),
                    Text('Remaining: $remaining'),
                    if (expiry != null) Text('Expires: $expiry'),
                  ]),
                ),
                const SizedBox(height: 22),
                const Text('Choose your experience', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                _planCard('Free', '50 requests / day', 'Explore NEXZIN AI with essential chat access.', plan == 'free'),
                _planCard('Premium', '500 requests / day', 'Higher daily chat allowance for regular use.', plan == 'premium'),
                _planCard('Pro', '2,000 requests / day', 'The highest current request allowance.', plan == 'pro'),
                if (_error != null) Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: const Color(0xFF111D32), borderRadius: BorderRadius.circular(14)),
                  child: const Text(
                    'Payments are not available yet. Premium and Pro access will appear here after secure payment integration is launched. No purchase is being taken in this version.',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Refresh usage')),
              ],
            ),
    );
  }
}
