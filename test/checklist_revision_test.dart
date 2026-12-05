import 'package:flutter_test/flutter_test.dart';
import 'package:notice_sathi/checklist.dart';
import 'package:notice_sathi/demo_notices.dart';
import 'package:notice_sathi/services/notice_engine.dart';

void main() {
  test('Preserves checked unchanged task and adds receipt unchecked', () {
    final original = Checklist(demoOriginal, {});
    final task = original.tasks.single;
    final checked = original.toggle(task.id, true);
    final updated = checked.apply(
      demoRevision(checked.notice, mismatch: false),
      expectedVersion: checked.version,
    );
    expect(updated.notice.deadline, '१५ मंसिर');
    expect(updated.tasks.first.id, task.id);
    expect(updated.completed, {task.id});
    expect(updated.history.single.checked, {task.id});
  });

  test('Deadline repeated in task text does not reset progress', () {
    const before = NoticeDraft('Demo registration', [
      'Submit ID by १२ मंसिर',
    ], deadline: '१२ मंसिर');
    const after = NoticeDraft('Demo registration', [
      'Submit ID by १५ मंसिर',
      'Submit receipt',
    ], deadline: '१५ मंसिर');
    final original = Checklist(before, {});
    final checked = original.toggle(original.tasks.single.id, true);
    final change = NoticeRevision(before, after);
    final updated = checked.apply(change, expectedVersion: checked.version);
    expect(change.added, ['Submit receipt']);
    expect(change.removed, isEmpty);
    expect(updated.tasks.first.text, 'Submit ID by १५ मंसिर');
    expect(updated.completed, {original.tasks.single.id});
  });

  test('Rejects an uncertain revision and keeps current checklist', () {
    final original = Checklist(demoOriginal, {});
    expect(
      original.apply(
        demoRevision(original.notice, mismatch: true),
        expectedVersion: original.version,
      ),
      same(original),
    );
  });

  test('Applying the same revision again leaves history and IDs alone', () {
    final original = Checklist(demoOriginal, {});
    final revision = demoRevision(original.notice, mismatch: false);
    final updated = original.apply(revision, expectedVersion: original.version);
    expect(
      updated.apply(revision, expectedVersion: original.version),
      same(updated),
    );
    expect(
      updated.apply(
        demoRevision(updated.notice, mismatch: false),
        expectedVersion: updated.version,
      ),
      same(updated),
    );
  });

  test('Merges offline progress without rolling back an accepted revision', () {
    final original = Checklist(demoOriginal, {});
    final updated = original.apply(
      demoRevision(original.notice, mismatch: false),
      expectedVersion: original.version,
    );
    final edited = original.toggle(original.tasks.single.id, true);
    final merged = edited.merge(updated);
    expect(merged.version, updated.version);
    expect(merged.history, updated.history);
    expect(merged.completed, {original.tasks.single.id});
  });
}
