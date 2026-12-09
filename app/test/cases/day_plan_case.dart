import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/planning/day_planner.dart';
import 'package:ephemeron/features/calendar/application/calendar_cache_coordinator.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/quick_add/presentation/detail/task_detail_pane.dart';
import 'package:ephemeron/features/today/application/today_plan.dart';
import 'package:ephemeron/features/today/application/today_providers.dart';
import 'package:ephemeron/features/today/presentation/today_strings.dart';
import 'package:ephemeron/features/today/presentation/today_screen.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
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

class _DelayedOccurrenceRepository extends OccurrenceRepository {
  _DelayedOccurrenceRepository(super.db, this._completer);

  final Completer<List<OccurrenceCacheData>> _completer;

  @override
  Future<List<OccurrenceCacheData>> occurrencesForDay(String dayKey) {
    return _completer.future;
  }
}

class _FailingAfterFirstUpdateTaskRepository extends TaskRepository {
  _FailingAfterFirstUpdateTaskRepository(super.db);

  int updateCalls = 0;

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
    updateCalls++;
    if (updateCalls > 1) {
      throw Exception('boom');
    }
    return super.updateTask(
      id,
      title: title,
      notes: notes,
      priority: priority,
      dueDate: dueDate,
      plannedDate: plannedDate,
      plannedStart: plannedStart,
      plannedEnd: plannedEnd,
      dueTime: dueTime,
      durationMin: durationMin,
      rrule: rrule,
      listId: listId,
      pinned: pinned,
      wontDo: wontDo,
      sortOrder: sortOrder,
      alarmPreset: alarmPreset,
      reminders: reminders,
    );
  }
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
    test('all-day event does not block the working window', () {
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
      expect(snapshot.freeMinutes, 540);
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
      expect(suggestions, hasLength(1));
      expect(suggestions.single.task.id, 'todo');
      expect(suggestions.single.startMinute, 9 * 60);
      expect(suggestions.single.endMinute, 9 * 60 + 30);
    });

    test(
      'due-date-only task occurrence does not block and yields exact free slot',
      () async {
        final db = newTestDb();
        addTearDown(db.close);
        final taskRepo = TaskRepository(db);
        await taskRepo.createTask(title: 'Due only', dueDate: '2026-11-18');

        final occRepo = OccurrenceRepository(db);
        final windowStart = DateTime(2026, 11, 18).toUtc();
        final windowEnd = DateTime(2026, 11, 19).toUtc();
        await occRepo.rebuildWindow(
          windowStartUtc: windowStart,
          windowEndUtc: windowEnd,
        );

        final rows = await (db.select(
          db.occurrenceCache,
        )..where((c) => c.sourceType.equals('task'))).get();
        expect(rows, hasLength(1));
        expect(rows.single.endUtc - rows.single.startUtc, msPerDay - 1);

        final day = DateTime(2026, 11, 18);
        final snapshot = buildTodayPlanSnapshot(
          occurrences: rows,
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
        expect(snapshot.freeMinutes, 540);

        final suggestions = suggestTodayPlan(
          occurrences: rows,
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
        expect(suggestions, hasLength(1));
        expect(suggestions.single.startMinute, 9 * 60);
        expect(suggestions.single.endMinute, 9 * 60 + 30);
      },
    );

    test('cross-midnight busy interval clips to day bounds', () {
      final day = DateTime(2026, 11, 18);
      final intervals = busyIntervalsFromOccurrences([
        _occurrence(
          id: 'cross',
          start: DateTime(2026, 11, 17, 22, 0),
          end: DateTime(2026, 11, 18, 10, 0),
        ),
      ], day);

      expect(intervals, hasLength(1));
      expect(intervals.single.startMinute, 0);
      expect(intervals.single.endMinute, 10 * 60);

      final slot = suggestNextFreeSlot(
        occurrences: [
          _occurrence(
            id: 'cross',
            start: DateTime(2026, 11, 17, 22, 0),
            end: DateTime(2026, 11, 18, 10, 0),
          ),
        ],
        task: _task(id: 't1', title: 'T', durationMin: 30),
        day: day,
      );
      expect(slot, isNotNull);
      expect(slot!.startMinute, 10 * 60);
      expect(slot.endMinute, 10 * 60 + 30);
    });

    test('all-day task occurrence with 23h-1ms duration does not block', () {
      final day = DateTime(2026, 11, 18);
      final dayStartUtc = DateTime(2026, 11, 18).toUtc().millisecondsSinceEpoch;
      final duration = const Duration(hours: 23).inMilliseconds - 1;
      final occurrences = [
        OccurrenceCacheData(
          id: 'task-occ-dst',
          eventId: 'task-dst',
          title: 'DST all-day task',
          startUtc: dayStartUtc,
          endUtc: dayStartUtc + duration,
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
      expect(snapshot.freeMinutes, 540);

      final slot = suggestNextFreeSlot(
        occurrences: occurrences,
        task: _task(id: 'todo', title: 'Todo', durationMin: 30),
        day: day,
      );
      expect(slot, isNotNull);
      expect(slot!.startMinute, 9 * 60);
    });

    test('timed event still blocks the working window', () {
      final day = DateTime(2026, 11, 18);
      final snapshot = buildTodayPlanSnapshot(
        occurrences: [
          _occurrence(
            id: 'meeting',
            start: DateTime(2026, 11, 18, 10),
            end: DateTime(2026, 11, 18, 11),
          ),
        ],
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
      expect(snapshot.freeMinutes, 480);
      expect(snapshot.plannedTaskMinutes, 0);
    });

    test('plan window clamps to the remaining minutes of the day', () {
      final atStart = buildTodayPlanSnapshot(
        occurrences: const <OccurrenceCacheData>[],
        tasks: const <Task>[],
        day: DateTime(2026, 11, 18, 9, 0),
      );
      expect(atStart.freeMinutes, 540);

      final midday = buildTodayPlanSnapshot(
        occurrences: const <OccurrenceCacheData>[],
        tasks: const <Task>[],
        day: DateTime(2026, 11, 18, 12, 0),
      );
      expect(midday.freeMinutes, 360);

      final late = buildTodayPlanSnapshot(
        occurrences: const <OccurrenceCacheData>[],
        tasks: const <Task>[],
        day: DateTime(2026, 11, 18, 17, 30),
      );
      expect(late.freeMinutes, 30);

      final pastEnd = buildTodayPlanSnapshot(
        occurrences: const <OccurrenceCacheData>[],
        tasks: const <Task>[],
        day: DateTime(2026, 11, 18, 18, 30),
      );
      expect(pastEnd.freeMinutes, 0);
    });

    test('suggestions respect the remaining window from the plan day', () {
      final middaySlot = suggestNextFreeSlot(
        occurrences: const <OccurrenceCacheData>[],
        task: _task(id: 't1', title: 'T', durationMin: 30),
        day: DateTime(2026, 11, 18, 12, 0),
      );
      expect(middaySlot, isNotNull);
      final middayPlacement = middaySlot!;
      expect(middayPlacement.startMinute, 12 * 60);
      expect(middayPlacement.endMinute, 12 * 60 + 30);

      final lateSlot = suggestNextFreeSlot(
        occurrences: const <OccurrenceCacheData>[],
        task: _task(id: 't1', title: 'T', durationMin: 30),
        day: DateTime(2026, 11, 18, 17, 30),
      );
      expect(lateSlot, isNotNull);
      final latePlacement = lateSlot!;
      expect(latePlacement.startMinute, 17 * 60 + 30);
      expect(latePlacement.endMinute, 18 * 60);

      final pastEndSlot = suggestNextFreeSlot(
        occurrences: const <OccurrenceCacheData>[],
        task: _task(id: 't1', title: 'T', durationMin: 30),
        day: DateTime(2026, 11, 18, 18, 30),
      );
      expect(pastEndSlot, isNull);
    });
  });

  group('TodayStrings minutes', () {
    final strings = const TodayStrings();

    test('planned and free minute labels handle zero and sub-hour values', () {
      expect(strings.plannedMinutes(0), '0 min planned');
      expect(strings.freeMinutesLabel(0), '0 min free');
      expect(strings.plannedMinutes(1), '1 min planned');
      expect(strings.freeMinutesLabel(1), '1 min free');
      expect(strings.plannedMinutes(59), '59 min planned');
      expect(strings.freeMinutesLabel(59), '59 min free');
    });

    test(
      'planned and free minute labels format hour and hour-minute values',
      () {
        expect(strings.plannedMinutes(60), '1 h planned');
        expect(strings.freeMinutesLabel(60), '1 h free');
        expect(strings.plannedMinutes(61), '1 h 1 min planned');
        expect(strings.freeMinutesLabel(90), '1 h 30 min free');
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

    testWidgets('partial failure keeps first placement and marks dirty', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime(2026, 11, 18, 8, 0);
      final repo = TaskRepository(db);
      await repo.createTask(
        title: 'First',
        dueDate: '2026-11-18',
        durationMin: 60,
        priority: 2,
      );
      await repo.createTask(
        title: 'Second',
        dueDate: '2026-11-18',
        durationMin: 60,
        priority: 1,
      );

      final failingRepo = _FailingAfterFirstUpdateTaskRepository(db);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          deviceNowProvider.overrideWithValue(() => now),
          taskRepositoryProvider.overrideWithValue(failingRepo),
          calendarRangeOccurrencesProvider.overrideWith((ref, range) async* {
            yield const <OccurrenceCacheData>[];
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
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

      await tester.tap(find.byKey(const ValueKey<String>('today-plan-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('today-plan-apply')));
      await tester.pumpAndSettle();

      final tasks = await db.select(db.tasks).get();
      final first = tasks.singleWhere((t) => t.title == 'First');
      final second = tasks.singleWhere((t) => t.title == 'Second');
      expect(first.plannedDate, '2026-11-18');
      expect(first.plannedStart, '2026-11-18T09:00');
      expect(second.plannedStart, isNull);

      expect(find.text('Applied 1 of 2 placements.'), findsOneWidget);
      expect(container.read(occurrenceDirtyProvider), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    });
  });

  group('TaskDetailPane schedule next free slot', () {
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
              body: TaskDetailPane(
                taskId: taskId,
                occurrenceDate: occurrenceDate,
                onEdit: () {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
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
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle(const Duration(milliseconds: 200));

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

    testWidgets('dismissing sheet while scheduling does not pop route', (
      tester,
    ) async {
      final completer = Completer<List<OccurrenceCacheData>>();
      addTearDown(() {
        if (!completer.isCompleted) completer.complete(const []);
      });
      try {
        await seedTask(dueDate: '2026-11-18', title: 'Write report');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(sheetDb),
              occurrenceRepositoryProvider.overrideWithValue(
                _DelayedOccurrenceRepository(sheetDb, completer),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: TaskDetailPane(
                            taskId: 't1',
                            occurrenceDate: '2026-11-18',
                            onEdit: () {},
                            onClose: () {},
                          ),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Schedule next free slot'), findsOneWidget);

        await tester.tap(find.text('Schedule next free slot'));
        await tester.pump();
        // Let the delayed occurrence read finish while the pane is on the stack.
        completer.complete(const <OccurrenceCacheData>[]);
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle(const Duration(milliseconds: 200));

        // The pane must close through its callback, not by popping the route:
        // the underlying home page must never be revealed.
        expect(find.text('open'), findsNothing);
      } finally {
        await tearDownSheet(tester);
      }
    });
  });
}
