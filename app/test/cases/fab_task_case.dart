import 'package:ephemeron/core/design/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_task.dart';
import 'package:ephemeron/features/quick_add/presentation/task_edit/remote_checklist_section.dart';
import 'package:ephemeron/features/quick_add/presentation/task_edit/subtask_section.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_fixtures.dart';

final _now = DateTime(2026, 3, 4, 9, 20);

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

TaskList _list(String id, String name) => TaskList(
  id: id,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
);

Task _task(String id, String title) => Task(
  id: id,
  title: title,
  priority: 0,
  pinned: false,
  wontDo: false,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
  alarmPreset: 'notification',
  reminders: '[10]',
);

Widget _host({
  required List<Override> overrides,
  required Widget child,
  Size size = const Size(420, 900),
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: _theme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

List<Override> _baseOverrides({
  List<TaskList> lists = const [],
  List<Task> tasks = const [],
}) {
  return <Override>[
    quickAddClockProvider.overrideWithValue(() => _now),
    quickAddLocaleProvider.overrideWithValue('en'),
    taskListsProvider.overrideWith((ref) => Stream.value(lists)),
    smartListsProvider.overrideWith((ref) => Stream.value(const <SmartList>[])),
    openTasksProvider(null)
        .overrideWith((ref) => Stream<List<Task>>.value(tasks)),
  ];
}

void main() {
  testWidgets('renders title field and list chip defaults to fabList', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(),
        child: const TaskQuickAddLayout(maximized: false),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('task-list-chip')),
      findsOneWidget,
    );
    expect(find.text('List'), findsOneWidget);
  });

  testWidgets('list chip picker updates listId and container user field', (
    tester,
  ) async {
    late WidgetRef captured;
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(
          lists: [_list('l1', 'Work'), _list('l2', 'Home')],
        ),
        child: Consumer(
          builder: (context, ref, _) {
            captured = ref;
            return const TaskQuickAddLayout(maximized: false);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('task-list-chip')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work').last);
    await tester.pumpAndSettle();

    final state = captured.read(quickAddControllerProvider);
    final draft = state.draft as TaskDraft;
    expect(draft.listId, 'l1');
    expect(state.userSet.contains(FabField.container), isTrue);
  });

  testWidgets('due/time/priority/length wheels update draft', (tester) async {
    late WidgetRef captured;
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(),
        child: Consumer(
          builder: (context, ref, _) {
            captured = ref;
            return const TaskQuickAddLayout(maximized: false);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Columns: 0 due, 1 hour, 2 minute, 3 priority, 4 length.
    expect(find.text('DUE'), findsOneWidget);
    expect(find.text('TIME'), findsOneWidget);
    expect(find.text('PRIORITY'), findsOneWidget);
    expect(find.text('LENGTH'), findsOneWidget);

    // Priority: tapping the centred value opens the flags dialog.
    await tester.tap(find.byKey(sharedWheelColumnKey(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<int>(3)));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    var draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.priority, 3);

    // Length: tapping the centred value opens a numeric input.
    await tester.tap(find.byKey(sharedWheelColumnKey(4)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '60');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.durationMin, 60);

    // Time: tapping the centred hour value opens a HH:mm text input.
    await tester.tap(find.byKey(sharedWheelColumnKey(1)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '00:00');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueTimeMinute, 0);

    // Due: tapping the centred value opens a monthly calendar.
    await tester.tap(find.byKey(sharedWheelColumnKey(0)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, DateTime(2026, 3, 5));
  });

  testWidgets('presets apply and undo', (tester) async {
    late WidgetRef captured;
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(),
        child: Consumer(
          builder: (context, ref, _) {
            captured = ref;
            return const TaskQuickAddLayout(maximized: false);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Today').last);
    await tester.pumpAndSettle();
    var draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, DateTime(2026, 3, 4));

    // Toggle off
    await tester.tap(find.text('Today').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, isNull);

    await tester.tap(find.text('Tomorrow').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, DateTime(2026, 3, 5));

    await tester.tap(find.text('Next Mon').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, DateTime(2026, 3, 9));

    await tester.tap(find.text('+1 week').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, DateTime(2026, 3, 11));

    await tester.tap(find.text('No date').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueDate, isNull);
  });

  testWidgets(
    'maximized shows pinned, tags, subtask, reminders, alarm and updates them',
    (tester) async {
      late WidgetRef captured;
      await tester.pumpWidget(
        _host(
          overrides: _baseOverrides(),
          child: Consumer(
            builder: (context, ref, _) {
              captured = ref;
              return const TaskQuickAddLayout(maximized: true);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pinned'), findsOneWidget);
      expect(find.text('Tags'), findsWidgets);
      expect(find.text('Subtask of'), findsOneWidget);
      expect(find.text('Reminders'), findsOneWidget);
      expect(find.text('Alarm style'), findsOneWidget);

      // Pinned toggle
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      var draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
      expect(draft.pinned, isTrue);

      // Tags input
      final tagField = find.byKey(const ValueKey<String>('token-chips-field'));
      await tester.ensureVisible(tagField);
      await tester.enterText(tagField, 'work');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
      expect(draft.tags, contains('work'));

      // Reminders
      await tester.ensureVisible(find.text('Reminders'));
      await tester.tap(find.text('Reminders'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.pumpAndSettle();
      final okButton = find.widgetWithText(FilledButton, 'OK');
      await tester.ensureVisible(okButton);
      await tester.tap(okButton);
      await tester.pumpAndSettle();
      draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
      expect(draft.reminderMinutes.contains(5), isTrue);

      // Alarm style
      await tester.ensureVisible(find.text('Alarm style'));
      await tester.tap(find.text('Alarm style'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Full screen, short sound'));
      await tester.tap(find.text('Full screen, short sound').last);
      await tester.pumpAndSettle();
      draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
      expect(draft.alarmPreset.name, 'fullScreenShort');
    },
  );

  testWidgets('subtask selection writes parentId', (tester) async {
    late WidgetRef captured;
    final tasks = [_task('t1', 'Parent task')];
    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _now),
          quickAddLocaleProvider.overrideWithValue('en'),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          openTasksProvider.overrideWith(
            (ref, arg) => Stream<List<Task>>.value(tasks),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            captured = ref;
            return const TaskQuickAddLayout(maximized: true);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Prime provider so synchronous .value read sees the emitted stream.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TaskQuickAddLayout)),
    );
    final sub = container.listen(openTasksProvider(null), (_, _) {});
    await tester.pump();
    sub.close();

    final subtaskTile = find.widgetWithText(ListTile, 'Subtask of');
    expect(subtaskTile, findsOneWidget);
    await tester.ensureVisible(subtaskTile);
    await tester.tap(subtaskTile);
    await tester.pumpAndSettle();

    final parentFinder = find.text('Parent task');
    expect(parentFinder, findsWidgets);
    await tester.tap(parentFinder.last);
    await tester.pumpAndSettle();

    final draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.parentId, 't1');
    expect(find.text('Subtask of'), findsOneWidget);
  });

  testWidgets('maximized shows plan and repeat tiles', (tester) async {
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(),
        child: const TaskQuickAddLayout(maximized: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Plan'), findsWidgets);
    expect(find.text('Repeat'), findsOneWidget);
  });

  testWidgets('notes field updates draft', (tester) async {
    late WidgetRef captured;
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(),
        child: Consumer(
          builder: (context, ref, _) {
            captured = ref;
            return const TaskQuickAddLayout(maximized: false);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Notes is the AutoGrowTextField (second text input area; title is TokenizedTitleField)
    final fields = find.byType(TextField);
    // Find the one with hint 'Add notes'
    await tester.enterText(fields.last, 'My note');
    await tester.pumpAndSettle();
    final draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.notes, 'My note');
  });

  testWidgets('renders at 320dp without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(lists: [_list('l1', 'Very long list name')]),
        child: const TaskQuickAddLayout(maximized: false),
        size: const Size(320, 800),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(lists: [_list('l1', 'Very long list name')]),
        child: const TaskQuickAddLayout(maximized: true),
        size: const Size(320, 800),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit mode shows subtask and checklist sections', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    const entityId = 'sections-1';
    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _now),
          quickAddLocaleProvider.overrideWithValue('en'),
          appDatabaseProvider.overrideWithValue(db),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          smartListsProvider.overrideWith(
            (ref) => Stream.value(const <SmartList>[]),
          ),
          openTasksProvider.overrideWith(
            (ref, arg) => Stream<List<Task>>.value(const <Task>[]),
          ),
          subtasksProvider(entityId)
              .overrideWith((ref) => Stream.value(const <Task>[])),
          remoteChecklistItemsProvider(entityId)
              .overrideWith((ref) => Stream.value(const <TaskChecklistItem>[])),
        ],
        child: const TaskQuickAddLayout(maximized: true),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TaskQuickAddLayout)),
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.task,
            entityId: entityId,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Subtasks'), findsOneWidget);
    expect(find.textContaining('Checklist'), findsOneWidget);
  });

  testWidgets('subtask section renders children and calls onAdd', (
    tester,
  ) async {
    const parentId = 'parent-1';
    final child = _task(
      'child-1',
      'Child',
    ).copyWith(parentId: Value<String?>(parentId));
    var adds = 0;

    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          subtasksProvider(parentId)
              .overrideWith((ref) => Stream.value(<Task>[child])),
        ],
        child: SubtaskSection(
          taskId: parentId,
          onAdd: () async {
            adds++;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Subtasks 0/1'), findsOneWidget);
    expect(find.text('Child'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('add-subtask')));
    await tester.pump();
    expect(adds, 1);
  });

  test('createTask with parentId stores an actual child task', () async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = TaskRepository(db);
    final parentId = await repo.createTask(title: 'Parent');
    final childId = await repo.createTask(title: 'Child', parentId: parentId);

    final child = await repo.getTask(childId);
    expect(child?.parentId, parentId);
    final children = await repo.watchSubtasks(parentId).first;
    expect(children.map((t) => t.id), contains(childId));
  });

  testWidgets('remote checklist section adds checks and removes items', (
    tester,
  ) async {
    const taskId = 'task-1';
    final item = TaskChecklistItem(
      id: 'item-1',
      taskId: taskId,
      displayName: 'Item1',
      isChecked: false,
      sortOrder: 0,
      updatedAt: 0,
    );
    final added = <String>[];
    final checked = <(String, bool)>[];
    final removed = <String>[];

    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          remoteChecklistItemsProvider(taskId)
              .overrideWith((ref) => Stream.value(<TaskChecklistItem>[item])),
        ],
        child: RemoteChecklistSection(
          taskId: taskId,
          onAdd: (name) async => added.add(name),
          onCheck: (id, value) async => checked.add((id, value)),
          onRemove: (id) async => removed.add(id),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Item1'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Item2');
    await tester.tap(find.byKey(const ValueKey<String>('add-checklist-item')));
    await tester.pump();
    expect(added, <String>['Item2']);

    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    expect(checked, <(String, bool)>[('item-1', true)]);

    await tester.tap(
      find.byKey(const ValueKey<String>('remove-checklist-item-1')),
    );
    await tester.pump();
    expect(removed, <String>['item-1']);
  });

  testWidgets('manage lists opens list and smart-list actions', (tester) async {
    await tester.pumpWidget(
      _host(
        overrides: _baseOverrides(lists: <TaskList>[_list('l1', 'Work')]),
        child: const TaskQuickAddLayout(maximized: false),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('fab-manage-lists')));
    await tester.pumpAndSettle();
    expect(find.text('New list'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('New smart list'), findsOneWidget);

    await tester.tap(find.text('New list'));
    await tester.pumpAndSettle();
    expect(find.text('Create'), findsOneWidget);
    expect(find.text('Name'), findsOneWidget);
  });

  testWidgets('task layout renders at 2.5x and 3x text without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final scale in const <double>[2.5, 3.0]) {
      await tester.pumpWidget(
        _host(
          overrides: _baseOverrides(),
          size: const Size(320, 480),
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: const TaskQuickAddLayout(maximized: true),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.byType(TaskQuickAddLayout), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('remote checklist renders stored parity rows', (tester) async {
    final db = newTestDb();
    addTearDown(db.close);
    final taskId = await TaskRepository(db).createTask(title: 'Checklist task');
    await db
        .into(db.taskChecklistItems)
        .insert(
          TaskChecklistItemsCompanion.insert(
            id: 'stored-1',
            taskId: taskId,
            displayName: const Value<String>('Stored item'),
            sortOrder: const Value<int>(0),
            updatedAt: 0,
          ),
        );
    final stored = await (db.select(
      db.taskChecklistItems,
    )..where((r) => r.taskId.equals(taskId))).get();
    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          remoteChecklistItemsProvider(taskId)
              .overrideWith((ref) => Stream.value(stored)),
        ],
        child: RemoteChecklistSection(taskId: taskId),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Stored item'), findsOneWidget);
    expect(find.textContaining('0/1'), findsOneWidget);
  });

  testWidgets('validation hint shows for invalid planned end', (tester) async {
    final db = newTestDb();
    addTearDown(db.close);
    const entityId = 'edit-1';
    await tester.pumpWidget(
      _host(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _now),
          quickAddLocaleProvider.overrideWithValue('en'),
          appDatabaseProvider.overrideWithValue(db),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          smartListsProvider.overrideWith(
            (ref) => Stream.value(const <SmartList>[]),
          ),
          openTasksProvider.overrideWith(
            (ref, arg) => Stream<List<Task>>.value(const <Task>[]),
          ),
          subtasksProvider(entityId)
              .overrideWith((ref) => Stream.value(const <Task>[])),
          remoteChecklistItemsProvider(entityId)
              .overrideWith((ref) => Stream.value(const <TaskChecklistItem>[])),
        ],
        child: const TaskQuickAddLayout(maximized: true),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TaskQuickAddLayout)),
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.task,
            entityId: entityId,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(
            plannedStartMinute: 600,
            plannedEndMinute: 500,
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      find.byKey(const ValueKey<String>('validation-hint')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
