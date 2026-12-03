import 'dart:async';

import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/app_states.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/habits/habit_stats.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/focus/application/focus_providers.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_aggregation.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_models.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_providers.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/features/weekly_review/presentation/weekly_review_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Task _task({
  required String id,
  required String title,
  int? completedAt,
  String? dueDate,
  String? plannedDate,
  String? plannedStart,
  String? plannedEnd,
  int sortOrder = 0,
}) {
  return Task(
    id: id,
    title: title,
    priority: 0,
    pinned: false,
    wontDo: false,
    completedAt: completedAt,
    dueDate: dueDate,
    plannedDate: plannedDate,
    plannedStart: plannedStart,
    plannedEnd: plannedEnd,
    sortOrder: sortOrder,
    createdAt: 0,
    updatedAt: 0,
    dirty: false,
  );
}

Habit _habit({
  required String id,
  required String name,
  bool archived = false,
}) {
  final now = DateTime.utc(2026, 11, 28).millisecondsSinceEpoch;
  return Habit(
    id: id,
    name: name,
    frequency: 'daily',
    weekdaysMask: 127,
    startDate: '2026-11-01',
    archived: archived,
    createdAt: now,
    updatedAt: now,
    dirty: false,
  );
}

OccurrenceCacheData _event({
  required String id,
  required int startUtc,
  String title = 'Event',
}) {
  return OccurrenceCacheData(
    id: 'occ-$id',
    eventId: id,
    title: title,
    colorId: null,
    startUtc: startUtc,
    endUtc: startUtc + 3600000,
    dayKey: '2026-11-28',
    sourceType: 'event',
  );
}

void main() {
  test('selectCompletedTasksInWindow keeps last seven local days', () {
    final now = DateTime(2026, 11, 28, 12);
    final inWindow = _task(
      id: '1',
      title: 'Done',
      completedAt: DateTime(2026, 11, 25, 9).toUtc().millisecondsSinceEpoch,
    );
    final old = _task(
      id: '2',
      title: 'Old',
      completedAt: DateTime(2026, 11, 20, 9).toUtc().millisecondsSinceEpoch,
    );
    final result = selectCompletedTasksInWindow([old, inWindow], now);
    expect(result.map((t) => t.id), ['1']);
  });

  test(
    'selectOverdueTasks and selectUnscheduledTasks apply caps and rules',
    () {
      final now = DateTime(2026, 11, 28, 12);
      final overdue = _task(id: 'o1', title: 'Overdue', dueDate: '2026-11-27');
      final unscheduled = _task(id: 'u1', title: 'Unscheduled');
      final planned = _task(
        id: 'p1',
        title: 'Planned',
        plannedDate: '2026-11-29',
      );
      final open = [planned, unscheduled, overdue];
      expect(selectOverdueTasks(open, now).map((t) => t.id), ['o1']);
      expect(selectUnscheduledTasks(open).map((t) => t.id), ['u1']);
    },
  );

  test('buildWeeklyReviewSummary aggregates sections with injected clock', () {
    final now = DateTime(2026, 11, 28, 12);
    final completed = [
      _task(
        id: 'c1',
        title: 'Completed',
        completedAt: DateTime(2026, 11, 27, 10).toUtc().millisecondsSinceEpoch,
      ),
    ];
    final open = [
      _task(id: 'o1', title: 'Overdue', dueDate: '2026-11-20'),
      _task(id: 'u1', title: 'Unscheduled'),
    ];
    final habits = [_habit(id: 'h1', name: 'Read')];
    final stats = <String, HabitStatsSummary?>{
      'h1': const HabitStatsSummary(
        hasGoal: false,
        goal: 0,
        unit: null,
        compliance7: 0.5,
        compliance30: 0.5,
        perfectDays: 3,
        partialDays: 0,
        missedDays: 3,
        skippedDays: 0,
        scoredDays: 6,
        totalLogged: 3,
        totalGoal: 0,
        deficit: 0,
        currentStreak: 1,
        bestStreak: 2,
        catchUpDays: <HabitDayProgress>[],
        rangeDays: 30,
      ),
    };
    final upcoming = [
      _event(
        id: 'e1',
        title: 'Planning',
        startUtc: DateTime(2026, 11, 29, 9).toUtc().millisecondsSinceEpoch,
      ),
    ];

    final summary = buildWeeklyReviewSummary(
      now: now,
      completedTasks: completed,
      openTasks: open,
      habits: habits,
      habitStatsById: stats,
      focusWeekMinutes: const [10, 0, 20, 0, 30, 0, 5],
      upcomingOccurrences: upcoming,
    );

    expect(summary.completedCount, 1);
    expect(summary.overdueCount, 1);
    expect(summary.unscheduledCount, 1);
    expect(summary.upcomingCount, 1);
    expect(summary.totalFocusMinutes, 65);
    expect(summary.averageHabitCompliance, closeTo(0.5, 0.001));
    expect(summary.focusByDay, hasLength(7));
  });

  test(
    'window, focus, upcoming, and tomorrow stay calendar-safe across DST',
    () {
      // Deterministic run:
      // TZ=America/New_York flutter test test/cases/weekly_review_case.dart
      final springBefore = DateTime(2026, 3, 7, 12);
      final springAfter = DateTime(2026, 3, 8, 12);
      final fallBefore = DateTime(2026, 10, 31, 12);
      final fallAfter = DateTime(2026, 11, 1, 12);
      final hasSpringDst =
          springBefore.timeZoneOffset != springAfter.timeZoneOffset;
      final hasFallDst = fallBefore.timeZoneOffset != fallAfter.timeZoneOffset;
      if (!hasSpringDst || !hasFallDst) {
        markTestSkipped(
          'No local US spring/fall DST transitions detected for 2026; run with TZ=America/New_York',
        );
        return;
      }

      // Window/focus anchor: day after spring-forward. 2026-03-08 has 23 hours,
      // so old Duration arithmetic drifts by one hour.
      final windowAnchor = DateTime(2026, 3, 9, 12, 30);
      final today = DateTime(
        windowAnchor.year,
        windowAnchor.month,
        windowAnchor.day,
      );
      final expectedStart = DateTime(2026, 3, 3);
      // Regression guard: old instant arithmetic would be wrong here.
      expect(today.subtract(const Duration(days: 6)), isNot(expectedStart));
      expect(weeklyReviewWindowStartForLocal(windowAnchor), expectedStart);

      final days = buildFocusByDayForLocal(const [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
      ], windowAnchor);
      final expectedDays = <DateTime>[
        DateTime(2026, 3, 3),
        DateTime(2026, 3, 4),
        DateTime(2026, 3, 5),
        DateTime(2026, 3, 6),
        DateTime(2026, 3, 7),
        DateTime(2026, 3, 8),
        DateTime(2026, 3, 9),
      ];
      expect(days.map((d) => d.day), expectedDays);
      for (var i = 0; i < days.length; i++) {
        expect(days[i].day.hour, 0);
      }

      // Upcoming-end anchor: before spring-forward transition.
      final upcomingAnchor = DateTime(2026, 3, 8, 0, 30);
      final expectedUpcomingEnd = DateTime(2026, 3, 15, 0, 30);
      // Regression guard: old instant arithmetic would cross the 23-hour day.
      expect(
        upcomingAnchor.add(const Duration(days: 7)),
        isNot(expectedUpcomingEnd),
      );
      expect(
        weeklyReviewUpcomingEndForLocal(upcomingAnchor),
        expectedUpcomingEnd,
      );

      // Tomorrow-reschedule anchor: fall-back day. Old +24h stays on same date.
      final rescheduleAnchor = DateTime(2026, 11, 1, 0, 30);
      final expectedTomorrow = DateTime(2026, 11, 2);
      final oldTomorrow = rescheduleAnchor.add(const Duration(days: 1));
      expect(
        DateTime(oldTomorrow.year, oldTomorrow.month, oldTomorrow.day),
        isNot(expectedTomorrow),
      );
      final calendarTomorrow = DateTime(
        rescheduleAnchor.year,
        rescheduleAnchor.month,
        rescheduleAnchor.day + 1,
      );
      expect(calendarTomorrow, expectedTomorrow);
    },
  );

  test('averageHabitCompliance is zero when there are no habits', () {
    final summary = buildWeeklyReviewSummary(
      now: DateTime(2026, 11, 28, 12),
      completedTasks: const <Task>[],
      openTasks: const <Task>[],
      habits: const <Habit>[],
      habitStatsById: const <String, HabitStatsSummary?>{},
      focusWeekMinutes: const [0, 0, 0, 0, 0, 0, 0],
      upcomingOccurrences: const <OccurrenceCacheData>[],
    );
    expect(summary.habitCompliance, isEmpty);
    expect(summary.averageHabitCompliance, 0);
  });

  testWidgets('WeeklyReviewScreen renders empty state for empty week', (
    tester,
  ) async {
    final summary = WeeklyReviewSummary(
      windowStart: DateTime(2026, 11, 22),
      windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
      completedTasks: const <Task>[],
      habitCompliance: const <WeeklyReviewHabitCompliance>[],
      focusByDay: List<WeeklyReviewDayFocus>.generate(
        7,
        (index) => WeeklyReviewDayFocus(
          day: DateTime(2026, 11, 22 + index),
          minutes: 0,
        ),
      ),
      overdueTasks: const <Task>[],
      unscheduledTasks: const <Task>[],
      upcomingEvents: const <OccurrenceCacheData>[],
    );

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WeeklyReviewScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [weeklyReviewProvider.overrideWith((ref) async => summary)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Nothing to review yet'), findsOneWidget);
    expect(find.text('Wins'), findsNothing);
  });

  testWidgets('WeeklyReviewScreen renders summary sections', (tester) async {
    final summary = WeeklyReviewSummary(
      windowStart: DateTime(2026, 11, 22),
      windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
      completedTasks: [
        _task(
          id: 'c1',
          title: 'Done task',
          completedAt: DateTime(2026, 11, 27).toUtc().millisecondsSinceEpoch,
        ),
      ],
      habitCompliance: const [
        WeeklyReviewHabitCompliance(
          habitId: 'h1',
          name: 'Read',
          compliance7: 0.8,
        ),
      ],
      focusByDay: List<WeeklyReviewDayFocus>.generate(
        7,
        (index) => WeeklyReviewDayFocus(
          day: DateTime(2026, 11, 22 + index),
          minutes: index * 10,
        ),
      ),
      overdueTasks: [
        _task(id: 'o1', title: 'Overdue task', dueDate: '2026-11-20'),
      ],
      unscheduledTasks: [_task(id: 'u1', title: 'Unscheduled task')],
      upcomingEvents: [
        _event(
          id: 'e1',
          title: 'Planning',
          startUtc: DateTime(2026, 11, 29, 9).toUtc().millisecondsSinceEpoch,
        ),
      ],
    );

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WeeklyReviewScreen(),
        ),
        GoRoute(path: '/tasks', builder: (context, state) => const SizedBox()),
        GoRoute(
          path: '/calendar',
          builder: (context, state) => const SizedBox(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [weeklyReviewProvider.overrideWith((ref) async => summary)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Weekly review'), findsOneWidget);
    expect(find.text('Wins'), findsOneWidget);
    expect(find.text('Health'), findsOneWidget);
    expect(find.text('Next week'), findsOneWidget);
    expect(find.text('Overdue task'), findsOneWidget);
    expect(find.text('Planning'), findsOneWidget);
  });

  testWidgets('reschedule shows partial failure feedback', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = _FakeTaskRepository(db, failIds: {'o2'});
    final summary = WeeklyReviewSummary(
      windowStart: DateTime(2026, 11, 22),
      windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
      completedTasks: const <Task>[],
      habitCompliance: const <WeeklyReviewHabitCompliance>[],
      focusByDay: List<WeeklyReviewDayFocus>.generate(
        7,
        (index) => WeeklyReviewDayFocus(
          day: DateTime(2026, 11, 22 + index),
          minutes: 0,
        ),
      ),
      overdueTasks: [
        _task(id: 'o1', title: 'Overdue 1', dueDate: '2026-11-20'),
        _task(id: 'o2', title: 'Overdue 2', dueDate: '2026-11-21'),
      ],
      unscheduledTasks: const <Task>[],
      upcomingEvents: const <OccurrenceCacheData>[],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WeeklyReviewScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          weeklyReviewProvider.overrideWith((ref) async => summary),
          taskRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move to today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to today'));
    await tester.pumpAndSettle();

    expect(repo.updatedIds, ['o1']);
    expect(find.textContaining('1 could not be rescheduled'), findsOneWidget);
  });

  testWidgets('reschedule shows generic failure on unexpected exception', (
    tester,
  ) async {
    final summary = WeeklyReviewSummary(
      windowStart: DateTime(2026, 11, 22),
      windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
      completedTasks: const <Task>[],
      habitCompliance: const <WeeklyReviewHabitCompliance>[],
      focusByDay: List<WeeklyReviewDayFocus>.generate(
        7,
        (index) => WeeklyReviewDayFocus(
          day: DateTime(2026, 11, 22 + index),
          minutes: 0,
        ),
      ),
      overdueTasks: [
        _task(id: 'o1', title: 'Overdue 1', dueDate: '2026-11-20'),
      ],
      unscheduledTasks: const <Task>[],
      upcomingEvents: const <OccurrenceCacheData>[],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WeeklyReviewScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          weeklyReviewProvider.overrideWith((ref) async => summary),
          weeklyReviewRescheduleProvider.overrideWith(
            (ref) => _ThrowingReschedule(ref),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move to today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to today'));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not reschedule overdue tasks. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('reschedule completing after unmount does not throw', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = _FakeTaskRepository(db);
    final pending = Completer<({int rescheduled, int failed})>();
    final summary = WeeklyReviewSummary(
      windowStart: DateTime(2026, 11, 22),
      windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
      completedTasks: const <Task>[],
      habitCompliance: const <WeeklyReviewHabitCompliance>[],
      focusByDay: List<WeeklyReviewDayFocus>.generate(
        7,
        (index) => WeeklyReviewDayFocus(
          day: DateTime(2026, 11, 22 + index),
          minutes: 0,
        ),
      ),
      overdueTasks: [
        _task(id: 'o1', title: 'Overdue 1', dueDate: '2026-11-20'),
      ],
      unscheduledTasks: const <Task>[],
      upcomingEvents: const <OccurrenceCacheData>[],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const WeeklyReviewScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          weeklyReviewProvider.overrideWith((ref) async => summary),
          taskRepositoryProvider.overrideWithValue(repo),
          weeklyReviewRescheduleProvider.overrideWith(
            (ref) => _HangingReschedule(ref, pending.future),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move to tomorrow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to tomorrow'));
    await tester.pump();
    // Unmount the review screen while the reschedule is still in flight.
    // The disposed Ref must not be touched when the future completes.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    pending.complete((rescheduled: 1, failed: 0));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('screen settles when occurrence rebuild never completes', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(_EmptyHabitRepository(db)),
        occurrenceRepositoryProvider.overrideWithValue(
          _HangingRebuildOccurrenceRepository(db),
        ),
      ]),
    );

    expect(find.text('Nothing to review yet'), findsOneWidget);

    // Dispose the scope so pending providers and stream subscribers are
    // torn down before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('screen settles when occurrence window never emits', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(_EmptyHabitRepository(db)),
        occurrenceRepositoryProvider.overrideWithValue(
          _HangingWindowOccurrenceRepository(db),
        ),
      ]),
    );

    expect(find.text('Nothing to review yet'), findsOneWidget);

    // Dispose the scope so pending providers and stream subscribers are
    // torn down before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('screen settles when habits stream never emits', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(_HangingHabitsRepository(db)),
      ]),
    );

    expect(find.text('Nothing to review yet'), findsOneWidget);

    // Dispose the scope so pending providers and stream subscribers are
    // torn down before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('screen settles when habit stats never emit', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(
          _HangingHabitStatsRepository(db),
        ),
      ]),
    );

    expect(find.text('Wins'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('screen settles when focus totals never complete', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(_EmptyHabitRepository(db)),
        focusRepositoryProvider.overrideWithValue(_HangingFocusRepository(db)),
      ]),
    );

    expect(find.text('Nothing to review yet'), findsOneWidget);

    // Dispose the scope so pending providers and stream subscribers are
    // torn down before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('genuine source errors still show the error state', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await _pumpWithBoundedWait(
      tester,
      _reviewApp([
        appDatabaseProvider.overrideWithValue(db),
        taskRepositoryProvider.overrideWithValue(_EmptyTaskRepository(db)),
        habitRepositoryProvider.overrideWithValue(_EmptyHabitRepository(db)),
        focusRepositoryProvider.overrideWithValue(_FailingFocusRepository(db)),
      ]),
    );

    expect(find.text('Could not load weekly review'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}

Widget _reviewApp(List<Override> overrides) {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const WeeklyReviewScreen(),
      ),
    ],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(routerConfig: router),
  );
}

Future<void> _pumpWithBoundedWait(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
  // Bounded pumps only: pumpAndSettle would wait forever on the deliberately
  // unresolved futures used by these regressions.
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byType(AppSkeletonList), findsNothing);
}

class _EmptyTaskRepository extends TaskRepository {
  _EmptyTaskRepository(super.db);

  @override
  Stream<List<Task>> watchOpen({String? listId}) =>
      Stream<List<Task>>.value(const <Task>[]);

  @override
  Stream<List<Task>> watchCompleted({String? listId, int limit = 200}) =>
      Stream<List<Task>>.value(const <Task>[]);
}

class _EmptyHabitRepository extends HabitRepository {
  _EmptyHabitRepository(super.db);

  @override
  Stream<List<Habit>> watchHabits({bool archived = false}) =>
      Stream<List<Habit>>.value(const <Habit>[]);
}

class _HangingRebuildOccurrenceRepository extends OccurrenceRepository {
  _HangingRebuildOccurrenceRepository(super.db);

  @override
  Future<int> rebuildWindow({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) {
    return Completer<int>().future;
  }

  @override
  Stream<List<OccurrenceCacheData>> watchWindow(
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    return Stream<List<OccurrenceCacheData>>.value(
      const <OccurrenceCacheData>[],
    );
  }
}

class _HangingWindowOccurrenceRepository extends OccurrenceRepository {
  _HangingWindowOccurrenceRepository(super.db);

  @override
  Future<int> rebuildWindow({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) {
    return Future<int>.value(0);
  }

  @override
  Stream<List<OccurrenceCacheData>> watchWindow(
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    return Completer<List<OccurrenceCacheData>>().future.asStream();
  }
}

class _HangingHabitsRepository extends HabitRepository {
  _HangingHabitsRepository(super.db);

  @override
  Stream<List<Habit>> watchHabits({bool archived = false}) {
    return Completer<List<Habit>>().future.asStream();
  }
}

class _HangingHabitStatsRepository extends HabitRepository {
  _HangingHabitStatsRepository(super.db);

  @override
  Stream<List<Habit>> watchHabits({bool archived = false}) {
    return Stream<List<Habit>>.value([_habit(id: 'h1', name: 'Read')]);
  }

  @override
  Stream<HabitStatsSummary?> watchHabitStats(String habitId, String todayKey) {
    return Completer<HabitStatsSummary?>().future.asStream();
  }
}

class _HangingFocusRepository extends FocusRepository {
  _HangingFocusRepository(super.db);

  @override
  Future<int> totalFocusMinutes(int fromUtc, int toUtc) {
    return Completer<int>().future;
  }
}

class _FailingFocusRepository extends FocusRepository {
  _FailingFocusRepository(super.db);

  @override
  Future<int> totalFocusMinutes(int fromUtc, int toUtc) async {
    throw StateError('focus unavailable');
  }
}

class _HangingReschedule extends WeeklyReviewReschedule {
  _HangingReschedule(super._ref, this._pending);

  final Future<({int rescheduled, int failed})> _pending;

  @override
  Future<({int rescheduled, int failed})> rescheduleOverdue({
    required List<Task> tasks,
    required DateTime day,
  }) => _pending;
}

class _ThrowingReschedule extends WeeklyReviewReschedule {
  _ThrowingReschedule(super._ref);

  @override
  Future<({int rescheduled, int failed})> rescheduleOverdue({
    required List<Task> tasks,
    required DateTime day,
  }) async {
    throw Exception('unexpected');
  }
}

class _FakeTaskRepository extends TaskRepository {
  _FakeTaskRepository(super.db, {this.failIds = const <String>{}});

  final Set<String> failIds;
  final List<String> updatedIds = <String>[];

  @override
  Future<void> updateTask(
    String id, {
    String? title,
    String? notes,
    int? priority,
    String? Function()? dueDate,
    String? Function()? plannedDate,
    String? Function()? plannedStart,
    String? Function()? plannedEnd,
    int? Function()? dueTime,
    int? Function()? durationMin,
    String? Function()? rrule,
    String? listId,
    bool? pinned,
    bool? wontDo,
    int? sortOrder,
    String? Function()? alarmPreset,
    String? Function()? reminders,
  }) async {
    if (failIds.contains(id)) {
      throw StateError('failed');
    }
    updatedIds.add(id);
  }
}
