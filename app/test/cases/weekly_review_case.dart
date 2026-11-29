import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/habits/habit_stats.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_aggregation.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_models.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_providers.dart';
import 'package:ephemeron/features/weekly_review/presentation/weekly_review_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

  test('window and focus days use calendar arithmetic across DST boundaries', () {
    // Simulate a local spring-forward boundary by using a local DateTime whose
    // calendar arithmetic must stay on midnight dates. Duration subtraction can
    // shift to 23:00/01:00 in DST zones; calendar DateTime(y,m,d-n) does not.
    final now = DateTime(2026, 3, 30, 12, 30);
    final start = weeklyReviewWindowStart(now);
    final expectedStart = DateTime(now.year, now.month, now.day - 6);
    expect(start.year, expectedStart.year);
    expect(start.month, expectedStart.month);
    expect(start.day, expectedStart.day);
    expect(start.hour, 0);
    expect(start.minute, 0);

    final days = buildFocusByDay(const [1, 2, 3, 4, 5, 6, 7], now);
    expect(days, hasLength(7));
    for (var i = 0; i < days.length; i++) {
      final expected = DateTime(now.year, now.month, now.day - (6 - i));
      expect(days[i].day.year, expected.year);
      expect(days[i].day.month, expected.month);
      expect(days[i].day.day, expected.day);
      expect(days[i].day.hour, 0);
      expect(days[i].day.minute, 0);
    }
  });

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
}
