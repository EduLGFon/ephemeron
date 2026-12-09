import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart'
    show QuickAddKind;
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart'
    show quickCreateRequestProvider;
import 'package:ephemeron/features/tasks/presentation/task_lists_screen.dart';
import 'package:ephemeron/features/tasks/presentation/tasks_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = newTestDb();
    SharedPreferences.setMockInitialValues(<String, Object>{
      'tasks.sort': 'due',
      'lists.sort': 'custom',
    });
  });
  tearDown(() => db.close());

  Future<int> rowCount(String table) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS c FROM $table')
        .getSingle();
    return row.read<int>('c');
  }

  test(
    'duplicateTask copies every field, exact tags, exact children and outbox',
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
        plannedStart: '2026-04-30T09:00',
        plannedEnd: '2026-04-30T10:30',
        dueTime: 540,
        durationMin: 45,
        pinned: true,
        tags: const ['urgent', 'home'],
      );
      await repo.updateTask(
        parent,
        wontDo: true,
        sortOrder: 7,
        alarmPreset: () => 'morning',
        reminders: () => '[60]',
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
      for (final (id, order) in [(childA, 2), (childB, 5)]) {
        await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
          TasksCompanion(sortOrder: Value(order)),
        );
      }
      final tagRows = await db.select(db.tags).get();
      final expectedTags = {
        tagRows.firstWhere((t) => t.name == 'urgent').id,
        tagRows.firstWhere((t) => t.name == 'home').id,
      };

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
      expect(copy.plannedStart, '2026-04-30T09:00');
      expect(copy.plannedEnd, '2026-04-30T10:30');
      expect(copy.dueTime, 540);
      expect(copy.durationMin, 45);
      expect(copy.pinned, isTrue);
      expect(copy.wontDo, isTrue);
      expect(copy.sortOrder, 7);
      expect(copy.alarmPreset, 'morning');
      expect(copy.reminders, '[60]');
      expect(copy.listId, list);
      expect(copy.parentId, isNull);
      expect(copy.completedAt, isNull);
      expect(copy.deletedAt, isNull);
      expect(copy.remoteId, isNull);
      expect(copy.remoteEtag, isNull);
      expect(copy.dirty, isTrue);

      final copiedTags = await (db.select(
        db.taskTags,
      )..where((tt) => tt.taskId.equals(copyId))).get();
      expect(copiedTags.map((t) => t.tagId).toSet(), expectedTags);

      final copiedChildren = await (db.select(
        db.tasks,
      )..where((t) => t.parentId.equals(copyId))).get();
      expect(copiedChildren, hasLength(2));
      expect(
        copiedChildren.map((t) => t.id).toSet(),
        isNot(containsAll([childA, childB])),
      );
      expect(
        {for (final t in copiedChildren) t.title: t.sortOrder},
        {'Child A': 2, 'Child B': 5},
      );
      expect(copiedChildren.every((t) => t.parentId == copyId), isTrue);

      final copiedIds = {copyId, ...copiedChildren.map((t) => t.id)};
      final creates =
          await (db.select(db.outbox)..where(
                (o) => o.entity.equals('task') & o.entityId.isIn(copiedIds),
              ))
              .get();
      expect(creates, hasLength(3));
      expect(creates.every((o) => o.op == 'create'), isTrue);
      expect(creates.every((o) => o.payload == null), isTrue);

      final original = await (db.select(
        db.tasks,
      )..where((t) => t.id.equals(parent))).getSingle();
      expect(original.sortOrder, 7);
      final originalChildren = await (db.select(
        db.tasks,
      )..where((t) => t.parentId.equals(parent))).get();
      expect(originalChildren.map((t) => t.id).toSet(), {childA, childB});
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
      repeatMode: 'from_due_date',
    );
    final copy = await repo.duplicateTask(id);
    final row = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(copy))).getSingle();
    expect(row.rrule, 'FREQ=DAILY');
    expect(row.repeatMode, 'from_due_date');
    expect(row.seriesId, copy);
    expect(row.recurrenceKey, '2026-05-01');
  });

  test(
    'duplicateList copies order, tasks and subtasks into a local list',
    () async {
      final repo = TaskRepository(db);
      final source = await repo.createList('Project', color: '#112233');
      await (db.update(db.taskLists)..where((l) => l.id.equals(source))).write(
        const TaskListsCompanion(sortOrder: Value(4)),
      );
      await (db.update(db.taskLists)..where((l) => l.id.equals(source))).write(
        const TaskListsCompanion(microsoftAccount: Value('ms-1')),
      );
      final first = await repo.createTask(
        title: 'One',
        listId: source,
        tags: const ['work'],
      );
      await (db.update(db.tasks)..where((t) => t.id.equals(first))).write(
        const TasksCompanion(sortOrder: Value(3)),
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
      expect(newList.sortOrder, 4);
      expect(newList.deletedAt, isNull);
      expect(newList.remoteId, isNull);
      expect(newList.googleAccount, isNull);
      expect(newList.microsoftAccount, isNull);

      final copied = await (db.select(
        db.tasks,
      )..where((t) => t.listId.equals(copyId))).get();
      expect(copied.map((t) => t.title), containsAll(['One', 'Two', 'Sub']));
      final copyOne = copied.firstWhere((t) => t.title == 'One');
      final copySub = copied.firstWhere((t) => t.title == 'Sub');
      expect(copyOne.sortOrder, 3);
      expect(copySub.parentId, copyOne.id);
      expect(copied.every((t) => t.microsoftAccount == null), isTrue);
      expect(copied.every((t) => t.googleAccount == null), isTrue);

      final listCreates =
          await (db.select(db.outbox)..where(
                (o) => o.entity.equals('task_list') & o.op.equals('create'),
              ))
              .get();
      expect(listCreates.map((o) => o.entityId), contains(copyId));
    },
  );

  test('copy ownership follows the destination account', () async {
    final repo = TaskRepository(db);
    final google = await repo.createList('Google');
    await (db.update(db.taskLists)..where((l) => l.id.equals(google))).write(
      const TaskListsCompanion(
        googleAccount: Value('g-1'),
        remoteId: Value('remote-1'),
      ),
    );
    final local = await repo.createList('Local');
    final googleTask = await repo.createTask(title: 'Cloud', listId: google);
    await (db.update(db.tasks)..where((t) => t.id.equals(googleTask))).write(
      const TasksCompanion(remoteId: Value('task-remote')),
    );
    final localTask = await repo.createTask(title: 'Local', listId: local);

    final toLocal = await repo.duplicateTask(googleTask, listId: local);
    final toLocalRow = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(toLocal))).getSingle();
    expect(toLocalRow.googleAccount, isNull);
    expect(toLocalRow.microsoftAccount, isNull);
    expect(toLocalRow.remoteId, isNull);
    expect(toLocalRow.remoteEtag, isNull);

    final toGoogle = await repo.duplicateTask(localTask, listId: google);
    final toGoogleRow = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(toGoogle))).getSingle();
    expect(toGoogleRow.googleAccount, 'g-1');
    expect(toGoogleRow.microsoftAccount, isNull);
    expect(toGoogleRow.remoteId, isNull);

    final sourceRow = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(googleTask))).getSingle();
    expect(sourceRow.googleAccount, 'g-1');
    expect(sourceRow.remoteId, 'task-remote');
  });

  test('duplicating missing or soft-deleted rows fails', () async {
    final repo = TaskRepository(db);
    expect(repo.duplicateTask('no-such-task'), throwsArgumentError);
    expect(repo.duplicateList('no-such-list'), throwsArgumentError);

    final task = await repo.createTask(title: 'Gone');
    await repo.softDeleteTasks([task]);
    expect(repo.duplicateTask(task), throwsArgumentError);

    final list = await repo.createList('Gone');
    await repo.deleteList(list);
    expect(repo.duplicateList(list), throwsArgumentError);
  });

  test('duplicateTask rolls back task, tags and outbox on failure', () async {
    final repo = TaskRepository(db);
    final list = await repo.createList('Work');
    final parent = await repo.createTask(
      title: 'Parent',
      listId: list,
      tags: const ['a', 'b'],
    );
    await repo.createTask(title: 'Child', listId: list, parentId: parent);

    final tasksBefore = await rowCount('tasks');
    final tagsBefore = await rowCount('task_tags');
    final outboxBefore = await rowCount('outbox');

    await db.customStatement('''
      CREATE TRIGGER fail_task_tag BEFORE INSERT ON task_tags
      BEGIN SELECT RAISE(ABORT, 'injected tag failure'); END;
    ''');

    try {
      await repo.duplicateTask(parent);
      fail('duplicateTask should have failed');
    } catch (_) {
      // Expected: the injected failure must roll the whole copy back.
    }

    expect(await rowCount('tasks'), tasksBefore);
    expect(await rowCount('task_tags'), tagsBefore);
    expect(await rowCount('outbox'), outboxBefore);
  });

  test('duplicateList rolls back list and outbox on failure', () async {
    final repo = TaskRepository(db);
    final source = await repo.createList('Project');
    await repo.createTask(title: 'One', listId: source);
    await repo.createTask(title: 'Two', listId: source);

    final listsBefore = await rowCount('task_lists');
    final tasksBefore = await rowCount('tasks');
    final outboxBefore = await rowCount('outbox');

    await db.customStatement('''
      CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox
      BEGIN SELECT RAISE(ABORT, 'injected outbox failure'); END;
    ''');

    try {
      await repo.duplicateList(source);
      fail('duplicateList should have failed');
    } catch (_) {
      // Expected: the injected failure must roll the whole copy back.
    }

    expect(await rowCount('task_lists'), listsBefore);
    expect(await rowCount('tasks'), tasksBefore);
    expect(await rowCount('outbox'), outboxBefore);
    expect(
      (await db.select(db.taskLists).get()).where(
        (l) => l.name == 'Copy of Project',
      ),
      isEmpty,
    );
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

  test('createInboxTask ignores the default list fallback', () async {
    final repo = TaskRepository(db);
    await repo.createList('Work');
    final id = await repo.createInboxTask(title: 'Inbox', tags: const ['x']);
    final row = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.listId, isNull);
    expect(row.googleAccount, isNull);
    expect(row.microsoftAccount, isNull);
    expect(row.dirty, isTrue);
    final creates =
        await (db.select(db.outbox)..where(
              (o) =>
                  o.entity.equals('task') &
                  o.entityId.equals(id) &
                  o.op.equals('create'),
            ))
            .get();
    expect(creates, hasLength(1));
  });

  GoRouter routerFor({String initialLocation = '/tasks'}) => GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/tasks', builder: (_, _) => const TasksScreen()),
      GoRoute(path: '/lists', builder: (_, _) => const TaskListsScreen()),
    ],
  );

  Widget appFor(GoRouter router) => MaterialApp.router(
    routerConfig: router,
    theme: EphemeronTheme.build(
      mode: 'light',
      platformBrightness: Brightness.light,
    ),
  );

  Future<ProviderContainer> pumpTasksScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: appFor(routerFor()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    return ProviderScope.containerOf(tester.element(find.byType(TasksScreen)));
  }

  Future<void> disposeWidgets(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('Inbox filter and Completed filter reach unlisted tasks', (
    tester,
  ) async {
    try {
      final repo = TaskRepository(db);
      final list = await repo.createList('Work');
      final open = await repo.createInboxTask(title: 'Inbox open');
      final done = await repo.createInboxTask(title: 'Inbox done');
      await repo.completeTask(done);
      await repo.createTask(title: 'Work item', listId: list);

      await pumpTasksScreen(tester);
      expect(find.text('Inbox open'), findsOneWidget);
      expect(find.text('Inbox done'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('task-list-inbox')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Inbox open'), findsOneWidget);
      expect(find.text('Work item'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('task-filter-completed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Inbox done'), findsOneWidget);
      expect(find.text('Inbox open'), findsNothing);

      expect(open, isNot(done));
    } finally {
      await disposeWidgets(tester);
    }
  });

  testWidgets('Inbox empty state adds a task without a list', (tester) async {
    try {
      final repo = TaskRepository(db);
      await repo.createList('Work');
      await pumpTasksScreen(tester);
      await tester.tap(find.byKey(const ValueKey('task-list-inbox')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Inbox is empty'), findsOneWidget);

      await tester.tap(find.text('Add a task'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TasksScreen)),
        listen: false,
      );
      final req = container.read(quickCreateRequestProvider);
      expect(req?.kind, QuickAddKind.task);
      expect(req?.containerId, 'inbox');
      expect(req?.mode, QuickCreateMode.create);
    } finally {
      await disposeWidgets(tester);
    }
  });

  testWidgets('duplicate row shows a snackbar and invalidates occurrences', (
    tester,
  ) async {
    // The row-actions sheet is a non-scrolling column; give it room so the
    // duplicate tile is tappable on the test surface.
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late ProviderContainer container;
    try {
      final repo = TaskRepository(db);
      final id = await repo.createInboxTask(title: 'Copy me');
      container = await pumpTasksScreen(tester);
      expect(container.read(occurrenceDirtyProvider), isTrue);
      container.read(occurrenceDirtyProvider.notifier).clear();

      final row = find.byKey(ValueKey<String>('task-dismiss-$id'));
      await tester.drag(row, const Offset(-400, 0));
      await settle(tester);
      await tester.ensureVisible(find.text('Duplicate task'));
      await settle(tester);
      await tester.tap(find.text('Duplicate task'));
      await settle(tester);

      expect(find.text('Duplicated "Copy me"'), findsOneWidget);
      expect(container.read(occurrenceDirtyProvider), isTrue);
      final rows = (await db.select(db.tasks).get()).where(
        (t) => t.title == 'Copy me',
      );
      expect(rows, hasLength(2));
      expect(rows.map((t) => t.id).toSet(), contains(id));
    } finally {
      await disposeWidgets(tester);
    }
  });

  testWidgets('duplicate list shows a snackbar and invalidates occurrences', (
    tester,
  ) async {
    late ProviderContainer container;
    try {
      final repo = TaskRepository(db);
      await repo.createList('Work');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: appFor(routerFor(initialLocation: '/lists')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      container = ProviderScope.containerOf(
        tester.element(find.byType(TaskListsScreen)),
      );
      container.read(occurrenceDirtyProvider.notifier).clear();

      await tester.tap(find.byTooltip('List actions'));
      await settle(tester);
      await tester.tap(find.text('Duplicate list'));
      await settle(tester);

      expect(find.text('Duplicated list "Work"'), findsOneWidget);
      expect(container.read(occurrenceDirtyProvider), isTrue);
      final lists = (await db.select(db.taskLists).get()).where(
        (l) => l.name == 'Copy of Work',
      );
      expect(lists, hasLength(1));
    } finally {
      await disposeWidgets(tester);
    }
  });
}
