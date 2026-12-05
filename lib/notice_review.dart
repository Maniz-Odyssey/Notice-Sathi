import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'checklist.dart';
import 'demo_notices.dart';
import 'services/device_store.dart';
import 'services/gemini_service.dart';
import 'services/notice_engine.dart';
import 'services/pdf_download.dart';

class NoticeReviewPage extends StatefulWidget {
  const NoticeReviewPage({
    super.key,
    required this.store,
    required this.engine,
    required this.onSave,
    this.previous,
    this.textOnly = false,
  });

  final DeviceStore store;
  final NoticeEngine? engine;
  final Checklist? previous;
  final bool textOnly;
  final Future<bool> Function(NoticeDraft, NoticeRevision?) onSave;

  @override
  State<NoticeReviewPage> createState() => _NoticeReviewPageState();
}

class _NoticeReviewPageState extends State<NoticeReviewPage> {
  final _text = TextEditingController();
  final _link = TextEditingController();
  GeminiAttachment? _photo;
  NoticeDraft? _draft;
  NoticeRevision? _revision;
  bool _useLink = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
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
          () => _error =
              error.message ?? 'Android could not open the photo picker.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read({String? savedLink}) => _run(() async {
    final engine = widget.engine;
    if (engine == null) {
      throw const NoticeFailure(
        'Set up Gemini or download Gemma in AI settings.',
      );
    }
    NoticeInput input;
    if (widget.textOnly) {
      final text = _text.text.trim();
      if (text.isEmpty) {
        throw const NoticeFailure('Paste the notice text first.');
      }
      input = NoticeInput(text);
    } else if (_useLink || savedLink != null) {
      final url = publicPdfUri(savedLink ?? _link.text).toString();
      input = NoticeInput('', await downloadPdf(url), url);
    } else {
      final photo = _photo;
      if (photo == null) {
        throw const NoticeFailure('Choose one photo of the notice first.');
      }
      input = NoticeInput('', photo);
    }
    final previous = widget.previous;
    final revision = previous == null
        ? null
        : await engine.compare(previous.notice, input);
    final draft = revision?.next ?? await engine.extract(input);
    if (mounted) {
      setState(() {
        _draft = draft;
        _revision = revision;
      });
    }
  });

  void _demo(bool mismatch) {
    final previous = widget.previous;
    if (previous == null) {
      setState(() => _draft = demoOriginal);
    } else {
      final result = demoRevision(previous.notice, mismatch: mismatch);
      setState(() {
        _draft = result.next;
        _revision = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final previous = widget.previous;
    final draft = _draft;
    final revision = _revision;
    final title = draft == null
        ? (previous == null ? 'Add a notice' : 'Check for updates')
        : (revision == null ? 'Review checklist' : 'Review changes');
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (draft == null) ...[
              Text(
                previous == null
                    ? 'From notice to checklist'
                    : previous.notice.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              if (previous?.notice.demo == true) ...[
                const Text('Demo data · Manual check'),
                FilledButton(
                  onPressed: () => _demo(false),
                  child: const Text('Check demo revision'),
                ),
                OutlinedButton(
                  onPressed: () => _demo(true),
                  child: const Text('Check mismatched demo'),
                ),
              ] else ...[
                if (widget.textOnly) ...[
                  const Text(
                    'Offline mode supports pasted text. Photos and PDF links require Gemini.',
                  ),
                  TextField(
                    controller: _text,
                    minLines: 4,
                    maxLines: 10,
                    maxLength: 3500,
                    decoration: const InputDecoration(
                      labelText: 'Paste notice text',
                    ),
                  ),
                ] else ...[
                  if (previous?.notice.source case final String source)
                    NoticeCard(
                      children: [
                        const Text('Saved source link'),
                        SelectableText(source),
                        FilledButton.tonal(
                          onPressed: _busy
                              ? null
                              : () => _read(savedLink: source),
                          child: const Text('Recheck saved source'),
                        ),
                      ],
                    ),
                  const Text('A photo or PDF you read here is sent to Gemini.'),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.photo_outlined),
                        label: Text('Photo'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.link),
                        label: Text('PDF link'),
                      ),
                    ],
                    selected: {_useLink},
                    onSelectionChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _useLink = value.single;
                            _error = null;
                          }),
                  ),
                  const SizedBox(height: 12),
                  NoticeCard(
                    children: [
                      if (_useLink) ...[
                        TextField(
                          controller: _link,
                          enabled: !_busy,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Official notice link',
                            hintText: 'https://…/notice.pdf',
                          ),
                        ),
                        const Text(
                          'Use a public HTTPS link to a direct PDF. You can switch to Photo for other links.',
                        ),
                      ] else ...[
                        if (_photo case final GeminiAttachment photo)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              photo.bytes,
                              height: 250,
                              fit: BoxFit.contain,
                            ),
                          ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  final picked = await widget.store
                                      .pickNotice();
                                  if (mounted && picked != null) {
                                    setState(() => _photo = picked);
                                  }
                                }),
                          label: Text(
                            _photo == null ? 'Choose photo' : 'Replace photo',
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
                FilledButton(
                  onPressed: _busy ? null : _read,
                  child: Text(
                    previous == null ? 'Read notice' : 'Review changes',
                  ),
                ),
                if (previous == null)
                  TextButton(
                    onPressed: _busy ? null : () => _demo(false),
                    child: const Text('Try demo notice'),
                  ),
              ],
            ] else ...[
              if (revision == null) ...[
                NoticeHeader(draft),
                const SizedBox(height: 12),
                for (final task in draft.tasks)
                  ListTile(
                    leading: const Icon(Icons.check_box_outline_blank),
                    title: Text(task),
                  ),
                if (draft.tasks.isEmpty)
                  const Text('No readable requirements were found.'),
              ] else ...[
                NoticeCard(
                  children: [
                    Text(
                      'What changed for you',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(revision.message),
                  ],
                ),
                if (revision.supported) ...[
                  for (final (label, before, after) in [
                    (
                      'Submission deadline',
                      revision.previous.deadline,
                      draft.deadline,
                    ),
                    ('Venue', revision.previous.venue, draft.venue),
                    (
                      'Submission details',
                      revision.previous.submission,
                      draft.submission,
                    ),
                    ('Next action', revision.previous.action, draft.action),
                  ])
                    if (before != after)
                      NoticeCard(
                        children: [
                          Text(
                            label,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text('Before · ${before ?? 'Unavailable'}'),
                          if (label == 'Submission deadline' &&
                              revision.previous.deadlineLine != null)
                            Text(revision.previous.deadlineLine!),
                          if (label == 'Venue' &&
                              revision.previous.venueLine != null)
                            Text(revision.previous.venueLine!),
                          if (label == 'Submission details' &&
                              revision.previous.submissionLine != null)
                            Text(revision.previous.submissionLine!),
                          Text('After · ${after ?? 'Unavailable'}'),
                          if (label == 'Submission deadline' &&
                              draft.deadlineLine != null)
                            Text(draft.deadlineLine!),
                          if (label == 'Venue' && draft.venueLine != null)
                            Text(draft.venueLine!),
                          if (label == 'Submission details' &&
                              draft.submissionLine != null)
                            Text(draft.submissionLine!),
                        ],
                      ),
                  for (final task in revision.added)
                    ListTile(
                      title: Text(task),
                      subtitle: const Text('New requirement'),
                    ),
                  for (final task in revision.removed)
                    ListTile(
                      title: Text(task),
                      subtitle: const Text('Removed requirement'),
                    ),
                  if (revision.evidence case final String evidence)
                    NoticeCard(
                      children: [
                        const Text('Revision evidence'),
                        Text(evidence),
                      ],
                    ),
                ],
              ],
              if (revision == null || revision.supported)
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          if (!await widget.onSave(draft, revision)) {
                            throw const NoticeFailure(
                              'The checklist could not be saved or has changed. Reopen it and retry.',
                            );
                          }
                          if (mounted) Navigator.pop(this.context);
                        }),
                  child: Text(
                    revision == null ? 'Save checklist' : 'Apply changes',
                  ),
                ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _draft = null;
                        _revision = null;
                        _error = null;
                      }),
                child: const Text('Back to notice'),
              ),
            ],
            if (_busy) ...[
              const LinearProgressIndicator(),
              const Text('Working on the notice…'),
            ],
            if (_error case final String error)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}

class NoticeCard extends StatelessWidget {
  const NoticeCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    color: Theme.of(context).colorScheme.surfaceContainerLowest,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) const SizedBox(height: 8),
            child,
          ],
        ],
      ),
    ),
  );
}

class NoticeHeader extends StatelessWidget {
  const NoticeHeader(this.notice, {super.key});
  final NoticeDraft notice;

  @override
  Widget build(BuildContext context) => NoticeCard(
    children: [
      if (notice.demo) const Text('Demo data'),
      Text(notice.title, style: Theme.of(context).textTheme.headlineSmall),
      if (notice.event case final String event) Text(event),
      Text(
        'Deadline · ${notice.deadline ?? 'Missing or unreadable'}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (notice.deadlineLine case final String line)
        DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(line, locale: const Locale('ne')),
          ),
        ),
      Text('Next action · ${notice.action ?? 'Missing or unreadable'}'),
      if (notice.venue case final String venue) Text('Venue · $venue'),
      Text('Submission · ${notice.submission ?? 'Missing or unreadable'}'),
      if (notice.source case final String source) SelectableText(source),
    ],
  );
}
