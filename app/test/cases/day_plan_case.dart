import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/planning/day_planner.dart';
import 'package:ephemeron/features/calendar/application/calendar_cache_coordinator.dart';
import 'package:ephemeron/features/calendar/presentation/task_action_sheet.dart';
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

    test('all-day task occurrence with msPerDay-1 duration does not block', () {
      final day = DateTime(2026, 11, 18);
      final dayStartUtc = DateTime(2026, 11, 18).toUtc().millisecondsSinceEpoch;
      final occurrences = [
        OccurrenceCacheData(
          id: 'task-occ-1',
          eventId: 'task-1',
          title: 'Due task',
          startUtc: dayStartUtc,
          endUtc: dayStartUtc + msPerDay - 1,
          dayKey: '2026-11-18',
          sourceType: 'task',
        ),
      ];
      final snapshot = buildTodayPlanSnapshot(
        occurrences: occurrences,
        tasks: [
          _task(
            id: 'todo',
            title: 'Todo',
            dueDate: '2026-11-18',
            durationMin: 30,
          ),
        ],
        day: day,
      );
      expect(snapshot.freeMinutes, greaterThan(0));

      final suggestions = suggestTodayPlan(
        occurrences: occurrences,
        tasks: [
          _task(
            id: 'todo',
            title: 'Todo',
            dueDate: '2026-11-18',
            durationMin: 30,
          ),
        ],
        day: day,
      );
      expect(suggestions, isNotEmpty);
      expect(suggestions.single.startMinute, 9 * 60);
    });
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
            calendarRangeOccurrencesProvider.overrideWith((ref, range) async* {
              yield const <OccurrenceCacheData>[];
            }),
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

  group('TaskActionSheet schedule next free slot', () {
    late AppDatabase sheetDb;
    setUpAll(() => sheetDb = newTestDb());
    setUp(() => resetTestDb(sheetDb));
    tearDownAll(() => sheetDb.close());

    Future<void> seedTask({
      String id = 't1',
      String title = 'Task',
      String? dueDate,
      String? rrule,
      String? seriesId,
      String? recurrenceKey,
    }) async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await sheetDb
          .into(sheetDb.tasks)
          .insert(
            TasksCompanion.insert(
              id: id,
              title: Value(title),
              dueDate: Value(dueDate),
              rrule: Value(rrule),
              seriesId: Value(seriesId),
              recurrenceKey: Value(recurrenceKey),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    Future<void> pumpSheet(
      WidgetTester tester, {
      required String taskId,
      required String occurrenceDate,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(sheetDb),
            calendarRangeOccurrencesProvider.overrideWith((ref, range) async* {
              yield const <OccurrenceCacheData>[];
            }),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showTaskActionSheet(
                    ctx,
                    taskId: taskId,
                    occurrenceDate: occurrenceDate,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    Future<void> tearDownSheet(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 7));
    }

    testWidgets('normal task schedules next free slot', (tester) async {
      try {
        await seedTask(dueDate: '2026-11-18', title: 'Write report');
        await pumpSheet(tester, taskId: 't1', occurrenceDate: '2026-11-18');
        expect(find.text('Schedule next free slot'), findsOneWidget);

        await tester.tap(find.text('Schedule next free slot'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final row = await (sheetDb.select(
          sheetDb.tasks,
        )..where((t) => t.id.equals('t1'))).getSingle();
        expect(row.plannedDate, '2026-11-18');
        expect(row.plannedStart, '2026-11-18T09:00');
        expect(row.plannedEnd, '2026-11-18T09:30');
        expect(row.dueDate, '2026-11-18');
      } finally {
        await tearDownSheet(tester);
      }
    });

    testWidgets('projected recurring occurrence hides schedule action', (
      tester,
    ) async {
      try {
        await seedTask(
          id: 't1',
          title: 'Recur',
          dueDate: '2020-01-01',
          rrule: 'FREQ=DAILY',
          seriesId: 's1',
          recurrenceKey: '2020-01-01',
        );
        await pumpSheet(tester, taskId: 't1', occurrenceDate: '2020-01-02');
        expect(find.text('Schedule next free slot'), findsNothing);
      } finally {
        await tearDownSheet(tester);
      }
    });
  });
}
