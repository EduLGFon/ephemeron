import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/time/local_day.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/pending_operations_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/data/services/alarm_cancel.dart';
import 'package:ephemeron/data/services/week_calendar_data.dart';
import 'package:ephemeron/features/alarms/data/alarm_repository.dart';
import 'package:ephemeron/features/sync/domain/sync_issue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() async {
    await resetTestDb(db);
    await db.customStatement('DROP TRIGGER IF EXISTS fail_outbox');
  });
  tearDownAll(() => db.close());

  test('B03 task create and outbox enqueue roll back together', () async {
    await db.customStatement(
      "CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'fail'); END;",
    );
    final repo = TaskRepository(db);
    await expectLater(repo.createTask(title: 'Rolled back'), throwsA(anything));
    expect(await db.select(db.tasks).get(), isEmpty);
    expect(await db.select(db.outbox).get(), isEmpty);
  });

  test('B03 batch soft-delete is all-or-nothing when enqueue fails', () async {
    final repo = TaskRepository(db);
    final a = await repo.createTask(title: 'A');
    final b = await repo.createTask(title: 'B');
    await db.customStatement(
      "CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'fail'); END;",
    );
    await expectLater(repo.softDeleteTasks([a, b]), throwsA(anything));
    final rows = await db.select(db.tasks).get();
    expect(rows.every((r) => r.deletedAt == null), isTrue);
  });

  test(
    'B03/B04 habit log write rolls back when outbox enqueue fails',
    () async {
      final repo = HabitRepository(db);
      final id = await repo.createHabit(
        name: 'Read',
        startDate: '2026-03-01',
        goalAmount: 10,
      );
      await db.customStatement(
        "CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'fail'); END;",
      );
      await expectLater(repo.addAmount(id, '2026-03-02', 2), throwsA(anything));
      expect(await repo.logFor(id, '2026-03-02'), isNull);
    },
  );

  test('B04 concurrent habit increments keep one row with exact sum', () async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Read',
      startDate: '2026-03-01',
      goalAmount: 100,
    );
    await Future.wait(
      List.generate(20, (_) => repo.addAmount(id, '2026-03-02', 1)),
    );
    final logs = await repo.watchLogs(id).first;
    expect(logs, hasLength(1));
    expect(logs.single.amount, 20);
    await expectLater(
      db
          .into(db.habitLogs)
          .insert(
            HabitLogsCompanion.insert(
              id: 'dup',
              habitId: id,
              dayKey: '2026-03-02',
              createdAt: 1,
              updatedAt: 1,
            ),
          ),
      throwsA(anything),
    );
  });

  test(
    'B10 createTask persists immutable seriesOrigin across successors',
    () async {
      final repo = TaskRepository(db);
      final id = await repo.createTask(
        title: 'Series',
        dueDate: '2026-03-02',
        rrule: 'FREQ=DAILY;COUNT=3',
      );
      final first = await repo.getTask(id);
      expect(first!.seriesOrigin, '2026-03-02');
      await repo.completeTask(id, at: DateTime.utc(2026, 3, 2, 10));
      final open = await repo.evalSmartList({'showCompleted': false});
      expect(open.single.seriesOrigin, '2026-03-02');
    },
  );

  test(
    'B11 pending undo claim loses to cancel and cancel reports false',
    () async {
      final pending = PendingOperationsRepository(db);
      final first = await pending.enqueue(
        entity: 'task',
        entityId: 't1',
        op: 'delete',
      );
      final claimed = await pending.claim(first);
      expect(claimed, isNotNull);
      expect(await pending.cancel(first), isFalse);
      expect(await pending.claim(first), isNull);
      final second = await pending.enqueue(
        entity: 'task',
        entityId: 't2',
        op: 'delete',
      );
      expect(await pending.cancel(second), isTrue);
      expect(await pending.claim(second), isNull);
    },
  );

  test('B06 failed native cancel keeps alarm row scheduled', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('ephemeron/alarms'),
      (call) async => throw PlatformException(code: 'FAIL'),
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('ephemeron/alarms'),
        null,
      ),
    );
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'a1',
            sourceType: 'task',
            sourceId: 't1',
            fireAtUtc: DateTime(2026, 3, 2).millisecondsSinceEpoch,
            requestCode: const Value(55),
            state: const Value('scheduled'),
          ),
        );
    await cancelAlarmsForEntity(db, 't1');
    var row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals('a1'))).getSingle();
    expect(row.state, 'scheduled');
    await AlarmRepository(db).cancelForSource('task', 't1');
    row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals('a1'))).getSingle();
    expect(row.state, 'scheduled');
  });

  test('B14 pagination limit diagnostic label is allowed and specific', () {
    expect(syncErrorLabel('pagination limit'), 'Pagination limit');
  });

  test('B16 week calendar keeps midnight-local days across DST', () {
    final start = DateTime(2026, 3, 7);
    final days = buildWeekCalendar(
      occurrences: const <OccurrenceCacheData>[],
      weekStart: start,
      dayCount: 4,
    );
    expect(days.map((d) => dateKey(d.date)), [
      '2026-03-07',
      '2026-03-08',
      '2026-03-09',
      '2026-03-10',
    ]);
    expect(days.every((d) => d.date.hour == 0), isTrue);
  });

  test('B13 localDayProvider rolls once at injected midnight timer', () {
    var now = DateTime(2026, 3, 8, 23, 59);
    void Function()? fire;
    final container = ProviderContainer(
      overrides: [
        deviceNowProvider.overrideWithValue(() => now),
        localDayTimerFactoryProvider.overrideWithValue((duration, callback) {
          fire = callback;
          return Timer(const Duration(days: 999), () {});
        }),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(localDayProvider), '2026-03-08');
    now = DateTime(2026, 3, 9, 0, 1);
    fire!();
    expect(container.read(localDayProvider), '2026-03-09');
  });
}
