import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_task.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

    // Due: pick Today via preset interaction through wheel is hard; use controller check after tapping preset.
    // Directly invoke by finding the Due wheel and tapping an entry is non-trivial in list wheel.
    // Use presets for due and verify via state; wheels are rendered.
    expect(find.text('DUE'), findsOneWidget);
    expect(find.text('TIME'), findsOneWidget);
    expect(find.text('PRIORITY'), findsOneWidget);
    expect(find.text('LENGTH'), findsOneWidget);

    // Change priority via overlay long press on column 2 (compact: Due,Time,Priority,Length)
    // Long press the Priority column area by finding label then long pressing below it.
    final priorityLabel = find.text('PRIORITY');
    await tester.longPress(priorityLabel);
    await tester.pumpAndSettle();
    // overlay opens
    expect(
      find.byKey(const ValueKey<String>('big-wheel-overlay')),
      findsOneWidget,
    );
    await tester.tap(find.text('High').last);
    await tester.pumpAndSettle();

    var draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.priority, 3);

    // Close overlay by tapping barrier
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Length overlay
    await tester.longPress(find.text('LENGTH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1h').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.durationMin, 60);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Time overlay
    await tester.longPress(find.text('TIME'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('00:00').last);
    await tester.pumpAndSettle();
    draft = captured.read(quickAddControllerProvider).draft as TaskDraft;
    expect(draft.dueTimeMinute, 0);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Due overlay
    await tester.longPress(find.text('DUE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tomorrow').last);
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
}
