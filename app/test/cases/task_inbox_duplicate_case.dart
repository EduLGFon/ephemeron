import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = newTestDb());
  tearDown(() => db.close());

  test(
    'duplicateTask copies fields, tags and subtasks without touching source',
    () async {
      final repo = TaskRepository(db);
      final list = await repo.createList('Work');
      final parent = await repo.createTask(
        title: 'Parent',
        listId: list,
        notes: 'details',
        priority: 3,
        dueDate: '2026-05-01',
        plannedDate: '2026-04-30',
        dueTime: 540,
        durationMin: 45,
        pinned: true,
        tags: const ['urgent', 'home'],
      );
      final childA = await repo.createTask(
        title: 'Child A',
        listId: list,
        parentId: parent,
      );
      final childB = await repo.createTask(
        title: 'Child B',
        listId: list,
        parentId: parent,
      );

      final copyId = await repo.duplicateTask(parent);
      expect(copyId, isNot(parent));

      final copy = await (db.select(
        db.tasks,
      )..where((t) => t.id.equals(copyId))).getSingle();
      expect(copy.title, 'Parent');
      expect(copy.notes, 'details');
      expect(copy.priority, 3);
      expect(copy.dueDate, '2026-05-01');
      expect(copy.plannedDate, '2026-04-30');
      expect(copy.dueTime, 540);
      expect(copy.durationMin, 45);
      expect(copy.pinned, isTrue);
      expect(copy.listId, list);
      expect(copy.parentId, isNull);
      expect(copy.completedAt, isNull);
      expect(copy.deletedAt, isNull);
      expect(copy.dirty, isTrue);

      final copiedChildren = await (db.select(
        db.tasks,
      )..where((t) => t.parentId.equals(copyId))).get();
      expect(
        copiedChildren.map((t) => t.title),
        containsAll(['Child A', 'Child B']),
      );
      final copiedIds = copiedChildren.map((t) => t.id).toList();
      expect(copiedIds.contains(childA), isFalse);
      expect(copiedIds.contains(childB), isFalse);

      final copiedTags = await (db.select(
        db.taskTags,
      )..where((tt) => tt.taskId.equals(copyId))).get();
      expect(copiedTags, hasLength(2));

      final original = await (db.select(
        db.tasks,
      )..where((t) => t.id.equals(parent))).getSingle();
      expect(original.title, 'Parent');
      final originalChildren = await (db.select(
        db.tasks,
      )..where((t) => t.parentId.equals(parent))).get();
      expect(originalChildren.map((t) => t.id), containsAll([childA, childB]));

      final creates = await (db.select(
        db.outbox,
      )..where((o) => o.entity.equals('task') & o.op.equals('create'))).get();
      expect(
        creates.map((o) => o.entityId),
        containsAll([copyId, ...copiedChildren.map((t) => t.id)]),
      );
    },
  );

  test('duplicateTask can retarget the list and skip subtasks', () async {
    final repo = TaskRepository(db);
    final source = await repo.createList('Source');
    final target = await repo.createList('Target');
    final parent = await repo.createTask(title: 'Parent', listId: source);
    final subtask = await repo.createTask(
      title: 'Subtask',
      listId: source,
      parentId: parent,
    );

    final copy = await repo.duplicateTask(
      parent,
      listId: target,
      includeSubtasks: false,
    );
    final copyRow = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(copy))).getSingle();
    expect(copyRow.listId, target);
    expect(
      await (db.select(db.tasks)..where((t) => t.parentId.equals(copy))).get(),
      isEmpty,
    );

    final subtaskCopy = await repo.duplicateTask(
      subtask,
      includeSubtasks: false,
    );
    final subtaskRow = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(subtaskCopy))).getSingle();
    expect(subtaskRow.parentId, parent);
    expect(subtaskRow.title, 'Subtask');
  });

  test('duplicateTask starts a fresh recurring series', () async {
    final repo = TaskRepository(db);
    final id = await repo.createTask(
      title: 'Daily',
      dueDate: '2026-05-01',
      rrule: 'FREQ=DAILY',
    );
    final copy = await repo.duplicateTask(id);
    final row = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(copy))).getSingle();
    expect(row.rrule, 'FREQ=DAILY');
    expect(row.seriesId, copy);
    expect(row.recurrenceKey, '2026-05-01');
  });

  test('duplicateList copies the list with its tasks and subtasks', () async {
    final repo = TaskRepository(db);
    final source = await repo.createList('Project', color: '#112233');
    final first = await repo.createTask(
      title: 'One',
      listId: source,
      tags: const ['work'],
    );
    await repo.createTask(title: 'Sub', listId: source, parentId: first);
    await repo.createTask(title: 'Two', listId: source);

    final copyId = await repo.duplicateList(source, name: 'Project copy');
    expect(copyId, isNot(source));

    final newList = await (db.select(
      db.taskLists,
    )..where((l) => l.id.equals(copyId))).getSingle();
    expect(newList.name, 'Project copy');
    expect(newList.color, '#112233');
    expect(newList.deletedAt, isNull);

    final copied = await (db.select(
      db.tasks,
    )..where((t) => t.listId.equals(copyId))).get();
    expect(copied.map((t) => t.title), containsAll(['One', 'Two', 'Sub']));
    final copyOne = copied.firstWhere((t) => t.title == 'One');
    final copySub = copied.firstWhere((t) => t.title == 'Sub');
    expect(copySub.parentId, copyOne.id);

    final listCreates =
        await (db.select(db.outbox)..where(
              (o) => o.entity.equals('task_list') & o.op.equals('create'),
            ))
            .get();
    expect(listCreates.map((o) => o.entityId), contains(copyId));
  });

  test('duplicating a missing task or list fails', () async {
    final repo = TaskRepository(db);
    expect(repo.duplicateTask('no-such-task'), throwsArgumentError);
    expect(repo.duplicateList('no-such-list'), throwsArgumentError);
  });

  test('inboxTasks keeps only unlisted open tasks', () async {
    final repo = TaskRepository(db);
    // No list exists yet, so this task stays in the Inbox.
    final unlisted = await repo.createTask(title: 'Unlisted');
    final list = await repo.createList('Work');
    final listed = await repo.createTask(title: 'Listed', listId: list);
    final subtask = await repo.createTask(title: 'Subtask', parentId: unlisted);

    final inbox = inboxTasks(await repo.watchOpen().first);
    expect(inbox.map((t) => t.id), contains(unlisted));
    expect(inbox.map((t) => t.id), isNot(contains(listed)));
    expect(inbox.map((t) => t.id), isNot(contains(subtask)));
  });
}
