import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai_settings.dart';
import 'checklist.dart';
import 'demo_notices.dart';
import 'notice_review.dart';
import 'services/device_store.dart';
import 'services/firebase_service.dart';
import 'services/gemini_service.dart';
import 'services/notice_engine.dart';
import 'services/notice_library.dart';
import 'services/offline_notice_engine.dart';

DateTime? tryParseDeadlineDate(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final iso = DateTime.tryParse(trimmed);
  if (iso != null) return DateTime(iso.year, iso.month, iso.day, 9);

  final slashYmd = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$')
      .firstMatch(trimmed);
  if (slashYmd != null) {
    final y = int.parse(slashYmd.group(1)!);
    final m = int.parse(slashYmd.group(2)!);
    final d = int.parse(slashYmd.group(3)!);
    if (y >= 1900 && y <= 2100 && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
      return DateTime(y, m, d, 9);
    }
  }

  const months = {
    'jan': 1,
    'january': 1,
    'feb': 2,
    'february': 2,
    'mar': 3,
    'march': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'jun': 6,
    'june': 6,
    'jul': 7,
    'july': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'december': 12,
  };
  final dmy = RegExp(r'^(\d{1,2})\s+([A-Za-z]+),?\s+(\d{4})$')
      .firstMatch(trimmed);
  if (dmy != null) {
    final m = months[dmy.group(2)!.toLowerCase()];
    final d = int.parse(dmy.group(1)!);
    final y = int.parse(dmy.group(3)!);
    if (m != null && d >= 1 && d <= 31 && y >= 1900 && y <= 2100) {
      return DateTime(y, m, d, 9);
    }
  }
  final mdy = RegExp(r'^([A-Za-z]+)\s+(\d{1,2}),?\s+(\d{4})$')
      .firstMatch(trimmed);
  if (mdy != null) {
    final m = months[mdy.group(1)!.toLowerCase()];
    final d = int.parse(mdy.group(2)!);
    final y = int.parse(mdy.group(3)!);
    if (m != null && d >= 1 && d <= 31 && y >= 1900 && y <= 2100) {
      return DateTime(y, m, d, 9);
    }
  }
  return null;
}

void main() => runApp(const MyApp());

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    this.store = const DeviceStore(),
    this.gemini = GeminiService.new,
  });

  final DeviceStore store;
  final GeminiService Function({required String apiKey, String? model}) gemini;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _appearanceKey = 'appearance';
  static const _teal = Color(0xFF0D5C63);
  static final _lightTheme = _theme(
    ColorScheme.fromSeed(seedColor: _teal).copyWith(
      primary: _teal,
      primaryContainer: const Color(0xFFD2ECEE),
      surface: const Color(0xFFFAF8F4),
      surfaceContainerLow: const Color(0xFFF4F1EA),
      surfaceContainerLowest: Colors.white,
      onSurface: const Color(0xFF1E293B),
    ),
  );
  static final _darkTheme = _theme(
    ColorScheme.fromSeed(seedColor: _teal, brightness: Brightness.dark),
  );

  static const _controlRadius = BorderRadius.all(Radius.circular(16));
  static const _buttonStyle = ButtonStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: _controlRadius),
    ),
  );

  static ThemeData _theme(ColorScheme colors) => ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    filledButtonTheme: const FilledButtonThemeData(style: _buttonStyle),
    outlinedButtonTheme: const OutlinedButtonThemeData(style: _buttonStyle),
    textButtonTheme: const TextButtonThemeData(style: _buttonStyle),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: _controlRadius),
    ),
  );

  ThemeMode _mode = ThemeMode.system;
  bool _restored = false;
  bool _savingAppearance = false;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreAppearance());
  }

  Future<void> _restoreAppearance() async {
    var restored = ThemeMode.system;
    try {
      final saved = await widget.store.read(_appearanceKey);
      restored =
          ThemeMode.values.where((mode) => mode.name == saved).firstOrNull ??
          ThemeMode.system;
    } catch (_) {
      // System appearance is usable even if device storage is unavailable.
    }
    if (!mounted) return;
    setState(() {
      _mode = restored;
      _restored = true;
    });
  }

  Future<void> _chooseAppearance(BuildContext context) async {
    final selection = await showDialog<ThemeMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Appearance'),
        children: [
          for (final (mode, label, icon) in const [
            (ThemeMode.system, 'System', Icons.settings_brightness),
            (ThemeMode.light, 'Light', Icons.light_mode_outlined),
            (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              selected: _mode == mode,
              trailing: _mode == mode ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, mode),
            ),
        ],
      ),
    );
    if (!mounted || selection == null || selection == _mode) return;
    setState(() => _savingAppearance = true);

    try {
      await widget.store.write(_appearanceKey, selection.name);
      if (mounted) setState(() => _mode = selection);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the appearance setting.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingAppearance = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Notice Saathi',
    debugShowCheckedModeBanner: false,
    theme: _lightTheme,
    darkTheme: _darkTheme,
    themeMode: _mode,
    home: ChecklistHome(
      store: widget.store,
      gemini: widget.gemini,
      onAppearance: _restored && !_savingAppearance ? _chooseAppearance : null,
    ),
  );
}

class ChecklistHome extends StatefulWidget {
  const ChecklistHome({
    super.key,
    required this.store,
    required this.gemini,
    this.onAppearance,
  });

  final DeviceStore store;
  final GeminiService Function({required String apiKey, String? model}) gemini;
  final Future<void> Function(BuildContext)? onAppearance;

  @override
  State<ChecklistHome> createState() => _ChecklistHomeState();
}

class _ChecklistHomeState extends State<ChecklistHome> {
  final _firebase = FirebaseService();
  late final _library = NoticeLibrary(widget.store, _firebase);
  Map<String, dynamic>? _settings;
  StreamSubscription<User?>? _auth;
  bool _loadFailed = false;
  bool _saving = false;
  List<Checklist> get _checklists => _library.items;

  @override
  void initState() {
    super.initState();
    _library.addListener(_libraryChanged);
    unawaited(_load());
  }

  void _libraryChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      await _library.load();
      Map<String, dynamic> settings;
      try {
        settings = await widget.store.settings();
      } catch (_) {
        settings = {};
      }
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _loadFailed = false;
      });
      if (_hasGeminiKey) await _initializeFirebase();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _initializeFirebase() async {
    if (!_firebase.isInitialized) await _firebase.initialize();
    if (!mounted || !_firebase.isInitialized) return;
    _auth ??= _firebase.authStateChanges().listen((user) {
      unawaited(_library.selectAccount(user?.uid).catchError((Object _) {}));
    });
  }

  @override
  void dispose() {
    unawaited(_auth?.cancel());
    _library.dispose();
    super.dispose();
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  void _openSettings() {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AiSettingsPage(
          store: widget.store,
          gemini: widget.gemini,
          current: _settings!,
          firstLaunch: false,
          onSaved: (settings) => setState(() => _settings = settings),
        ),
      ),
    );
  }

  Future<bool> _save(Checklist checklist, String? profileUid) async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      return await _library.save(checklist, profileUid: profileUid);
    } catch (_) {
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static const _debugKey = kDebugMode
      ? String.fromEnvironment('GEMINI_API_KEY')
      : '';
  String get _geminiKey {
    final saved = _settings?['key'];
    if (saved is String && saved.trim().isNotEmpty) return saved.trim();
    return '';
  }

  bool get _hasGeminiKey => _geminiKey.isNotEmpty;
  bool get _offline => _settings?['mode'] == 'offline';
  String get _geminiModel {
    final saved = _settings?['model'];
    if (saved is String && saved.trim().isNotEmpty) return saved.trim();
    return GeminiService.defaultModel;
  }

  Future<void> _review(
    BuildContext pageContext,
    Checklist? previous,
    Future<bool> Function(NoticeDraft, NoticeRevision?) save,
  ) async {
    final key = _geminiKey;
    final service = _offline || key.isEmpty || previous?.notice.demo == true
        ? null
        : widget.gemini(apiKey: key, model: _geminiModel);
    final engine = _offline
        ? OfflineNoticeEngine()
        : service == null
        ? null
        : GeminiNoticeEngine(service);
    try {
      final page = NoticeReviewPage(
        store: widget.store,
        engine: engine,
        textOnly: _offline,
        previous: previous,
        onSave: save,
      );
      if (previous == null) {
        await Navigator.push<void>(
          pageContext,
          MaterialPageRoute(builder: (_) => page),
        );
      } else {
        await showModalBottomSheet<void>(
          context: pageContext,
          isScrollControlled: true,
          useSafeArea: true,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => FractionallySizedBox(heightFactor: 0.94, child: page),
        );
      }
    } finally {
      service?.dispose();
    }
  }

  Future<void> _add() async {
    final profileUid = _library.uid;
    Checklist? created;
    await _review(context, null, (draft, _) async {
      final checklist = Checklist(draft, {});
      if (!await _save(checklist, profileUid)) return false;
      created = checklist;
      return true;
    });
    if (mounted && created != null) {
      _message('Checklist saved on this device');
      await _detail(created!);
    }
  }

  Future<void> _loadDemo() async {
    final existing = _checklists
        .where((entry) => entry.notice.demo)
        .firstOrNull;
    if (existing != null) {
      await _detail(existing);
    } else {
      final demo = Checklist(demoOriginal, {});
      if (await _save(demo, _library.uid) && mounted) await _detail(demo);
    }
  }

  Future<void> _detail(Checklist checklist) {
    final uid = _library.uid;
    return Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ChecklistDetail(
          initial: checklist,
          store: widget.store,
          library: _library,
          profileUid: uid,
          update: _review,
          account: _account,
        ),
      ),
    );
  }

  Future<void> _account() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _AccountSheet(_firebase, _library, _initializeFirebase),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadFailed) {
      return Scaffold(
        body: Center(
          child: TextButton(
            onPressed: _load,
            child: const Text('Could not open local checklists. Retry'),
          ),
        ),
      );
    }
    if (_settings == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_hasGeminiKey) {
      return AiSettingsPage(
        store: widget.store,
        gemini: widget.gemini,
        current: _settings!,
        firstLaunch: true,
        initialKey: _debugKey,
        onSaved: (settings) {
          setState(() => _settings = settings);
          unawaited(_initializeFirebase());
        },
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notice Saathi'),
        actions: [
          IconButton(
            tooltip: 'Appearance',
            icon: const Icon(Icons.contrast),
            onPressed: widget.onAppearance == null
                ? null
                : () => widget.onAppearance!(context),
          ),
          IconButton(
            tooltip: 'AI settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
          IconButton(
            tooltip: 'Account and sync',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: _account,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Saved checklists',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          Text(_library.status.label),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _saving ? null : _add,
            icon: const Icon(Icons.add),
            label: const Text('Add a notice'),
          ),
          const SizedBox(height: 12),
          if (_checklists.isEmpty)
            const Text('Your saved checklists will appear here.'),
          for (final checklist in _checklists)
            NoticeCard(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(checklist.notice.title),
                  subtitle: Text(
                    [
                      if (checklist.notice.deadline case final String deadline)
                        deadline,
                      '${checklist.completed.length} of ${checklist.tasks.length} done',
                    ].join(' · '),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _saving ? null : () => _detail(checklist),
                ),
              ],
            ),
          TextButton(
            onPressed: _saving ? null : _loadDemo,
            child: const Text('Open demo checklist'),
          ),
        ],
      ),
    );
  }
}

class _ChecklistDetail extends StatefulWidget {
  const _ChecklistDetail({
    required this.initial,
    required this.store,
    required this.library,
    required this.profileUid,
    required this.update,
    required this.account,
  });
  final Checklist initial;
  final DeviceStore store;
  final NoticeLibrary library;
  final String? profileUid;
  final Future<void> Function(
    BuildContext,
    Checklist?,
    Future<bool> Function(NoticeDraft, NoticeRevision?),
  )
  update;
  final Future<void> Function() account;

  @override
  State<_ChecklistDetail> createState() => _ChecklistDetailState();
}

class _ChecklistDetailState extends State<_ChecklistDetail> {
  Checklist get _value =>
      widget.library.items
          .where((item) => item.id == widget.initial.id)
          .firstOrNull ??
      widget.initial;
  bool _busy = false;
  bool _updated = false;

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.library.removeListener(_changed);
    super.dispose();
  }

  Future<bool> _persist(
    Checklist next, {
    required String baseVersion,
    bool revision = false,
  }) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      return await widget.library.save(
        next,
        profileUid: widget.profileUid,
        baseVersion: baseVersion,
        revision: revision,
      );
    } catch (_) {
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updates() async {
    final previous = _value;
    await widget.update(context, previous, (_, revision) async {
      if (revision == null) return false;
      final next = _value.apply(revision, expectedVersion: previous.version);
      if (identical(next, _value) ||
          !await _persist(
            next,
            baseVersion: previous.version,
            revision: true,
          )) {
        return false;
      }
      if (mounted) setState(() => _updated = true);
      return true;
    });
  }

  Future<void> _setCalendarReminder() async {
    final notice = _value.notice;
    final parsed = tryParseDeadlineDate(notice.deadline);
    final description = [
      if (notice.action case final String action) action,
      if (notice.deadline case final String deadline) 'Deadline: $deadline',
      if (notice.submission case final String submission)
        'Submission: $submission',
      if (_value.tasks.isNotEmpty)
        'Tasks:\n${_value.tasks.map((t) => '- ${t.text}').join('\n')}',
    ].join('\n\n');
    try {
      await widget.store.addCalendarReminder(
        title: notice.title,
        description: description.isEmpty ? null : description,
        location: notice.venue,
        beginTimeMillis: parsed?.millisecondsSinceEpoch,
        endTimeMillis: parsed
            ?.add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      );
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.message ?? 'Could not open a calendar app.'),
          ),
        );
      }
    }
  }

  Future<void> _share() async {
    final latest = _value.currentRevision;
    if (latest == null) return;
    try {
      await widget.store.share(
        [
          _value.notice.title,
          latest.summary,
          if (_value.notice.source case final String source) source,
        ].join('\n'),
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open Android sharing.')),
        );
      }
    }
  }

  Future<void> _sourcePhoto(String id) => showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('Original notice photo'),
      content: FutureBuilder<Uint8List?>(
        future: widget.store.readPhoto(id),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final data = snapshot.data;
          return data == null
              ? const Text('The photo is unavailable on this device.')
              : Image.memory(data);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.library.uid != widget.profileUid) {
      return Scaffold(
        appBar: AppBar(title: const Text('Saved checklist')),
        body: const Center(
          child: Text('This checklist belongs to a different account.'),
        ),
      );
    }
    final latest = _value.currentRevision;
    final oldIds = latest?.tasks.map((task) => task.id).toSet();
    return Scaffold(
      appBar: AppBar(title: const Text('Saved checklist')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _value.notice.demo
                ? NoticeSyncState.device.label
                : widget.library.status.label,
          ),
          if (widget.profileUid == null &&
              !_value.notice.demo &&
              !widget.library.dismissedPrompt)
            NoticeCard(
              children: [
                Text(
                  'Sync your checklists across devices',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text(
                  'Optional Google sign-in keeps your checklists available on your other devices.',
                ),
                OutlinedButton(
                  onPressed: widget.account,
                  child: const Text('Continue with Google'),
                ),
                TextButton(
                  onPressed: () async {
                    try {
                      await widget.library.dismissPrompt();
                    } catch (_) {}
                  },
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          const SizedBox(height: 8),
          if (_updated && latest != null)
            NoticeCard(
              children: [const Text('Checklist updated'), Text(latest.summary)],
            ),
          NoticeHeader(_value.notice),
          if (_value.notice.photoId case final String id)
            TextButton.icon(
              onPressed: () => _sourcePhoto(id),
              icon: const Icon(Icons.photo_outlined),
              label: const Text('View original photo'),
            ),
          Text(
            'Requirements · ${_value.completed.length} of ${_value.tasks.length} done',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final task in _value.tasks)
            CheckboxListTile(
              title: Text(task.text),
              subtitle: oldIds != null && !oldIds.contains(task.id)
                  ? const Text('New requirement')
                  : null,
              controlAffinity: ListTileControlAffinity.leading,
              value: _value.completed.contains(task.id),
              onChanged: _busy
                  ? null
                  : (checked) async {
                      if (!await _persist(
                            _value.toggle(task.id, checked!),
                            baseVersion: _value.version,
                          ) &&
                          context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not save this item.'),
                          ),
                        );
                      }
                    },
            ),
          FilledButton(
            onPressed: _busy ? null : _updates,
            child: const Text('Check for updates'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _setCalendarReminder,
            icon: const Icon(Icons.event_outlined),
            label: const Text('Set reminder in calendar'),
          ),
          if (latest != null) ...[
            OutlinedButton.icon(
              onPressed: _share,
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share update'),
            ),
            TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Revision history')),
                    body: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        for (final entry in _value.history.reversed)
                          NoticeCard(
                            children: [
                              Text(
                                DateTime.fromMicrosecondsSinceEpoch(
                                  entry.acceptedAt,
                                ).toLocal().toString().split('.').first,
                              ),
                              Text(entry.summary),
                              if (entry.evidence case final String evidence)
                                Text(evidence),
                              const Text('Prior checklist'),
                              for (final task in entry.tasks)
                                Text(
                                  '${entry.checked.contains(task.id) ? 'Checked' : 'Unchecked'} · ${task.text}',
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              child: const Text('Revision history'),
            ),
          ],
        ],
      ),
    );
  }
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet(this.firebase, this.library, this.initializeFirebase);
  final FirebaseService firebase;
  final NoticeLibrary library;
  final Future<void> Function() initializeFirebase;

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  bool _busy = false;
  String? _message;

  Future<void> _act(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (_) {
      _message =
          'Could not update the account. Your local checklists are available.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      final user = widget.firebase.currentUser;
      final active = user != null && widget.library.uid == user.uid;
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Account & sync',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(widget.library.status.label),
            Text(user?.email ?? 'Guest mode'),
            const SizedBox(height: 12),
            if (!widget.firebase.isInitialized)
              const Text(
                'Firebase is unavailable. Your checklists are saved on this device.',
              ),
            if (!active) ...[
              const Text(
                'Google sign-in moves guest checklists into your account and uploads notice details and progress. Photos stay on this device.',
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _act(() async {
                        await widget.initializeFirebase().timeout(
                          const Duration(seconds: 5),
                          onTimeout: () {},
                        );
                        if (!widget.firebase.isInitialized) {
                          _message = 'Google sign-in needs Firebase configuration for this Android build. Your checklists are saved on this device.';
                          return;
                        }
                        final signedIn = widget.firebase.currentUser;
                        final result = signedIn == null
                            ? await widget.firebase.signInWithGoogle()
                            : null;
                        final account = signedIn ?? result?.user;
                        if (account != null) {
                          await widget.library.selectAccount(
                            account.uid,
                            optIn: true,
                          );
                        } else {
                          _message =
                              result?.status == AuthActionStatus.cancelled
                              ? 'Sign-in canceled.'
                              : 'Google sign-in is unavailable. Check Firebase configuration.';
                        }
                      }),
                child: Text(
                  user == null ? 'Continue with Google' : 'Enable sync',
                ),
              ),
            ],
            if (active)
              FilledButton.tonal(
                onPressed: _busy ? null : () => _act(widget.library.sync),
                child: const Text('Retry sync'),
              ),
            if (user != null)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _act(() async {
                        await widget.firebase.signOut();
                        await widget.library.selectAccount(null);
                      }),
                child: const Text('Sign out'),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_message case final String message) Text(message),
          ],
        ),
      );
    },
  );
}
