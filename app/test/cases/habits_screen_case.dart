import 'package:drift/drift.dart' show Value;
import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/app/shell/modal_visibility.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/habits/presentation/habits_screen.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/sync/application/pending_operations.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

/// Records bulk habit actions without arming the real durable undo timer.
class _RecordingPendingOperations extends PendingOperations {
  // The repositories need the same db instance, so a super parameter cannot
  // be forwarded to the other constructor arguments.
  // ignore: use_super_parameters
  _RecordingPendingOperations(AppDatabase db)
    : super(
        db,
        tasks: TaskRepository(db),
        notes: NoteRepository(db),
        habits: HabitRepository(db),
        countdowns: CountdownRepository(db),
        focus: FocusRepository(db),
        events: EventRepository(db, OccurrenceRepository(db)),
      );

  final Map<String, bool> archiveCalls = {};
  final List<String> deleteCalls = [];
  final List<String> cancelledIds = [];

  @override
  Future<String> scheduleHabitArchive(String id, bool archived) async {
    archiveCalls[id] = archived;
    return 'archive:$id';
  }

  @override
  Future<String> scheduleHabitDelete(String id) async {
    deleteCalls.add(id);
    return 'delete:$id';
  }

  @override
  Future<bool> cancel(String id) async {
    cancelledIds.add(id);
    return true;
  }

  @override
  Future<void> cancelAll(Iterable<String> ids) async {
    cancelledIds.addAll(ids);
  }
}

/// The row's semantics node mirrors the leading ring's fully-done state.
bool? _habitRowDone(WidgetTester tester, String name) => tester
    .widget<Semantics>(
      find.bySemanticsLabel(RegExp('^${RegExp.escape(name)},')),
    )
    .properties
    .toggled;

void main() {
  setUpAll(() {
    db = newTestDb();
  });
  setUp(() => resetTestDb(db));
  tearDownAll(() async {
    await db.close();
  });
  testWidgets('row taps count steps toward the goal, not full completion', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Water',
      startDate: '2026-01-01',
      goalAmount: 3,
      increment: 1,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    var log = await repo.logFor(id, today);
    expect(log?.amount, 1);
    expect(log?.done, isFalse);
    expect(_habitRowDone(tester, 'Water'), isFalse);

    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    log = await repo.logFor(id, today);
    expect(log?.amount, 2);
    expect(log?.done, isFalse);
    expect(_habitRowDone(tester, 'Water'), isFalse);

    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    log = await repo.logFor(id, today);
    expect(log?.amount, 3);
    expect(log?.done, isTrue);
    expect(_habitRowDone(tester, 'Water'), isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('row taps to goal clear a prior skip', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Water',
      startDate: '2026-01-01',
      goalAmount: 3,
      increment: 1,
    );
    final today = habitDateKey(DateTime.now());
    // Reaching the goal through row taps must not leave a day both done and
    // skipped: setDone cleared skip before row taps started advancing.
    await repo.setSkipped(id, today, true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Partial progress keeps the skip intact; only completion clears it.
    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    var log = await repo.logFor(id, today);
    expect(log?.amount, 1);
    expect(log?.done, isFalse);
    expect(log?.skipped, isTrue);

    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    log = await repo.logFor(id, today);
    expect(log?.amount, 3);
    expect(log?.done, isTrue);
    expect(log?.skipped, isFalse);
    expect(_habitRowDone(tester, 'Water'), isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('leading circle marks fully done through the shared toggle API', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Walk',
      startDate: '2026-01-01',
      goalAmount: 5,
      increment: 1,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final circle = find.byKey(ValueKey<String>('habit-done-$id'));
    expect(circle, findsOneWidget);

    // A row tap only advances progress; the ring stays unfilled and unchecked.
    await tester.tap(find.text('Walk'));
    await tester.pump();
    await tester.pump();
    var log = await repo.logFor(id, today);
    expect(log?.amount, 1);
    expect(log?.done, isFalse);
    expect(_habitRowDone(tester, 'Walk'), isFalse);

    // Only the leading circle marks the day fully done, filling the goal as
    // the Today strip's shared toggle does.
    await tester.tap(circle);
    await tester.pump();
    await tester.pump();
    log = await repo.logFor(id, today);
    expect(log?.amount, 5);
    expect(log?.done, isTrue);
    expect(_habitRowDone(tester, 'Walk'), isTrue);

    await tester.tap(circle);
    await tester.pump();
    await tester.pump();
    log = await repo.logFor(id, today);
    expect(log?.done, isFalse);
    expect(log?.amount, 0);
    expect(_habitRowDone(tester, 'Walk'), isFalse);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('long-press on row marks habit complete without adding a step', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Meditate',
      startDate: '2026-01-01',
      goalAmount: 5,
      increment: 1,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.longPress(find.text('Meditate'));
    await tester.pump();
    await tester.pump();

    final log = await repo.logFor(id, today);
    expect(log?.done, isTrue);
    expect(log?.amount, 5);
    expect(_habitRowDone(tester, 'Meditate'), isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('row taps add the configured increment per tap', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Run',
      startDate: '2026-01-01',
      goalAmount: 10,
      unit: 'min',
      increment: 2,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump();
    expect((await repo.logFor(id, today))?.amount, 2);
    expect(find.textContaining('2/10 min'), findsOneWidget);

    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump();
    expect((await repo.logFor(id, today))?.amount, 4);
    expect(find.textContaining('4/10 min'), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('habit complete writes today log', (WidgetTester tester) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(name: 'Read', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.text('Read'));
    await tester.pump();
    await tester.pump();
    final today = habitDateKey(DateTime.now());
    expect((await repo.logFor(id, today))?.done, isTrue);
    // Unmount inside the test body so Drift's stream-close timer fires
    // before the pending-timer check.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('habit row shows live progress from a linked focus session', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Run',
      startDate: '2026-01-01',
      goalAmount: 10,
      unit: 'min',
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'f1',
            habitId: Value(id),
            startUtc: now - 5 * 60000,
            targetEndUtc: Value(now + 20 * 60000),
            phase: const Value('focus'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Run'), findsOneWidget);
    final live = find.textContaining(RegExp(r'\d+\.\d%'));
    expect(live, findsOneWidget);
    final liveText = tester.widget<Text>(live).data!;
    final pct = double.parse(
      RegExp(r'(\d+\.\d)%').firstMatch(liveText)!.group(1)!,
    );
    expect(pct, greaterThanOrEqualTo(50.0));
    expect(pct, lessThan(52.0));
    // Unmount inside the test body so Drift's stream-close timer fires
    // before the pending-timer check.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('break session does not add live habit progress', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Run',
      startDate: '2026-01-01',
      goalAmount: 10,
      unit: 'min',
    );
    final today = habitDateKey(DateTime.now());
    await repo.addAmount(id, today, 2);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'f2',
            habitId: Value(id),
            startUtc: now - 5 * 60000,
            targetEndUtc: Value(now + 5 * 60000),
            phase: const Value('break'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('2/10 min'), findsOneWidget);
    expect(find.textContaining('70.0%'), findsNothing);
    // Unmount inside the test body so Drift's stream-close timer fires
    // before the pending-timer check.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('habit row minus control decrements the amount', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Run',
      startDate: '2026-01-01',
      goalAmount: 10,
      unit: 'min',
      increment: 2,
    );
    final today = habitDateKey(DateTime.now());
    await repo.addAmount(id, today, 5);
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
    await tester.tap(find.text('Subtract 2'));
    await settle(tester);
    expect((await repo.logFor(id, today))?.amount, 3);
    // Unmount inside the test body so Drift's stream-close timer fires
    // before the pending-timer check.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets(
    'menu select enters selection and archive schedules a pending op',
    (WidgetTester tester) async {
      final repo = HabitRepository(db);
      final pendingOps = _RecordingPendingOperations(db);
      final id = await repo.createHabit(name: 'Read', startDate: '2026-01-01');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            pendingOperationsProvider.overrideWithValue(pendingOps),
          ],
          child: const MaterialApp(home: HabitsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Select').last);
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Archive'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      await tester.tap(find.byTooltip('Archive'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pendingOps.archiveCalls, {id: true});
      expect(find.text('1 selected'), findsNothing);
      // Unmount inside the test body so Drift's stream-close timer fires
      // before the pending-timer check.
      await tester.pumpWidget(Container());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets('selection prunes rows that leave the active list', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final pendingOps = _RecordingPendingOperations(db);
    final id = await repo.createHabit(name: 'Read', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          pendingOperationsProvider.overrideWithValue(pendingOps),
        ],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('More options'));
    await settle(tester);
    await tester.tap(find.text('Select').last);
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);

    // Read leaves the active (unarchived) list while selected.
    await repo.archiveHabit(id, true);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('selected'), findsNothing);
    expect(find.text('Habits'), findsOneWidget);
    expect(pendingOps.archiveCalls, isEmpty);
    // Unmount first so the per-habit providers dispose, then let Drift's
    // stream-close work settle before closing the in-memory database.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  });

  testWidgets('bulk archive resolves the live selected rows', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final pendingOps = _RecordingPendingOperations(db);
    final readId = await repo.createHabit(
      name: 'Read',
      startDate: '2026-01-01',
    );
    final runId = await repo.createHabit(name: 'Run', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          pendingOperationsProvider.overrideWithValue(pendingOps),
        ],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('More options').first);
    await settle(tester);
    await tester.tap(find.text('Select').last);
    await tester.pump();
    await tester.tap(find.text('Run'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);

    // Run leaves the active list while both rows are selected.
    await repo.archiveHabit(runId, true);
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byTooltip('Archive'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(pendingOps.archiveCalls, {readId: true});
    expect(pendingOps.archiveCalls.containsKey(runId), isFalse);
    expect(find.textContaining('selected'), findsNothing);
    // Unmount first so the per-habit providers dispose, then let Drift's
    // stream-close work settle before closing the in-memory database.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  });

  testWidgets('delete action requires confirmation and schedules deletes', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final pendingOps = _RecordingPendingOperations(db);
    final id = await repo.createHabit(name: 'Read', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          pendingOperationsProvider.overrideWithValue(pendingOps),
        ],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('More options'));
    await settle(tester);
    await tester.tap(find.text('Select').last);
    await tester.pump();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Delete 1 habit?'), findsOneWidget);
    expect(pendingOps.deleteCalls, isEmpty);
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(pendingOps.deleteCalls, [id]);
    expect(find.text('1 selected'), findsNothing);
    // Unmount inside the test body so Drift's stream-close timer fires
    // before the pending-timer check.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('habit edit menu opens the quick-add editor', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(name: 'Read', startDate: '2026-01-01');
    final visibility = ModalVisibility();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          modalVisibilityProvider.overrideWith(() => visibility),
        ],
        child: MaterialApp(
          navigatorObservers: [ModalRouteObserver(visibility)],
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(420, 900)),
            child: AdaptiveShell(
              currentIndex: 0,
              content: const HabitsScreen(),
              primary: const <int>[0],
              secondary: const <int>[],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.byTooltip('More options'));
    await settle(tester);
    await tester.tap(find.text('Edit habit').last);
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('quick-create-card')),
      findsOneWidget,
    );
    final state = ProviderScope.containerOf(
      tester.element(find.byType(HabitsScreen)),
    ).read(quickAddControllerProvider);
    expect(state.kind, QuickAddKind.habit);
    expect(state.entityId, id);
    expect(state.isEdit, isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('logging feedback animates transform and opacity only', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Water',
      startDate: '2026-01-01',
      goalAmount: 3,
      increment: 1,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(ValueKey<String>(id));
    expect(
      find.descendant(of: row, matching: find.byType(AnimatedOpacity)),
      findsWidgets,
    );
    expect(
      find.descendant(of: row, matching: find.byType(AnimatedScale)),
      findsWidgets,
    );
    expect(
      find.descendant(of: row, matching: find.byType(AnimatedContainer)),
      findsNothing,
    );

    // One tap still advances a step; long press still marks fully done.
    await tester.tap(find.text('Water'));
    await tester.pump();
    await tester.pump();
    expect((await repo.logFor(id, today))?.amount, 1);
    expect((await repo.logFor(id, today))?.done, isFalse);

    await tester.longPress(find.text('Water'));
    await tester.pump();
    await tester.pump();
    expect((await repo.logFor(id, today))?.done, isTrue);
    expect(_habitRowDone(tester, 'Water'), isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('first-paint entrance does not repeat on a day rebuild', (
    WidgetTester tester,
  ) async {
    addTearDown(() async {
      await tester.pumpWidget(Container());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    });
    final repo = HabitRepository(db);
    await repo.createHabit(name: 'Read', startDate: '2026-01-01');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await tester.pump();
    await settle(tester);

    expect(find.byType(MotionEnter), findsWidgets);
    final chips = find.byWidgetPredicate(
      (widget) => widget is HabitDayChip && !widget.selected,
    );
    expect(chips, findsWidgets);
    // Tap a chip that is actually on screen: the strip scrolls so the
    // selected (today) chip is centered, so the last unselected chip
    // (yesterday) is visible, while the first one is scrolled off-screen.
    await tester.ensureVisible(chips.last);
    await settle(tester);
    await tester.tap(chips.last);
    await settle(tester);
    expect(find.byType(MotionEnter), findsNothing);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('selected day chip has one pill border and no rounded overlay', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: HabitsScreen()),
      ),
    );
    await settle(tester);

    final otherDay = find.byWidgetPredicate(
      (widget) => widget is HabitDayChip && !widget.selected,
    );
    expect(otherDay, findsWidgets);
    await tester.tap(otherDay.last);
    await settle(tester);

    final selectedChip = find.byWidgetPredicate(
      (widget) => widget is HabitDayChip && widget.selected,
    );
    expect(selectedChip, findsOneWidget);

    // No Positioned.fill rounded-rectangle border sits over AppChip's pill.
    final roundedBorders = find.descendant(
      of: selectedChip,
      matching: find.byWidgetPredicate((widget) {
        if (widget is! DecoratedBox) return false;
        final decoration = widget.decoration;
        if (decoration is! BoxDecoration) return false;
        final border = decoration.border;
        return decoration.borderRadius != null &&
            border is Border &&
            border.top != BorderSide.none;
      }),
    );
    expect(roundedBorders, findsNothing);

    // The only shape border painted on the chip is AppChip's StadiumBorder.
    final pillBorders = find.descendant(
      of: selectedChip,
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.shape is StadiumBorder,
      ),
    );
    expect(pillBorders, findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('reduced motion collapses habit feedback immediately', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Walk',
      startDate: '2026-01-01',
      goalAmount: 5,
    );
    final today = habitDateKey(DateTime.now());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: const HabitsScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Walk'));
    await tester.pump();
    expect((await repo.logFor(id, today))?.amount, 1);
    final halo = find.descendant(
      of: find.byKey(ValueKey<String>(id)),
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.widget<AnimatedOpacity>(halo.first).duration, Duration.zero);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });
}
