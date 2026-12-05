import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'config/app_config.dart';
import 'services/firebase_service.dart';
import 'services/gemini_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final firebaseService = FirebaseService();
  await firebaseService.initialize();
  runApp(MyApp(firebaseService: firebaseService));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.firebaseService, this.geminiService});

  final FirebaseService? firebaseService;
  final GeminiService? geminiService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Notice Saathi',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: NoticeSaathiHomePage(
        firebaseService: firebaseService ?? FirebaseService(),
        geminiService: geminiService ?? GeminiService(),
      ),
    );
  }
}

class NoticeSaathiHomePage extends StatefulWidget {
  const NoticeSaathiHomePage({
    super.key,
    required this.firebaseService,
    required this.geminiService,
  });

  final FirebaseService firebaseService;
  final GeminiService geminiService;

  @override
  State<NoticeSaathiHomePage> createState() => _NoticeSaathiHomePageState();
}

class _NoticeSaathiHomePageState extends State<NoticeSaathiHomePage> {
  bool _authBusy = false;
  String? _authStatus;

  bool _geminiBusy = false;
  String? _geminiStatus;
  bool? _geminiOk;

  bool _firestoreBusy = false;
  String? _firestoreStatus;
  bool? _firestoreOk;

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _authBusy = true;
      _authStatus = null;
    });
    final result = await widget.firebaseService.signInWithGoogle();
    if (!mounted) return;
    setState(() {
      _authBusy = false;
      _authStatus = result.message;
    });
  }

  Future<void> _handleSignOut() async {
    setState(() {
      _authBusy = true;
      _authStatus = null;
    });
    await widget.firebaseService.signOut();
    if (!mounted) return;
    setState(() {
      _authBusy = false;
      _authStatus = 'Signed out. Continuing in guest mode.';
    });
  }

  Future<void> _handleTestGemini() async {
    setState(() {
      _geminiBusy = true;
      _geminiStatus = null;
      _geminiOk = null;
    });
    final result = await widget.geminiService.testConnection();
    if (!mounted) return;
    setState(() {
      _geminiBusy = false;
      _geminiOk = result.ok;
      _geminiStatus = result.ok
          ? 'Model ${result.model}: ${result.text}'
          : result.errorMessage;
    });
  }

  Future<void> _handleTestFirestore() async {
    setState(() {
      _firestoreBusy = true;
      _firestoreStatus = null;
      _firestoreOk = null;
    });
    final result = await widget.firebaseService.runDebugReadWriteCheck();
    if (!mounted) return;
    setState(() {
      _firestoreBusy = false;
      _firestoreOk = result.ok;
      _firestoreStatus = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Notice Saathi')),
      body: StreamBuilder<User?>(
        stream: widget.firebaseService.authStateChanges(),
        initialData: widget.firebaseService.currentUser,
        builder: (context, snapshot) {
          final user = snapshot.data;
          final isSignedIn = user != null;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Campus Notice Assistant',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Turn campus notices into actionable checklists, compare revisions, and optionally sync across devices.',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Account & Sync (Optional)',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isSignedIn
                            ? 'Signed in as ${user.email ?? user.uid}'
                            : 'Mode: Guest mode (no account required)',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (!widget.firebaseService.isInitialized) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Firebase setup not detected yet. Guest mode works normally.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (_authStatus != null) ...[
                        const SizedBox(height: 8),
                        Text(_authStatus!, style: theme.textTheme.bodySmall),
                      ],
                      const SizedBox(height: 12),
                      if (isSignedIn)
                        OutlinedButton.icon(
                          onPressed: _authBusy ? null : _handleSignOut,
                          icon: const Icon(Icons.logout),
                          label: const Text('Sign out to Guest mode'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: _authBusy ? null : _handleGoogleSignIn,
                          icon: const Icon(Icons.login),
                          label: Text(
                            _authBusy ? 'Signing in...' : 'Sign in with Google',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (kDebugMode) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Debug Connection Checks',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Gemini key: ${AppConfig.hasGeminiApiKey ? 'Configured' : 'Not configured'} '
                          '(model: ${widget.geminiService.model})',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: _geminiBusy ? null : _handleTestGemini,
                              child: Text(
                                _geminiBusy ? 'Testing Gemini...' : 'Test Gemini',
                              ),
                            ),
                            FilledButton.tonal(
                              onPressed: _firestoreBusy
                                  ? null
                                  : _handleTestFirestore,
                              child: Text(
                                _firestoreBusy
                                    ? 'Testing Firestore...'
                                    : 'Test Firestore Read/Write',
                              ),
                            ),
                          ],
                        ),
                        if (_geminiStatus != null) ...[
                          const SizedBox(height: 12),
                          _StatusBanner(
                            label: 'Gemini',
                            ok: _geminiOk ?? false,
                            message: _geminiStatus!,
                          ),
                        ],
                        if (_firestoreStatus != null) ...[
                          const SizedBox(height: 8),
                          _StatusBanner(
                            label: 'Firestore',
                            ok: _firestoreOk ?? false,
                            message: _firestoreStatus!,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.label,
    required this.ok,
    required this.message,
  });

  final String label;
  final bool ok;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok
            ? colorScheme.primaryContainer
            : colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label ${ok ? 'OK' : 'Error'}: $message',
        style: TextStyle(
          color: ok
              ? colorScheme.onPrimaryContainer
              : colorScheme.onErrorContainer,
        ),
      ),
    );
  }
}
