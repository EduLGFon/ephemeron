import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/countdowns/presentation/countdowns_screen.dart';
import 'package:ephemeron/features/habits/presentation/habits_screen.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/notes/presentation/notes_screen.dart';
import 'package:ephemeron/features/today/application/today_providers.dart';
import 'package:ephemeron/features/today/presentation/widgets/today_countdowns.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/detail/countdown_detail_pane.dart';
import 'package:ephemeron/features/quick_add/presentation/detail/note_detail_pane.dart';
import 'package:ephemeron/features/quick_add/presentation/detail/task_detail_pane.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

final _fixedNow = DateTime(2026, 3, 4, 9, 20);

Future<void> _pumpPane(WidgetTester tester, AppDatabase db, Widget pane) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(() => _fixedNow),
      ],
      child: MaterialApp(home: Scaffold(body: pane)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pump(const Duration(seconds: 7));
}

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());

  testWidgets(
    'note detail pane shows metadata and supports pin, edit, linked event',
    (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final folderId = await repo.createFolder('Work');
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              id: 'cal',
              name: 'Local',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              id: 'ev1',
              calendarId: 'cal',
              title: const Value('Standup'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final noteId = await repo.createNote(
        title: 'Plan',
        body: 'Body #draft\n\n- [ ] item',
        folderId: folderId,
        linkedEventId: 'ev1',
      );
      var edited = false;
      await _pumpPane(
        tester,
        db,
        NoteDetailPane(
          noteId: noteId,
          onEdit: () => edited = true,
          onClose: () {},
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('note-detail-pane')),
        findsOneWidget,
      );
      expect(find.text('Plan'), findsOneWidget);
      expect(find.textContaining('Work'), findsOneWidget);
      expect(find.text('#draft'), findsOneWidget);
      expect(find.text('Pin note'), findsOneWidget);
      expect(find.text('Linked event'), findsOneWidget);
      expect(find.text('Standup'), findsOneWidget);

      await tester.tap(find.text('Pin note'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect((await repo.getNote(noteId))!.pinned, isTrue);
      expect(find.text('Unpin note'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pump();
      expect(edited, isTrue);

      await tester.tap(find.text('Standup'));
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(NoteDetailPane)),
      );
      final request = container.read(quickCreateRequestProvider);
      expect(request?.kind, QuickAddKind.event);
      expect(request?.entityId, 'ev1');
      expect(request?.mode, QuickCreateMode.detail);

      await _tearDown(tester);
    },
  );

  testWidgets('note detail delete schedules trash and closes', (tester) async {
    final repo = NoteRepository(db, attachmentDir: null);
    final noteId = await repo.createNote(title: 'Trash me');
    var closed = false;
    await _pumpPane(
      tester,
      db,
      NoteDetailPane(
        noteId: noteId,
        onEdit: () {},
        onClose: () => closed = true,
      ),
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('note-detail-delete')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('note-detail-delete')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(closed, isTrue);
    final ops = await db.select(db.pendingOperations).get();
    expect(ops, hasLength(1));
    expect(ops.single.entity, 'note');
    expect(ops.single.op, 'trash');

    await _tearDown(tester);
  });

  testWidgets('countdown detail pane shows schedule, toggles and delete', (
    tester,
  ) async {
    final repo = CountdownRepository(db);
    final id = await repo.createCountdown(
      title: 'Birthday',
      targetDate: '2000-03-14',
      yearlyRepeat: true,
      showAge: true,
      notes: 'Bring cake',
      alertOffsetDays: 3,
      alertTimeMin: 9 * 60,
    );
    var edited = false;
    var closed = false;
    await _pumpPane(
      tester,
      db,
      CountdownDetailPane(
        countdownId: id,
        onEdit: () => edited = true,
        onClose: () => closed = true,
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('countdown-detail-pane')),
      findsOneWidget,
    );
    expect(find.text('Birthday'), findsOneWidget);
    expect(find.text('in 10 days'), findsOneWidget);
    expect(find.text('Turns 26'), findsOneWidget);
    expect(find.text('Bring cake'), findsOneWidget);
    expect(find.text('Repeat yearly'), findsOneWidget);
    expect(find.text('Show age'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('countdown-detail-yearly')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect((await repo.getCountdown(id))!.yearlyRepeat, isFalse);

    await tester.tap(find.text('Edit'));
    await tester.pump();
    expect(edited, isTrue);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('countdown-detail-delete')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('countdown-detail-delete')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(closed, isTrue);
    final ops = await db.select(db.pendingOperations).get();
    expect(ops, hasLength(1));
    expect(ops.single.entity, 'countdown');
    expect(ops.single.op, 'delete');

    await _tearDown(tester);
  });

  testWidgets('task detail pane shows priority, notes and reschedules', (
    tester,
  ) async {
    final repo = TaskRepository(db);
    final id = await repo.createTask(
      title: 'Write report',
      priority: 4,
      notes: 'Include charts',
      dueDate: '2026-01-01',
    );
    await repo.setTaskTags(id, ['work']);
    await _pumpPane(
      tester,
      db,
      TaskDetailPane(
        taskId: id,
        occurrenceDate: '2026-01-01',
        onEdit: () {},
        onClose: () {},
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Priority: Max'), findsOneWidget);
    expect(find.text('Include charts'), findsOneWidget);
    expect(find.text('#work'), findsOneWidget);
    expect(find.text('Pin task'), findsOneWidget);

    await tester.tap(find.text('Pin task'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect((await repo.getTask(id))!.pinned, isTrue);

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final expected =
        '${tomorrow.year.toString().padLeft(4, '0')}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}';
    await tester.ensureVisible(find.text('Reschedule tomorrow'));
    await tester.tap(find.text('Reschedule tomorrow'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect((await repo.getTask(id))!.dueDate, expected);

    await _tearDown(tester);
  });

  test('habitByIdProvider emits live updates after habit edit', () async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(name: 'Before');
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        habitRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    final updated = Completer<void>();
    final sub = container.listen(habitByIdProvider(id), (prev, next) {
      if (next.value?.name == 'After' && !updated.isCompleted) {
        updated.complete();
      }
    }, fireImmediately: true);
    addTearDown(sub.close);

    await repo.updateHabit(id, name: 'After');
    await updated.future.timeout(const Duration(seconds: 2));
    expect(container.read(habitByIdProvider(id)).value?.name, 'After');
  });

  testWidgets('task detail Move to list cancel keeps pane open', (
    tester,
  ) async {
    final repo = TaskRepository(db);
    await repo.createList('Other');
    final id = await repo.createTask(title: 'Stay put');
    var closeCalls = 0;
    await _pumpPane(
      tester,
      db,
      TaskDetailPane(
        taskId: id,
        occurrenceDate: '2026-01-01',
        onEdit: () {},
        onClose: () => closeCalls++,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.text('Move to list'));
    await tester.tap(find.text('Move to list'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('List source'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(closeCalls, 0);
    expect(find.text('Stay put'), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets('today countdown card opens countdown detail pane', (
    tester,
  ) async {
    final repo = CountdownRepository(db);
    final now = DateTime.now();
    final target = DateTime(now.year, now.month, now.day + 5);
    final targetKey =
        '${target.year.toString().padLeft(4, '0')}-${target.month.toString().padLeft(2, '0')}-${target.day.toString().padLeft(2, '0')}';
    final id = await repo.createCountdown(
      title: 'Launch',
      targetDate: targetKey,
    );
    final countdown = (await repo.getCountdown(id))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: TodayCountdowns(
              items: [
                TodayCountdown(countdown: countdown, next: target, days: 5),
              ],
              onSeeAll: () {},
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Launch'));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TodayCountdowns)),
      listen: false,
    );
    final request = container.read(quickCreateRequestProvider);
    expect(request?.kind, QuickAddKind.countdown);
    expect(request?.entityId, id);
    expect(request?.mode, QuickCreateMode.detail);
    await _tearDown(tester);
  });

  testWidgets('habit menu Details opens habit detail pane', (tester) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(name: 'Water', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('More options'));
    await settle(tester);
    await tester.tap(find.text('Details').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HabitsScreen)),
      listen: false,
    );
    final request = container.read(quickCreateRequestProvider);
    expect(request?.kind, QuickAddKind.habit);
    expect(request?.entityId, id);
    expect(request?.mode, QuickCreateMode.detail);
    await _tearDown(tester);
  });

  testWidgets('notes and countdowns list taps open detail panes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notes.viewMode': 'list'});
    final notes = NoteRepository(db, attachmentDir: null);
    final noteId = await notes.createNote(title: 'List note');
    final countdowns = CountdownRepository(db);
    final nextYear = DateTime.now().year + 1;
    final countdownId = await countdowns.createCountdown(
      title: 'List countdown',
      targetDate: '$nextYear-06-01',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('List note'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final noteContainer = ProviderScope.containerOf(
      tester.element(find.byType(NotesScreen)),
      listen: false,
    );
    final noteRequest = noteContainer.read(quickCreateRequestProvider);
    expect(noteRequest?.kind, QuickAddKind.note);
    expect(noteRequest?.entityId, noteId);
    expect(noteRequest?.mode, QuickCreateMode.detail);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: CountdownsScreen()),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('List countdown'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final cdContainer = ProviderScope.containerOf(
      tester.element(find.byType(CountdownsScreen)),
      listen: false,
    );
    final cdRequest = cdContainer.read(quickCreateRequestProvider);
    expect(cdRequest?.kind, QuickAddKind.countdown);
    expect(cdRequest?.entityId, countdownId);
    expect(cdRequest?.mode, QuickCreateMode.detail);

    await _tearDown(tester);
  });
}
