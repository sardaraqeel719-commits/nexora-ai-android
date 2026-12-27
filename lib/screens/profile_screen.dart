import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';

import '../services/auth_service.dart';
import 'premium_screen.dart';
import 'admin_screen.dart';

const _accent = Color(0xFF91A9FF);
const _surface = Color(0xFF111D32);

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.onSignOut});
  final VoidCallback onSignOut;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _auth = AuthService();
  final _picker = ImagePicker();
  Map<String, dynamic>? _user;
  String? _error;
  String? _photoPath;
  bool _loading = true;
  bool _photoBusy = false;

  String get _photoKey {
    final email = (_user?['email'] as String?)?.trim().toLowerCase() ?? 'guest';
    return 'nexora_profile_photo_' + Uri.encodeComponent(email);
  }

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
      _user = user;
      final prefs = await SharedPreferences.getInstance();
      final savedPath = prefs.getString(_photoKey);
      if (mounted) {
        setState(() {
          _user = user;
          _photoPath = savedPath != null && File(savedPath).existsSync() ? savedPath : null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _choosePhoto() async {
    if (_photoBusy) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: const Color(0xFF101A2D),
      builder: (context) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined, color: _accent),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: _accent),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null) return;
    setState(() => _photoBusy = true);
    try {
      final picked = await _picker.pickImage(
        source: source, imageQuality: 82, maxWidth: 1200, maxHeight: 1200,
      );
      if (picked == null) return;
      final directory = await getApplicationDocumentsDirectory();
      final safeName = 'profile_' + DateTime.now().millisecondsSinceEpoch.toString() + '.jpg';
      final saved = await File(picked.path).copy(directory.path + '/' + safeName);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_photoKey, saved.path);
      if (mounted) setState(() => _photoPath = saved.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update profile photo: ' + error.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _inviteFriend() async {
    const downloadUrl = 'https://github.com/sardaraqeel719-commits/nexora-ai-android/releases/latest';
    await SharePlus.instance.share(
      ShareParams(
        text: 'Try NEXORA AI — Intelligence Without Limits. Download the app here: $downloadUrl',
        subject: 'NEXORA AI app',
      ),
    );
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You will need to sign in again to use your account.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Logout')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _auth.signOut();
    if (mounted) widget.onSignOut();
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final email = _user?['email'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 18),
                  decoration: BoxDecoration(
                    color: _surface,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                  ),
                  child: Column(children: [
                    Stack(alignment: Alignment.bottomRight, children: [
                      CircleAvatar(
                        radius: 48,
                        backgroundColor: const Color(0xFF263D78),
                        backgroundImage: _photoPath == null ? null : FileImage(File(_photoPath!)),
                        child: _photoPath == null ? const Icon(Icons.person_outline, size: 48) : null,
                      ),
                      Material(
                        color: _accent,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _photoBusy ? null : _choosePhoto,
                          child: Padding(
                            padding: const EdgeInsets.all(9),
                            child: _photoBusy
                                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                                : const Icon(Icons.camera_alt, size: 18, color: Color(0xFF081329)),
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    const Text('NEXORA AI Account', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text(email ?? _error ?? 'Profile unavailable',
                        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 6),
                    Text('Tap the camera to add your photo',
                        style: TextStyle(color: Colors.blue.shade100, fontSize: 12)),
                  ]),
                ),
                const SizedBox(height: 18),
                if (const {'sardaraqeel701@gmail.com', 'sardaraqeel719@gmail.com'}.contains((email ?? '').trim().toLowerCase()))
                  _item(Icons.admin_panel_settings_outlined, 'Admin Panel',
                      'Private administrator controls', () => _open(const AdminScreen())),
                _section('ACCOUNT'),
                _item(Icons.workspace_premium_outlined, 'Plans & Usage',
                    'View your plan and usage limits', () => _open(const PremiumScreen())),
                const SizedBox(height: 18),
                _section('NEXORA AI'),
                _item(Icons.info_outline, 'About App', 'What NEXORA AI can do',
                    () => _open(const AboutAppScreen())),
                _item(Icons.group_add_outlined, 'Invite Friend', 'Share the NEXORA AI download link',
                    _inviteFriend),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(child: Text('Developed by Kinetics Digital Pvt. Ltd.',
                      style: TextStyle(color: _accent, fontWeight: FontWeight.w700, letterSpacing: 0.4))),
                ),
                _section('LEGAL'),
                _item(Icons.privacy_tip_outlined, 'Privacy Policy', 'How information is handled',
                    () => _open(const LegalDocumentScreen(privacy: true))),
                _item(Icons.description_outlined, 'Terms of Service', 'Rules and important AI limitations',
                    () => _open(const LegalDocumentScreen(privacy: false))),
                const SizedBox(height: 18),
                _section('SUPPORT'),
                _item(Icons.help_outline, 'Help & Support', 'Contact sardaraqeel719@gmail.com',
                    () => _open(const HelpSupportScreen())),
                const SizedBox(height: 18),
                _section('SESSION'),
                _item(Icons.logout, 'Logout', 'Sign out of your NEXORA AI account', _signOut,
                    color: Colors.redAccent),
              ],
            ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(title, style: const TextStyle(
          color: _accent, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.4,
        )),
      );

  Widget _item(IconData icon, String title, String subtitle, VoidCallback onTap,
          {Color color = Colors.white}) =>
      Card(
        color: _surface,
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: Icon(icon, color: color == Colors.white ? _accent : color),
          title: Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle, style: const TextStyle(color: Colors.white60)),
          trailing: const Icon(Icons.chevron_right, color: Colors.white54),
          onTap: onTap,
        ),
      );
}

class AboutAppScreen extends StatelessWidget {
  const AboutAppScreen({super.key});
  @override
  Widget build(BuildContext context) => const _InfoPage(
    title: 'About NEXORA AI',
    children: [
      _DocHeading('Intelligence Without Limits.'),
      _DocParagraph('NEXORA AI is an AI-powered assistant designed to help with everyday questions, learning, writing, translation, coding, brainstorming and productivity tasks in one place.'),
      _DocHeading('Who created NEXORA AI'),
      _DocParagraph('NEXORA AI was created and developed by Kinetics Digital Pvt. Ltd. If you ask the assistant who made it, it will identify Kinetics Digital Pvt. Ltd. as its creator.'),
      _DocHeading('What it can help with'),
      _DocParagraph('Ask questions, understand topics, draft and improve text, translate languages, explore ideas, and get help with study and coding. Available features depend on your account, device, internet connection and service availability.'),
      _DocHeading('AI can make mistakes'),
      _DocParagraph('Artificial intelligence can produce inaccurate, incomplete, outdated or misleading answers and may misunderstand a request. Verify important facts using reliable sources. Do not rely on NEXORA AI as the only source for medical, legal, financial, safety or other high-impact decisions.'),
      _DocHeading('Our commitment'),
      _DocParagraph('We aim to make the experience useful, respectful and transparent. We continue improving the app, but cannot guarantee every answer or feature will always be available or error-free.'),
      _DocParagraph('Developed by Kinetics Digital Pvt. Ltd.'),
    ],
  );
}

class LegalDocumentScreen extends StatelessWidget {
  const LegalDocumentScreen({super.key, required this.privacy});
  final bool privacy;

  @override
  Widget build(BuildContext context) => _InfoPage(
    title: privacy ? 'Privacy Policy' : 'Terms of Service',
    children: privacy ? const [
      _DocParagraph('Last updated: 27 December 2026'),
      _DocHeading('1. Information you provide'),
      _DocParagraph('When you create or use an account, the app may process account details such as your email address and authentication information. A profile photo selected in this version is stored locally on your device.'),
      _DocHeading('2. Chats and AI processing'),
      _DocParagraph('Messages and content you submit are sent to NEXORA AI servers and, when needed, AI or other service providers to generate responses and operate requested features. Do not submit passwords, payment-card details, private keys or other sensitive information.'),
      _DocHeading('3. Device and service information'),
      _DocParagraph('The app and its service providers may process technical information needed for security, troubleshooting, authentication, usage limits and reliable operation. The exact information depends on the feature and provider used.'),
      _DocHeading('4. Sharing and service providers'),
      _DocParagraph('Information may be processed by infrastructure, authentication and AI providers as needed to provide the service, protect it, or comply with applicable law. Their own privacy terms may also apply.'),
      _DocHeading('5. Security and retention'),
      _DocParagraph('Reasonable technical measures are used to protect account and service data. No internet transmission or storage system can be guaranteed completely secure. Retention periods may vary by service and operational or legal requirements.'),
      _DocHeading('6. Your choices'),
      _DocParagraph('You can stop using the app and sign out. For questions or privacy requests, contact sardaraqeel719@gmail.com. Some account or server-side data may require a separate verified request to the service operator.'),
      _DocHeading('7. Changes'),
      _DocParagraph('This policy may be updated as the app and its providers change. The latest version will be shown in the app.'),
      _DocParagraph('This in-app policy is a general starting notice and must be reviewed against final production data flows and applicable local law before public release.'),
    ] : const [
      _DocParagraph('Last updated: 27 December 2026'),
      _DocHeading('1. Acceptable use'),
      _DocParagraph('Use NEXORA AI lawfully and respectfully. Do not use it to harm others, violate privacy or intellectual-property rights, distribute malicious content, or attempt unauthorized access to the service.'),
      _DocHeading('2. AI-generated information'),
      _DocParagraph('AI responses are generated automatically and may be wrong, incomplete, biased or out of date. You are responsible for reviewing and verifying outputs before relying on, publishing or acting on them. Accuracy is not guaranteed.'),
      _DocHeading('3. No professional advice'),
      _DocParagraph('NEXORA AI is a general-purpose assistant, not a doctor, lawyer, accountant, financial adviser or emergency service. Its responses do not replace qualified professional advice or emergency assistance.'),
      _DocHeading('4. Your content'),
      _DocParagraph('You are responsible for content you submit and for ensuring you have the rights and permissions needed to use it. Do not submit confidential or sensitive information unless you understand and accept the relevant processing risks.'),
      _DocHeading('5. Availability and accounts'),
      _DocParagraph('Features may change, be limited, interrupted or discontinued. Access may depend on connectivity, account status, usage limits and third-party providers. Keep your sign-in credentials secure and contact support if you suspect unauthorized access.'),
      _DocHeading('6. Limitation'),
      _DocParagraph('To the extent permitted by applicable law, the service is provided on an as-available basis without a guarantee that it will be uninterrupted, error-free or suitable for every purpose. Nothing here excludes rights that cannot legally be excluded.'),
      _DocHeading('7. Contact'),
      _DocParagraph('Questions about these terms: sardaraqeel719@gmail.com'),
      _DocParagraph('These terms are a general starting notice and should be reviewed for the final business model and applicable local law before public release.'),
    ],
  );
}

class HelpSupportScreen extends StatelessWidget {
  const HelpSupportScreen({super.key});
  static const _email = 'sardaraqeel719@gmail.com';

  Future<void> _emailSupport(BuildContext context) async {
    final uri = Uri(scheme: 'mailto', path: _email,
        queryParameters: {'subject': 'NEXORA AI Help & Support'});
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No email app is available on this device.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _InfoPage(
    title: 'Help & Support',
    children: [
      const _DocHeading('We are here to help'),
      const _DocParagraph('For account access, app issues, feedback or questions about NEXORA AI, contact our support email. Never include your password, verification codes or other secrets in your message.'),
      const _DocHeading('Email support'),
      const SelectableText(_email, style: TextStyle(color: _accent, fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 18),
      FilledButton.icon(onPressed: () => _emailSupport(context),
          icon: const Icon(Icons.email_outlined), label: const Text('Email Support')),
    ],
  );
}

class _InfoPage extends StatelessWidget {
  const _InfoPage({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListView(padding: const EdgeInsets.fromLTRB(22, 12, 22, 32), children: children),
  );
}

class _DocHeading extends StatelessWidget {
  const _DocHeading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 7),
    child: Text(text, style: const TextStyle(color: _accent, fontSize: 16, fontWeight: FontWeight.bold)),
  );
}

class _DocParagraph extends StatelessWidget {
  const _DocParagraph(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: const TextStyle(color: Colors.white70, height: 1.55, fontSize: 14)),
  );
}
