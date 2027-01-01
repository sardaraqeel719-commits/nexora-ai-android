import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'screens/auth_screen.dart';
import 'screens/profile_screen.dart';
import 'services/auth_service.dart';
import 'screens/chat_screen.dart';
import 'screens/history_screen.dart';
import 'screens/translation_screen.dart';
import 'screens/writing_assistant_screen.dart';
import 'screens/deep_research_screen.dart';
import 'screens/image_generation_screen.dart';
import 'screens/agent_workspace_screen.dart';

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

const AndroidNotificationChannel _notificationChannel =
    AndroidNotificationChannel(
  'nexzin_updates',
  'NEXZIN AI updates',
  description: 'Important updates and notifications from NEXZIN AI',
  importance: Importance.max,
  playSound: true,
);

Future<void> _initializePushNotifications() async {
  const initializationSettings = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  );
  await _localNotifications.initialize(initializationSettings);
  await _localNotifications
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(_notificationChannel);

  FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'NEXZIN AI';
    final body = message.notification?.body ??
        message.data['body']?.toString() ??
        '';
    if (body.trim().isEmpty) return;
    await _localNotifications.show(
      message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'nexzin_updates',
          'NEXZIN AI updates',
          channelDescription:
              'Important updates and notifications from NEXZIN AI',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          icon: '@mipmap/ic_launcher',
        ),
      ),
    );
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await _initializePushNotifications();
  runApp(const NexoraApp());
}

class NexoraApp extends StatelessWidget {
  const NexoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NEXZIN AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF080F1E),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6C8CFF),
          brightness: Brightness.dark,
          surface: const Color(0xFF101A2D),
        ),
        fontFamily: 'Roboto',
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  final _auth = AuthService();
  bool _checking = true;
  bool _signedIn = false;
  bool _previewMode = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeApp();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _signedIn) {
      // Retry device registration after the user returns from Android
      // notification settings or the app resumes from the background.
      _auth.currentUser().catchError((Object error) {
        debugPrint('NEXZIN FCM: resume registration retry failed: $error');
        return null;
      });
    }
  }

  Future<void> _initializeApp() async {
    // Serialize permission setup and session restoration. Running both at
    // once can race Firebase Messaging token initialization on cold launch.
    await _requestNotificationPermissionOnLaunch();
    await _restoreSession();
  }

  Future<void> _requestNotificationPermissionOnLaunch() async {
    // Android 13+ shows the system notification permission dialog when the
    // app first requests it. Do this at launch, not only after sign-in.
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.setAutoInitEnabled(true);
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied && mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Turn on notifications'),
            content: const Text(
              'Allow notifications from NEXZIN AI so you can receive important updates. '
              'Enable notifications in Android app settings.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () async {
                  Navigator.of(dialogContext).pop();
                  try {
                    await const MethodChannel('com.nexoraai.app/notifications')
                        .invokeMethod<void>('openSettings');
                  } catch (_) {}
                },
                child: const Text('Open settings'),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      // Permission prompts must not prevent the app from opening.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth.close();
    super.dispose();
  }

  Future<void> _restoreSession() async {
    try {
      final user = await _auth.currentUser();
      if (mounted) setState(() => _signedIn = user != null);
    } catch (_) {
      if (mounted) setState(() => _signedIn = false);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _authenticated() => setState(() {
        _signedIn = true;
        _previewMode = false;
      });
  void _enterPreview() => setState(() => _previewMode = true);
  void _signedOut() => setState(() {
        _signedIn = false;
        _previewMode = false;
      });

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const _NexoraSplash();
    }
    return (_signedIn || _previewMode)
        ? HomeScreen(onSignOut: _signedOut, isPreview: _previewMode)
        : AuthScreen(onAuthenticated: _authenticated, onPreview: _enterPreview);
  }
}


class _NexoraSplash extends StatelessWidget {
  const _NexoraSplash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF03081C),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 52),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 218,
                height: 218,
                child: SvgPicture.asset('assets/images/nexora_logo.svg'),
              ),
              const SizedBox(height: 28),
              const Text(
                'NEXZIN AI',
                style: TextStyle(
                  fontSize: 27,
                  letterSpacing: 3.2,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Intelligence Without Limits.',
                style: TextStyle(color: Color(0xFF9CB8E8), fontSize: 13),
              ),
              const SizedBox(height: 34),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: const SizedBox(
                  height: 4,
                  child: LinearProgressIndicator(
                    backgroundColor: Color(0xFF182B4B),
                    color: Color(0xFF21C8FF),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onSignOut, this.isPreview = false});

  final VoidCallback onSignOut;
  final bool isPreview;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;
  String? _activeConversationId;
  String? _pendingPrompt;
  int _chatInstance = 0;
  bool _mathAssistantMode = false;
  bool _studyAssistantMode = false;
  bool _gptMode = false;
  final TextEditingController _promptController = TextEditingController();

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }


  void _openConversation(String id) {
    setState(() {
      _activeConversationId = id;
      _selectedIndex = 1;
      _mathAssistantMode = false;
      _studyAssistantMode = false;
    });
  }

  void _startNewChat() {
    _startChatWithPrompt('');
  }

  void _startChatWithPrompt(String prompt, {bool mathAssistant = false, bool studyAssistant = false}) {
    setState(() {
      _activeConversationId = null;
      _pendingPrompt = prompt.trim();
      _mathAssistantMode = mathAssistant;
      _studyAssistantMode = studyAssistant;
      _promptController.clear();
      _chatInstance++;
      _selectedIndex = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: Navigator.of(context).canPop(),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (MediaQuery.viewInsetsOf(context).bottom > 0) {
          SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
          return;
        }
        if (_selectedIndex != 0) {
          setState(() {
            _selectedIndex = 0;
            _mathAssistantMode = false;
            _studyAssistantMode = false;
            _gptMode = false;
          });
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
      appBar: _selectedIndex == 1 && _gptMode ? null : AppBar(
        backgroundColor: Colors.transparent,
        title: const Row(
          children: [
            Icon(Icons.auto_awesome, color: Color(0xFF91A9FF)),
            SizedBox(width: 10),
            Text('NEXZIN AI', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          if (widget.isPreview)
            IconButton(
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.exit_to_app),
              tooltip: 'Exit preview',
            ),
          if (!widget.isPreview)
            IconButton(
            onPressed: _startNewChat,
            icon: const Icon(Icons.add_comment_outlined),
            tooltip: 'New chat',
          ),
          if (!widget.isPreview)
            IconButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProfileScreen(onSignOut: widget.onSignOut))),
            icon: const Icon(Icons.account_circle_outlined),
            tooltip: 'Profile',
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            _buildHome(),
            ChatScreen(
              previewOnly: widget.isPreview,
              key: ValueKey(_activeConversationId ?? 'new-chat-$_chatInstance'),
              conversationId: _activeConversationId,
              initialPrompt: _pendingPrompt,
              preserveToolLayout: _mathAssistantMode,
              studyAssistantMode: _studyAssistantMode,
              onConversationChanged: (id) {
                if (id == null) _startNewChat();
              },
              onBranchNewChat: (response) => _startChatWithPrompt(response),
            ),
            _buildTools(),
            HistoryScreen(
              isActive: _selectedIndex == 3,
              onOpenConversation: _openConversation,
            ),
          ],
        ),
      ),
      bottomNavigationBar: _selectedIndex == 1 && _gptMode ? null : NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() {
          _selectedIndex = index;
          _gptMode = index == 1;
          if (index == 1) {
            _mathAssistantMode = false;
            _studyAssistantMode = false;
          }
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.chat_outlined), label: 'Chat'),
          NavigationDestination(
              icon: Icon(Icons.widgets_outlined), label: 'Tools'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
        ],
      ),
      ),
    );
  }

  Widget _buildHome() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        const SizedBox(height: 12),
        if (widget.isPreview)
          Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF263D78),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Preview mode: explore the app interface. Sign-in and live AI require the backend to be connected.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        const Text(
          'Your AI, All in One Place',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'Intelligence Without Limits.',
          style: TextStyle(color: Colors.blue.shade100, fontSize: 15),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              colors: [Color(0xFF263D78), Color(0xFF17294D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.auto_awesome, size: 30),
              const SizedBox(height: 12),
              const Text(
                'How can I help you today?',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _promptController,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'Ask anything...',
                  filled: true,
                  fillColor: const Color(0xFF0D1830),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () => _startChatWithPrompt(_promptController.text),
                    icon: const Icon(Icons.send_rounded),
                    tooltip: 'Start AI Chat',
                  ),
                ),
                onSubmitted: _startChatWithPrompt,
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        const Text(
          'Explore Features',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.35,
          children: [
            _featureCard('Translation', Icons.translate_rounded, 'Translate the text I provide. Ask me for the target language if it is missing.'),
            _featureCard('Writing Assistant', Icons.edit_note_rounded, 'Help me write or improve a piece of writing. Ask about the audience and tone if needed.'),
            _featureCard('Web Search & Deep Research', Icons.travel_explore_rounded, 'Research a topic using public web sources and prepare a cited report.'),
            _featureCard('AI Image Generator', Icons.image_outlined, 'Create an image from a detailed text description.'),
            _featureCard('Study Assistant', Icons.school_outlined, 'Teach me a topic step by step, use clear examples, and check my understanding.'),
            _featureCard('Coding Assistant', Icons.code_rounded, 'Help me solve a programming problem. Explain the solution and provide correct code.'),
            _featureCard('Math Solver', Icons.calculate_outlined, 'Solve my math problem step by step and explain the reasoning clearly.'),
            _featureCard('Brainstorming', Icons.lightbulb_outline_rounded, 'Help me brainstorm practical, creative ideas for my goal.'),
          ],
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _startNewChat,
          icon: const Icon(Icons.mic_none_rounded),
          label: const Text('Start a chat'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ],
    );
  }

  Widget _featureCard(String title, IconData icon, String prompt) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () {
        if (title == 'Translation') {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const TranslationScreen(),
          ));
        } else if (title == 'Writing Assistant') {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const WritingAssistantScreen(),
          ));
        } else if (title == 'Web Search & Deep Research') {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const DeepResearchScreen(),
          ));
        } else if (title == 'AI Image Generator') {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const ImageGenerationScreen(),
          ));
        } else if (title == 'Autonomous Agent') {
          Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const AgentWorkspaceScreen(),
          ));
        } else if (title == 'Math Solver') {
          _startChatWithPrompt(prompt, mathAssistant: true);
        } else if (title == 'Study Assistant') {
          _startChatWithPrompt(prompt, studyAssistant: true);
        } else {
          _startChatWithPrompt(prompt);
        }
      },
      child: Ink(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF111D32),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, color: const Color(0xFF9CB0FF), size: 25),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildTools() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('AI Tools', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('Choose a tool to start a guided AI conversation.', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 18),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.2,
          children: [
            _featureCard('Translation', Icons.translate_rounded, 'Translate the text I provide. Ask me for the target language if it is missing.'),
            _featureCard('Writing Assistant', Icons.edit_note_rounded, 'Help me write or improve a piece of writing. Ask about the audience and tone if needed.'),
            _featureCard('Study Assistant', Icons.school_outlined, 'Teach me a topic step by step, use clear examples, and check my understanding.'),
            _featureCard('Coding Assistant', Icons.code_rounded, 'Help me solve a programming problem. Explain the solution and provide correct code.'),
            _featureCard('Math Solver', Icons.calculate_outlined, 'Solve my math problem step by step and explain the reasoning clearly.'),
            _featureCard('Brainstorming', Icons.lightbulb_outline_rounded, 'Help me brainstorm practical, creative ideas for my goal.'),
            _featureCard('Autonomous Agent', Icons.travel_explore_rounded, 'Plan and track a bounded read-only public research task.'),
          ],
        ),
      ],
    );
  }

}
