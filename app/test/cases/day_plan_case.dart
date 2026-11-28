import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/planning/day_planner.dart';
import 'package:ephemeron/features/calendar/application/calendar_cache_coordinator.dart';
import 'package:ephemeron/features/today/application/today_plan.dart';
import 'package:ephemeron/features/today/application/today_providers.dart';
import 'package:ephemeron/features/today/presentation/today_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

Task _task({
  required String id,
  required String title,
  String? dueDate,
  String? plannedDate,
  String? plannedStart,
  String? plannedEnd,
  int? durationMin,
  int? dueTime,
  int priority = 0,
  bool wontDo = false,
  int? completedAt,
}) {
  return Task(
    id: id,
    title: title,
    priority: priority,
    dueDate: dueDate,
    plannedDate: plannedDate,
    plannedStart: plannedStart,
    plannedEnd: plannedEnd,
    durationMin: durationMin,
    dueTime: dueTime,
    pinned: false,
    wontDo: wontDo,
    completedAt: completedAt,
    sortOrder: 0,
    createdAt: 0,
    updatedAt: 0,
    dirty: false,
  );
}

OccurrenceCacheData _occurrence({
  required String id,
  required DateTime start,
  required DateTime end,
  String sourceType = 'event',
  String? title,
}) {
  return OccurrenceCacheData(
    id: id,
    eventId: id,
    title: title ?? id,
    startUtc: start.toUtc().millisecondsSinceEpoch,
    endUtc: end.toUtc().millisecondsSinceEpoch,
    dayKey: dateKey(start),
    sourceType: sourceType,
  );
}

void main() {
  group('DayPlanner', () {
    const planner = DayPlanner();

    test('places tasks around overlapping busy intervals', () {
      final result = planner.plan(
        busyIntervals: const [
          BusyInterval(startMinute: 9 * 60, endMinute: 10 * 60),
          BusyInterval(startMinute: 9 * 60 + 30, endMinute: 10 * 60 + 30),
        ],
        tasks: const [
          PlanTask(id: 'a', durationMin: 30),
          PlanTask(id: 'b', durationMin: 60),
        ],
      );

      expect(result.placements, hasLength(2));
      expect(result.placements[0].taskId, 'a');
      expect(result.placements[0].startMinute, 10 * 60 + 30);
      expect(result.placements[0].endMinute, 11 * 60);
      expect(result.placements[1].taskId, 'b');
      expect(result.placements[1].startMinute, 11 * 60);
      expect(result.placements[1].endMinute, 12 * 60);
    });

    test('returns no placement when no slot fits', () {
      final result = planner.plan(
        busyIntervals: const [
          BusyInterval(startMinute: 9 * 60, endMinute: 18 * 60),
        ],
        tasks: const [PlanTask(id: 'a', durationMin: 30)],
      );

      expect(result.placements, isEmpty);
      expect(result.freeMinutes, 0);
    });

    test('all-day busy interval blocks the working window', () {
      final result = planner.plan(
        busyIntervals: const [BusyInterval(startMinute: 0, endMinute: 24 * 60)],
        tasks: const [PlanTask(id: 'a', durationMin: 30)],
      );

      expect(result.placements, isEmpty);
      expect(result.freeMinutes, 0);
    });

    test('existing planned block stays busy', () {
      final result = planner.plan(
        busyIntervals: const [
          BusyInterval(startMinute: 9 * 60, endMinute: 10 * 60),
        ],
        tasks: const [PlanTask(id: 'a', durationMin: 60)],
      );

      expect(result.placements.single.startMinute, 10 * 60);
      expect(result.placements.single.endMinute, 11 * 60);
    });

    test('respects working window edges', () {
      final result = planner.plan(
        busyIntervals: const [],
        tasks: const [
          PlanTask(id: 'a', durationMin: 30),
          PlanTask(id: 'b', durationMin: 30),
        ],
        window: const DayPlanWindow(startMinute: 17 * 60, endMinute: 18 * 60),
      );

      expect(result.placements, hasLength(2));
      expect(result.placements.first.startMinute, 17 * 60);
      expect(result.placements.last.endMinute, 18 * 60);
    });
  });

  group('today plan helpers', () {
    test(
      'all-day event makes day busy and excludes planned/completed tasks',
      () {
        final day = DateTime(2026, 11, 18);
        final snapshot = buildTodayPlanSnapshot(
          occurrences: [
            _occurrence(
              id: 'all-day',
              start: DateTime(2026, 11, 18),
              end: DateTime(2026, 11, 19),
            ),
          ],
          tasks: [
            _task(
              id: 'planned',
              title: 'Planned',
              plannedDate: '2026-11-18',
              plannedStart: '2026-11-18T09:00',
              plannedEnd: '2026-11-18T10:00',
              durationMin: 60,
            ),
            _task(
              id: 'done',
              title: 'Done',
              dueDate: '2026-11-18',
              completedAt: 1,
            ),
            _task(
              id: 'todo',
              title: 'Todo',
              dueDate: '2026-11-18',
              durationMin: 30,
            ),
          ],
          day: day,
        );
        expect(snapshot.freeMinutes, 0);
        expect(snapshot.plannedTaskMinutes, 60);

        final suggestions = suggestTodayPlan(
          occurrences: [
            _occurrence(
              id: 'all-day',
              start: DateTime(2026, 11, 18),
              end: DateTime(2026, 11, 19),
            ),
          ],
          tasks: [
            _task(
              id: 'planned',
              title: 'Planned',
              plannedDate: '2026-11-18',
              plannedStart: '2026-11-18T09:00',
              plannedEnd: '2026-11-18T10:00',
            ),
            _task(
              id: 'done',
              title: 'Done',
              dueDate: '2026-11-18',
              completedAt: 1,
            ),
            _task(
              id: 'todo',
              title: 'Todo',
              dueDate: '2026-11-18',
              durationMin: 30,
            ),
          ],
          day: day,
        );
        expect(suggestions, isEmpty);
      },
    );
  });

  group('TodayScreen plan day', () {
    late AppDatabase db;
    setUpAll(() => db = newTestDb());
    setUp(() => resetTestDb(db));
    tearDownAll(() => db.close());

    testWidgets('shows day load and applies plan preview', (tester) async {
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 11, 18, 8, 0);
      final repo = TaskRepository(db);
      await repo.createTask(
        title: 'Write report',
        dueDate: '2026-11-18',
        durationMin: 60,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            deviceNowProvider.overrideWithValue(() => now),
            calendarRangeOccurrencesProvider.overrideWith(
              (ref, range) => Stream<List<OccurrenceCacheData>>.value(const []),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: TodayScreen(now: now),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('planned'), findsWidgets);
      expect(find.textContaining('free'), findsWidgets);
      expect(
        find.byKey(const ValueKey<String>('today-plan-day')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey<String>('today-plan-day')));
      await tester.pumpAndSettle();

      expect(find.text('Plan day'), findsWidgets);
      expect(find.text('Write report'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey<String>('today-plan-apply')));
      await tester.pumpAndSettle();

      final tasks = await db.select(db.tasks).get();
      final task = tasks.singleWhere((t) => t.title == 'Write report');
      expect(task.plannedDate, '2026-11-18');
      expect(task.plannedStart, '2026-11-18T09:00');
      expect(task.plannedEnd, '2026-11-18T10:00');
      expect(task.dueDate, '2026-11-18');
      expect(task.dueTime, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    });
  });
}
