import 'dart:convert';
import 'dart:math';

import 'services/notice_engine.dart';

String newId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
}

class ChecklistTask {
  const ChecklistTask(this.id, this.text);
  final String id;
  final String text;
  Map<String, String> toJson() => {'id': id, 'text': text};
}

class TaskProgress {
  const TaskProgress(this.checked, this.clock);
  final bool checked;
  final int clock;
  Map<String, Object> toJson() => {'checked': checked, 'clock': clock};
}

class RevisionRecord {
  const RevisionRecord(
    this.id,
    this.previousId,
    this.previous,
    this.tasks,
    this.checked,
    this.summary,
    this.evidence,
    this.acceptedAt,
  );
  final String id, previousId, summary;
  final NoticeDraft previous;
  final List<ChecklistTask> tasks;
  final Set<String> checked;
  final String? evidence;
  final int acceptedAt;

  factory RevisionRecord.fromJson(Map<dynamic, dynamic> json) => RevisionRecord(
    json['id'] as String,
    json['previousId'] as String,
    NoticeDraft.fromJson(json['previous']),
    _readTasks(json['tasks']),
    (json['checked'] as List).cast<String>().toSet(),
    json['summary'] as String,
    json['evidence'] as String?,
    json['acceptedAt'] as int,
  );

  Map<String, dynamic> toJson({bool includePhoto = true}) => {
    'id': id,
    'previousId': previousId,
    'previous': previous.toJson(includePhoto: includePhoto),
    'tasks': tasks.map((task) => task.toJson()).toList(),
    'checked': checked.toList(),
    'summary': summary,
    'evidence': evidence,
    'acceptedAt': acceptedAt,
  };
}

List<ChecklistTask> _readTasks(Object? value) => (value as List).map((task) {
  final data = task as Map;
  return ChecklistTask(data['id'] as String, data['text'] as String);
}).toList();

class Checklist {
  Checklist._(
    this.id,
    this.version,
    this.notice,
    this.tasks,
    this.progress,
    this.history,
  );

  factory Checklist(NoticeDraft notice, Set<String> completed) {
    final id = newId();
    final tasks = [
      for (final text in notice.tasks) ChecklistTask(newId(), text),
    ];
    return Checklist._(id, id, notice, tasks, {
      for (final task in tasks)
        if (completed.contains(taskKey(task.text)))
          task.id: const TaskProgress(true, 0),
    }, []);
  }

  final String id, version;
  final NoticeDraft notice;
  final List<ChecklistTask> tasks;
  final Map<String, TaskProgress> progress;
  final List<RevisionRecord> history;

  Set<String> get completed => {
    for (final task in tasks)
      if (progress[task.id]?.checked == true) task.id,
  };

  factory Checklist.fromJson(Map<String, dynamic> json) {
    final notice = NoticeDraft.fromJson(json['notice']);
    if (json['id'] == null) {
      return Checklist(
        notice,
        (json['completed'] as List).whereType<String>().toSet(),
      );
    }
    return Checklist._(
      json['id'] as String,
      json['version'] as String,
      notice,
      _readTasks(json['tasks']),
      (json['progress'] as Map).map(
        (key, value) => MapEntry(
          key as String,
          TaskProgress(value['checked'] as bool, value['clock'] as int),
        ),
      ),
      (json['history'] as List)
          .cast<Map>()
          .map(RevisionRecord.fromJson)
          .toList(),
    );
  }

  Checklist apply(NoticeRevision revision, {required String expectedVersion}) {
    if (version != expectedVersion || !revision.supported) return this;
    final next = revision.next;
    // An already accepted version may be presented again as an older notice.
    if (next.sourceDigest != null && next.sourceDigest == notice.sourceDigest) {
      return this;
    }
    if (history.any(
      (entry) =>
          _sameNotice(entry.previous, next) ||
          (next.sourceDigest != null &&
              entry.previous.sourceDigest == next.sourceDigest),
    )) {
      return this;
    }
    final nextVersion = newId();
    final existing = {
      for (final task in tasks)
        requirementKey(task.text, notice.deadline): task,
    };
    return Checklist._(
      id,
      nextVersion,
      next,
      [
        for (final task in next.tasks)
          ChecklistTask(
            existing.remove(requirementKey(task, next.deadline))?.id ?? newId(),
            task,
          ),
      ],
      progress,
      [
        ...history,
        RevisionRecord(
          nextVersion,
          version,
          notice,
          tasks,
          completed,
          revision.summary,
          revision.evidence,
          DateTime.now().microsecondsSinceEpoch,
        ),
      ],
    );
  }

  bool _sameNotice(NoticeDraft a, NoticeDraft b) {
    final keys = a.tasks.map(taskKey).toSet();
    return a.deadline == b.deadline &&
        a.venue == b.venue &&
        a.submission == b.submission &&
        a.action == b.action &&
        keys.length == b.tasks.length &&
        b.tasks.map(taskKey).every(keys.contains);
  }

  Checklist toggle(String taskId, bool checked) {
    if (!tasks.any((task) => task.id == taskId)) return this;
    final now = DateTime.now().microsecondsSinceEpoch;
    final clock = max(now, (progress[taskId]?.clock ?? 0) + 1);
    return Checklist._(id, version, notice, tasks, {
      ...progress,
      taskId: TaskProgress(checked, clock),
    }, history);
  }

  RevisionRecord? get currentRevision =>
      history.where((entry) => entry.id == version).firstOrNull;

  bool _descendsFrom(String ancestor) {
    final parents = {
      for (final revision in history) revision.id: revision.previousId,
    };
    final visited = <String>{};
    var current = version;
    while (visited.add(current)) {
      final parent = parents[current];
      if (parent == null) return false;
      if (parent == ancestor) return true;
      current = parent;
    }
    return false;
  }

  Checklist merge(Checklist other) {
    final localTime = currentRevision?.acceptedAt ?? 0;
    final remoteTime = other.currentRevision?.acceptedAt ?? 0;
    final preferLocal =
        version == other.version ||
        _descendsFrom(other.version) ||
        (!other._descendsFrom(version) &&
            (localTime > remoteTime ||
                (localTime == remoteTime &&
                    version.compareTo(other.version) >= 0)));
    final winner = preferLocal ? this : other;
    final merged = {...progress};
    for (final entry in other.progress.entries) {
      final local = merged[entry.key];
      if (local == null ||
          entry.value.clock > local.clock ||
          (entry.value.clock == local.clock && entry.value.checked)) {
        merged[entry.key] = entry.value;
      }
    }
    final revisions =
        {
          for (final entry in other.history) entry.id: entry,
          for (final entry in history) entry.id: entry,
        }.values.toList()..sort((a, b) {
          final order = a.acceptedAt.compareTo(b.acceptedAt);
          return order == 0 ? a.id.compareTo(b.id) : order;
        });
    return Checklist._(
      id,
      winner.version,
      winner.notice,
      winner.tasks,
      merged,
      revisions,
    );
  }

  Map<String, dynamic> toJson({bool includePhoto = true}) => {
    'id': id,
    'version': version,
    'notice': notice.toJson(includePhoto: includePhoto),
    'tasks': tasks.map((task) => task.toJson()).toList(),
    'progress': {
      for (final key in progress.keys.toList()..sort())
        key: progress[key]!.toJson(),
    },
    'history': history
        .map((entry) => entry.toJson(includePhoto: includePhoto))
        .toList(),
  };
}
