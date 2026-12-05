import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'services/device_store.dart';
import 'services/gemini_service.dart';
import 'services/notice_engine.dart';
import 'services/offline_notice_engine.dart';

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({
    super.key,
    required this.store,
    required this.gemini,
    required this.current,
    required this.firstLaunch,
    required this.onSaved,
    this.initialKey = '',
  });

  final DeviceStore store;
  final GeminiService Function({required String apiKey, String? model}) gemini;
  final Map<String, dynamic> current;
  final bool firstLaunch;
  final String initialKey;
  final ValueChanged<Map<String, dynamic>> onSaved;

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late final _key = TextEditingController(text: widget.initialKey);
  late final Map<String, dynamic> _settings = {...widget.current};
  late String? _selection = widget.firstLaunch ? 'gemini' : null;
  late String _selectedModel = _initialModel();
  late List<({String id, String label})> _models = _initialModels();
  String? _error;
  bool _hidden = true;
  bool _busy = false;
  bool _downloading = false;
  bool _cancelling = false;
  bool _checkingModel = false;
  Map<String, dynamic>? _modelStatus;

  String _initialModel() {
    final saved = _settings['model'];
    if (saved is String && saved.trim().isNotEmpty) return saved.trim();
    return GeminiService.defaultModel;
  }

  List<({String id, String label})> _initialModels() {
    final list = [...GeminiService.curatedModels];
    if (!list.any((m) => m.id == _selectedModel)) {
      list.add((id: _selectedModel, label: _selectedModel));
    }
    return list;
  }

  String? get _activeKey {
    final typed = _key.text.trim();
    if (typed.isNotEmpty) return typed;
    final saved = _settings['key'];
    if (saved is String && saved.trim().isNotEmpty) return saved.trim();
    return null;
  }

  Future<void> _refreshModels() => _action(() async {
    final key = _activeKey;
    if (key == null) {
      setState(() => _error = 'Enter your Gemini API key first.');
      return;
    }
    final service = widget.gemini(apiKey: key, model: _selectedModel);
    try {
      final result = await service.listModels();
      if (!mounted) return;
      if (result.errorMessage != null) {
        setState(() => _error = result.errorMessage);
        return;
      }
      final knownLabels = {
        for (final entry in GeminiService.curatedModels) entry.id: entry.label,
      };
      final merged = <({String id, String label})>[
        for (final entry in GeminiService.curatedModels)
          if (result.models.isEmpty || result.models.contains(entry.id)) entry,
        for (final id in result.models)
          if (!knownLabels.containsKey(id)) (id: id, label: id),
      ];
      if (!merged.any((m) => m.id == _selectedModel)) {
        merged.insert(0, (
          id: _selectedModel,
          label: knownLabels[_selectedModel] ?? _selectedModel,
        ));
      }
      setState(() => _models = merged);
    } finally {
      service.dispose();
    }
  });

  Widget _buildModelSelector() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DropdownButtonFormField<String>(
        initialValue: _selectedModel,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Gemini model'),
        items: [
          for (final model in _models)
            DropdownMenuItem<String>(
              value: model.id,
              child: Text(model.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value != null) setState(() => _selectedModel = value);
              },
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : _refreshModels,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Load models from API'),
        ),
      ),
    ],
  );

  int _mb(String field) =>
      ((_modelStatus?[field] as int? ?? 0) / 1000000).floor();

  Future<void> _readModelStatus() async {
    final status = await DeviceStore.channel.invokeMapMethod<String, dynamic>(
      'modelStatus',
    );
    if (mounted) setState(() => _modelStatus = status);
  }

  Future<void> _cancelDownload() async {
    setState(() => _cancelling = true);
    await DeviceStore.channel.invokeMethod<void>('modelCancel');
  }

  Future<void> _prepareOffline() => _action(() async {
    if (_modelStatus?['installed'] != true) {
      setState(() => _downloading = true);
      final timer = Timer.periodic(const Duration(milliseconds: 400), (
        _,
      ) async {
        try {
          await _readModelStatus();
        } on PlatformException {
          // The download operation reports terminal errors.
        }
      });
      try {
        await DeviceStore.channel.invokeMethod<void>('modelDownload');
      } finally {
        timer.cancel();
        if (mounted) {
          setState(() {
            _downloading = false;
            _cancelling = false;
          });
          await _readModelStatus();
        }
      }
    }
    if (!mounted) return;
    setState(() => _checkingModel = true);
    try {
      final engine = OfflineNoticeEngine();
      final demo = await engine.extract(
        const NoticeInput(
          'Demo notice: Library registration. Submit the application by Monday.',
        ),
      );
      final revision = await engine.compare(
        demo,
        const NoticeInput(
          'Demo notice: Library registration. The deadline for submitting the application moved from Monday to Friday.',
        ),
      );
      if (!demo.tasks.any((task) => taskKey(task).contains('monday')) ||
          !revision.added.any((task) => taskKey(task).contains('friday')) ||
          revision.next.tasks.any((task) => taskKey(task).contains('monday'))) {
        throw const NoticeFailure(
          'Gemma ran, but could not complete the demo checklist and revision check.',
        );
      }
      await _save({..._settings, 'mode': 'offline'});
    } finally {
      if (mounted) setState(() => _checkingModel = false);
    }
  });

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _action(Future<void> Function() operation) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } on NoticeFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.message ?? 'Device storage is unavailable.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify([String? savedKey]) => _action(() async {
    final key = savedKey ?? _key.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'Enter your Gemini API key.');
      return;
    }
    final service = widget.gemini(apiKey: key, model: _selectedModel);
    try {
      final response = await service.testConnection();
      if (!mounted) return;
      if (!response.ok) {
        setState(() => _error = response.errorMessage);
        return;
      }
      await _save({
        ..._settings,
        'key': key,
        'mode': 'gemini',
        'model': _selectedModel,
      });
    } finally {
      service.dispose();
    }
  });

  Future<void> _save(Map<String, dynamic> settings) async {
    if (!mounted) return;
    await widget.store.write('settings', jsonEncode(settings));
    if (!mounted) return;
    widget.onSaved(settings);
    if (!widget.firstLaunch) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.firstLaunch ? 'Set up Notice Saathi' : 'AI settings',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!widget.firstLaunch) ...[
            Text(
              'Choose how to read notices',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _selection = 'gemini';
                      _hidden = true;
                      _error = null;
                    }),
              child: const Text('Use Gemini API'),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () {
                      setState(() {
                        _selection = 'offline';
                        _key.clear();
                      });
                      _action(_readModelStatus);
                    },
              child: const Text('Run offline'),
            ),
            if (_selection == null &&
                _settings['mode'] == 'gemini' &&
                _settings['key'] is String &&
                (_settings['key'] as String).trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Gemini model',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              _buildModelSelector(),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _verify(_settings['key'] as String),
                child: const Text('Verify and save model'),
              ),
            ],
          ],
          if (_selection == 'gemini') ...[
            Text(
              'Connect Gemini',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Sign in to Google AI Studio and create a Gemini API key. '
              'Copy the key, paste it below, and tap Verify and continue.',
            ),
            const SizedBox(height: 8),
            const Text(
              'Gemini needs internet. Notice text, photos and PDFs you analyze are sent to Gemini.',
            ),
            TextButton(
              onPressed: _busy ? null : () => _action(widget.store.openKeyPage),
              child: const Text('Get a key in Google AI Studio'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _key,
              enabled: !_busy,
              obscureText: _hidden,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Gemini API key',
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Show key' : 'Hide key',
                  onPressed: () => setState(() => _hidden = !_hidden),
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildModelSelector(),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _verify,
              child: const Text('Verify and continue'),
            ),
            if (_settings['key'] case final String savedKey)
              TextButton(
                onPressed: _busy ? null : () => _verify(savedKey),
                child: const Text('Verify saved Gemini key'),
              ),
          ],
          if (_selection == 'offline') ...[
            const Text('Gemma 3 1B IT · LiteRT-LM'),
            const Text(
              'The first download needs internet. Once setup passes, pasted notice text works in airplane mode. '
              'Photos, PDFs and URLs are unavailable in offline mode.',
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _action(
                      () => DeviceStore.channel.invokeMethod<void>(
                        'openModelTerms',
                      ),
                    ),
              child: const Text('Gemma terms'),
            ),
            if (_modelStatus != null) ...[
              Text('Model size: ${_mb('downloadBytes')} MB'),
              Text('Available storage: ${_mb('availableBytes')} MB'),
              if (_modelStatus?['installed'] != true)
                Text(
                  'Space for model and runtime cache: about ${_mb('requiredFreeBytes')} MB',
                ),
              if (_modelStatus?['supported'] == false)
                const Text(
                  'Offline analysis requires an ARM64 Android device.',
                ),
              if (_modelStatus?['supported'] == true)
                FilledButton(
                  onPressed: _busy ? null : _prepareOffline,
                  child: Text(
                    _modelStatus?['installed'] == true
                        ? 'Verify model and continue'
                        : _error == null
                        ? 'Download model'
                        : 'Retry download',
                  ),
                ),
              if (_modelStatus?['installed'] == true && !widget.firstLaunch)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _action(() async {
                          await DeviceStore.channel.invokeMethod<void>(
                            'modelRemove',
                          );
                          await _readModelStatus();
                        }),
                  child: const Text('Remove downloaded model'),
                ),
            ],
            if (_modelStatus == null && _error != null)
              TextButton(
                onPressed: _busy ? null : () => _action(_readModelStatus),
                child: const Text('Retry model setup'),
              ),
            if (_downloading) ...[
              LinearProgressIndicator(
                value:
                    ((_modelStatus?['downloadedBytes'] as int? ?? 0) /
                            (_modelStatus?['downloadBytes'] as int? ?? 1))
                        .clamp(0, 1)
                        .toDouble(),
              ),
              Text(
                '${_mb('downloadedBytes')} of ${_mb('downloadBytes')} MB downloaded',
              ),
              TextButton(
                onPressed: _cancelling ? null : _cancelDownload,
                child: Text(
                  _cancelling ? 'Canceling download…' : 'Cancel download',
                ),
              ),
            ],
            if (_checkingModel)
              const Text(
                'Running demo extraction and revision comparison. The first run can take a few minutes.',
              ),
          ],
          if (!widget.firstLaunch && _settings['key'] != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _action(() => _save({..._settings, 'key': null})),
              child: const Text('Remove saved Gemini key'),
            ),
          if (_busy && !_downloading) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
  );
}
