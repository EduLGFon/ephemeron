import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/alarms/data/alarm_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

String _tomorrowKey() {
  final t = DateTime.now().toUtc().add(const Duration(days: 1));
  return '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';
}

/// Local "HH:mm" that is [ahead] from now, matching habit reminderTime.
String _localTimeAhead(Duration ahead) {
  final t = DateTime.now().add(ahead);
  return '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
}

late AppDatabase db;

void main() {
  setUpAll(() async {
    db = newTestDb();
  });
  tearDownAll(() async {});
  // Tests run with TargetPlatform.android, so AlarmScheduler reaches the
  // MethodChannel: stub it instead of touching the OS.
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ephemeron/alarms');
  setUp(() async {
    await resetTestDb(db);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test('task custom offsets schedule one reminder each', () async {
    final tasks = TaskRepository(db);
    final id = await tasks.createTask(
      title: 'Dentist',
      dueDate: _tomorrowKey(),
      dueTime: 12 * 60,
      reminders: '[30,0]',
      alarmPreset: 'full_short',
    );
    final n = await AlarmRepository(db).rebuildWindow();
    expect(n, greaterThanOrEqualTo(3));
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('%$id%'))).get();
    final reminders = rows.where((r) => r.kind == 'reminder').toList();
    final alarms = rows.where((r) => r.kind == 'alarm').toList();
    expect(reminders.map((r) => r.sourceId), contains('$id#r30'));
    expect(reminders.map((r) => r.sourceId), contains('$id#r0'));
    expect(alarms.single.sourceId, id);
    expect(alarms.single.preset, 'full_short');
    // Reminder fires precede the alarm fire.
    final alarmFire = alarms.single.fireAtUtc;
    for (final r in reminders) {
      expect(r.fireAtUtc, lessThanOrEqualTo(alarmFire));
    }
  });

  test('task without reminders keeps at-time-only default', () async {
    final tasks = TaskRepository(db);
    final id = await tasks.createTask(
      title: 'Call',
      dueDate: _tomorrowKey(),
      dueTime: 9 * 60,
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('%$id%'))).get();
    expect(rows.where((r) => r.kind == 'reminder'), hasLength(1));
    expect(rows.where((r) => r.kind == 'alarm'), isEmpty);
  });

  test('due-tomorrow candidates clamp to 09-17', () async {
    final tasks = TaskRepository(db);
    final dayAfter = () {
      final t = DateTime.now().toUtc().add(const Duration(days: 2));
      return '${t.year.toString().padLeft(4, '0')}-'
          '${t.month.toString().padLeft(2, '0')}-'
          '${t.day.toString().padLeft(2, '0')}';
    }();
    await tasks.createTask(title: 'Early', dueDate: dayAfter, dueTime: 8 * 60);
    await tasks.createTask(title: 'Noon', dueDate: dayAfter, dueTime: 12 * 60);
    await tasks.createTask(title: 'Late', dueDate: dayAfter, dueTime: 23 * 60);
    await tasks.createTask(title: 'None', dueDate: dayAfter);
    await AlarmRepository(db).rebuildWindow();
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceType.equals('task_due_tomorrow'))).get();
    expect(rows, hasLength(4));
    final hours = rows
        .map(
          (r) => DateTime.fromMillisecondsSinceEpoch(
            r.fireAtUtc,
            isUtc: true,
          ).toLocal().hour,
        )
        .toSet();
    expect(hours, containsAll([9, 12, 17]));
  });

  test(
    'rebuildWindow dueTomorrowEnabled false adds no task_due_tomorrow',
    () async {
      final tasks = TaskRepository(db);
      await tasks.createTask(
        title: 'Tomorrow',
        dueDate: _tomorrowKey(),
        dueTime: 12 * 60,
      );
      await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
      final rows = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.sourceType.equals('task_due_tomorrow'))).get();
      expect(rows, isEmpty);
    },
  );

  test('habit with alarm preset schedules one alarm row', () async {
    final id = await HabitRepository(db).createHabit(
      name: 'Stretch',
      reminderTime: _localTimeAhead(const Duration(hours: 2)),
      alarmPreset: 'full_long',
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('$id@%'))).get();
    expect(rows, hasLength(1));
    expect(rows.single.sourceType, 'habit');
    expect(rows.single.kind, 'alarm');
    expect(rows.single.preset, 'full_long');
  });

  for (final preset in <String?>['notification', null]) {
    test('habit with ${preset ?? 'no'} preset uses one reminder row', () async {
      final id = await HabitRepository(db).createHabit(
        name: 'Read',
        reminderTime: _localTimeAhead(const Duration(hours: 2)),
        alarmPreset: preset,
      );
      await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
      final rows = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.sourceId.like('$id@%'))).get();
      expect(rows, hasLength(1));
      expect(rows.single.sourceType, 'habit_reminder');
      expect(rows.single.kind, 'reminder');
      expect(rows.single.preset, 'notification');
    });
  }

  test('firing habit row blocks the next occurrence until dismissed', () async {
    final id = await HabitRepository(db).createHabit(
      name: 'Walk',
      reminderTime: _localTimeAhead(const Duration(hours: 2)),
    );
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month}-${now.day}';
    const firedId = 'habit-fired-today';
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: firedId,
            sourceType: 'habit_reminder',
            sourceId: '$id@$todayKey',
            fireAtUtc:
                DateTime.now().toUtc().millisecondsSinceEpoch - 60 * 1000,
            requestCode: const Value(9000),
            state: const Value('fired'),
            kind: const Value('reminder'),
            preset: const Value('notification'),
          ),
        );
    Future<List<AlarmsIndexData>> futureRows() {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      return (db.select(db.alarmsIndex)..where(
            (a) =>
                a.sourceId.like('$id@%') & a.fireAtUtc.isBiggerThanValue(now),
          ))
          .get();
    }

    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    expect(await futureRows(), isEmpty);

    await (db.update(db.alarmsIndex)..where((a) => a.id.equals(firedId))).write(
      const AlarmsIndexCompanion(state: Value('dismissed')),
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final rows = await futureRows();
    expect(rows, hasLength(1));
    expect(rows.single.sourceType, 'habit_reminder');
  });

  test('preserves a ringing request code and plans around it', () async {
    const firedId = 'ringing';
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: firedId,
            sourceType: 'task_reminder',
            sourceId: 'old#r0',
            fireAtUtc:
                DateTime.now().toUtc().millisecondsSinceEpoch - 60 * 1000,
            requestCode: const Value(100000),
            state: const Value('fired'),
            kind: const Value('reminder'),
            preset: const Value('notification'),
          ),
        );
    await TaskRepository(
      db,
    ).createTask(title: 'Tomorrow', dueDate: _tomorrowKey(), dueTime: 23 * 60);
    final planned = await AlarmRepository(db)
        .rebuildWindow(dueTomorrowEnabled: false);
    expect(planned, 1);
    final preserved = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals(firedId))).getSingleOrNull();
    expect(preserved, isNot(null));
    expect(preserved!.state, 'fired');
    expect(preserved.requestCode, 100000);
    final scheduled = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.state.equals('scheduled'))).get();
    expect(scheduled.map((r) => r.requestCode), [100001]);
  });

  test(
    'snoozed rows survive rebuildWindow and keep their request code',
    () async {
      const snoozedId = 'snoozed-ring';
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: snoozedId,
              sourceType: 'task_reminder',
              sourceId: 'old#r0',
              fireAtUtc:
                  DateTime.now().toUtc().millisecondsSinceEpoch +
                  10 * 60 * 1000,
              requestCode: const Value(100000),
              state: const Value('snoozed'),
              kind: const Value('reminder'),
              preset: const Value('notification'),
            ),
          );
      await TaskRepository(db).createTask(
        title: 'Tomorrow',
        dueDate: _tomorrowKey(),
        dueTime: 23 * 60,
      );
      final planned = await AlarmRepository(db)
          .rebuildWindow(dueTomorrowEnabled: false);
      expect(planned, 1);
      final preserved = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.id.equals(snoozedId))).getSingleOrNull();
      expect(preserved, isNot(null));
      expect(preserved!.state, 'snoozed');
      expect(preserved.requestCode, 100000);
      final scheduled = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.state.equals('scheduled'))).get();
      expect(scheduled.map((r) => r.requestCode), [100001]);
    },
  );

  test('scheduled focus alarm survives rebuildWindow', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    final fireAt = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'focus1',
            sourceType: 'focus',
            sourceId: 'focus1',
            fireAtUtc: fireAt,
            requestCode: const Value(4242),
            state: const Value('scheduled'),
            kind: const Value('alarm'),
            title: const Value('Focus done'),
            preset: const Value('notification'),
            phase: const Value('focus'),
            body: const Value('Focus complete'),
          ),
        );
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'focus1',
            startUtc: nowMs,
            targetEndUtc: Value(fireAt),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );

    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);

    final row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals('focus1'))).getSingle();
    expect(row.state, 'scheduled');
    expect(row.requestCode, 4242);
    expect(
      calls.where(
        (c) =>
            c.method == 'cancel' && (c.arguments as Map)['requestCode'] == 4242,
      ),
      isEmpty,
    );
  });

  test('focus alarms without a live matching session are cancelled', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final fireAt = nowMs + 3600000;

    Future<void> seedAlarm(String id, int code) async {
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: id,
              sourceType: 'focus',
              sourceId: id,
              fireAtUtc: fireAt,
              requestCode: Value(code),
              state: const Value('scheduled'),
              kind: const Value('alarm'),
              preset: const Value('notification'),
            ),
          );
    }

    Future<void> seedSession(
      String id, {
      required int target,
      int? endUtc,
    }) async {
      await db
          .into(db.focusSessions)
          .insert(
            FocusSessionsCompanion.insert(
              id: id,
              startUtc: nowMs,
              targetEndUtc: Value(target),
              endUtc: Value(endUtc),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
    }

    await seedAlarm('focus-live', 5001);
    await seedAlarm('focus-deleted', 5002);
    await seedAlarm('focus-ended', 5003);
    await seedAlarm('focus-mismatch', 5004);
    await seedSession('focus-live', target: fireAt);
    await seedSession('focus-ended', target: fireAt, endUtc: nowMs);
    await seedSession('focus-mismatch', target: fireAt + 60000);

    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);

    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceType.equals('focus'))).get();
    expect(rows.map((r) => r.id), ['focus-live']);
    expect(rows.single.requestCode, 5001);
    final cancelled = calls
        .where((c) => c.method == 'cancel')
        .map((c) => (c.arguments as Map)['requestCode'])
        .toSet();
    expect(cancelled, containsAll([5002, 5003, 5004]));
    expect(cancelled, isNot(contains(5001)));
  });

  test('cancelForHabitDay removes a snoozed habit row', () async {
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'snoozed-habit',
            sourceType: 'habit_reminder',
            sourceId: 'h9@2026-01-02',
            fireAtUtc:
                DateTime.now().toUtc().millisecondsSinceEpoch + 10 * 60 * 1000,
            requestCode: const Value(3),
            state: const Value('snoozed'),
          ),
        );
    await AlarmRepository(db).cancelForHabitDay('h9', '2026-01-02');
    final gone = await (db.select(
      db.alarmsIndex,
    )..where((r) => r.id.equals('snoozed-habit'))).getSingleOrNull();
    expect(gone, null);
  });

  test('stale fired rows are removed and release their request code', () async {
    const firedId = 'stale-ring';
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: firedId,
            sourceType: 'task_reminder',
            sourceId: 'old#r0',
            fireAtUtc:
                DateTime.now().toUtc().millisecondsSinceEpoch -
                25 * 60 * 60 * 1000,
            requestCode: const Value(100000),
            state: const Value('fired'),
            kind: const Value('reminder'),
            preset: const Value('notification'),
          ),
        );
    await TaskRepository(
      db,
    ).createTask(title: 'Tomorrow', dueDate: _tomorrowKey(), dueTime: 23 * 60);
    final planned = await AlarmRepository(db)
        .rebuildWindow(dueTomorrowEnabled: false);
    expect(planned, 1);
    final stale = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals(firedId))).getSingleOrNull();
    expect(stale, null);
    final scheduled = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.state.equals('scheduled'))).get();
    expect(scheduled.map((r) => r.requestCode), [100000]);
  });

  test('byRequestCode returns the matching alarm row', () async {
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'ring1',
            sourceType: 'event',
            sourceId: 'e1',
            fireAtUtc: DateTime.now().toUtc().millisecondsSinceEpoch,
            requestCode: const Value(4242),
            state: const Value('fired'),
            title: const Value('Ring me'),
          ),
        );
    final repo = AlarmRepository(db);
    final row = await repo.byRequestCode(4242);
    expect(row?.title, 'Ring me');
    expect(await repo.byRequestCode(9999), null);
  });

  test('task occurrence-cache rows do not produce event candidates', () async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.occurrenceCache)
        .insert(
          OccurrenceCacheCompanion.insert(
            id: 'oc1',
            eventId: 't1',
            startUtc: now + 3600000,
            endUtc: now + 7200000,
            dayKey: _tomorrowKey(),
            sourceType: const Value('task'),
          ),
        );
    await AlarmRepository(db).rebuildWindow();
    final rows =
        await (db.select(db.alarmsIndex)..where(
              (a) =>
                  a.sourceType.equals('event_reminder') |
                  a.sourceType.equals('event'),
            ))
            .get();
    expect(rows, isEmpty);
  });

  Future<String> seedEventSeries(
    AppDatabase db, {
    required DateTime start,
    String reminders = '[60]',
    String alarmPreset = 'full_short',
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal1',
            name: 'c',
            createdAt: now,
            updatedAt: now,
          ),
        );
    return EventRepository(db, OccurrenceRepository(db)).createEvent(
      calendarId: 'cal1',
      title: 'Series',
      startUtc: start,
      endUtc: start.add(const Duration(hours: 1)),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=3',
      reminders: reminders,
      alarmPreset: alarmPreset,
    );
  }

  test('event exception uses its own reminders and alarm preset', () async {
    final start = DateTime.now().toUtc().add(const Duration(hours: 2));
    final master = await seedEventSeries(db, start: start);
    final repo = EventRepository(db, OccurrenceRepository(db));
    final second = start.add(const Duration(days: 1));
    await repo.editOccurrence(
      master,
      second,
      scope: EditScope.single,
      reminders: () => '[5]',
      alarmPreset: () => 'notification',
    );
    await OccurrenceRepository(db).rebuildWindow(
      windowStartUtc: start.subtract(const Duration(days: 1)),
      windowEndUtc: start.add(const Duration(days: 4)),
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);

    final prefix = '$master@${second.millisecondsSinceEpoch}';
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('$prefix%'))).get();
    final reminders = rows.where((r) => r.kind == 'reminder').toList();
    final alarms = rows.where((r) => r.kind == 'alarm').toList();
    expect(reminders.map((r) => r.sourceId), ['$prefix#r5']);
    expect(alarms.single.preset, 'notification');
  });

  test(
    'event exception without alerts inherits master reminders and alarm',
    () async {
      final start = DateTime.now().toUtc().add(const Duration(hours: 2));
      final master = await seedEventSeries(db, start: start);
      final repo = EventRepository(db, OccurrenceRepository(db));
      final second = start.add(const Duration(days: 1));
      final exId = await repo.editOccurrence(
        master,
        second,
        scope: EditScope.single,
        title: 'Remote exception',
      );
      // Simulate a pulled remote exception with no local alert overrides.
      await (db.update(db.events)..where((e) => e.id.equals(exId))).write(
        const EventsCompanion(reminders: Value(null), alarmPreset: Value(null)),
      );
      await OccurrenceRepository(db).rebuildWindow(
        windowStartUtc: start.subtract(const Duration(days: 1)),
        windowEndUtc: start.add(const Duration(days: 4)),
      );
      await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);

      final prefix = '$master@${second.millisecondsSinceEpoch}';
      final rows = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.sourceId.like('$prefix%'))).get();
      final reminders = rows.where((r) => r.kind == 'reminder').toList();
      final alarms = rows.where((r) => r.kind == 'alarm').toList();
      expect(reminders.map((r) => r.sourceId), ['$prefix#r60']);
      expect(alarms.single.preset, 'full_short');
    },
  );

  test('alarms index stores phase and body columns', () async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'phase-body-row',
            sourceType: 'focus',
            sourceId: 's1',
            fireAtUtc: now + 60000,
            phase: const Value('focus'),
            body: const Value('next body'),
          ),
        );
    final row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals('phase-body-row'))).getSingle();
    expect(row.phase, 'focus');
    expect(row.body, 'next body');
  });

  test('rebuildWindow commits mirror rows before native schedule calls', () async {
    final dir = await Directory.systemTemp.createTemp('alarm-txn-test');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/alarms.sqlite');
    final owner = AppDatabase.forTesting(NativeDatabase(file));
    final nativePeer = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(owner.close);
    addTearDown(nativePeer.close);
    await owner.select(owner.tasks).get();

    await TaskRepository(owner).createTask(
      title: 'Alarm A',
      dueDate: _tomorrowKey(),
      dueTime: 12 * 60,
      alarmPreset: 'full_short',
    );

    var scheduleCalls = 0;
    var peerWritesBlocked = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'schedule') {
        scheduleCalls++;
        final rc = (call.arguments as Map)['requestCode'] as int;
        try {
          // Simulates AlarmStore's second SQLite connection writing its mirror.
          await nativePeer.customStatement(
            'UPDATE alarms_index SET title = title WHERE request_code = ?',
            [rc],
          );
        } catch (_) {
          peerWritesBlocked++;
        }
      }
      return null;
    });
    try {
      final planned = await AlarmRepository(owner)
          .rebuildWindow(dueTomorrowEnabled: false);
      expect(planned, greaterThan(0));
      expect(scheduleCalls, planned);
      expect(peerWritesBlocked, 0);
      expect(await owner.select(owner.alarmsIndex).get(), hasLength(planned));
    } finally {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
    }
  });

  test(
    'one native schedule failure does not abort the rest of the window',
    () async {
      await TaskRepository(db).createTask(
        title: 'First',
        dueDate: _tomorrowKey(),
        dueTime: 10 * 60,
        alarmPreset: 'full_short',
      );
      await TaskRepository(db).createTask(
        title: 'Second',
        dueDate: _tomorrowKey(),
        dueTime: 13 * 60,
        alarmPreset: 'full_short',
      );
      var scheduleAttempts = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'schedule') {
          scheduleAttempts++;
          if (scheduleAttempts == 1) {
            throw PlatformException(code: 'INJECTED');
          }
        }
        return null;
      });
      try {
        final planned = await AlarmRepository(db)
            .rebuildWindow(dueTomorrowEnabled: false);
        expect(planned, greaterThanOrEqualTo(2));
        expect(scheduleAttempts, planned);
        expect(await db.select(db.alarmsIndex).get(), hasLength(planned));
      } finally {
        messenger.setMockMethodCallHandler(channel, (call) async => null);
      }
    },
  );

  test('event alarm candidates do not depend on UI occurrence cache', () async {
    final now = DateTime.now();
    final start = now.add(const Duration(hours: 3)).toUtc();
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal-direct',
            name: 'Direct',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final evId = await EventRepository(db, OccurrenceRepository(db))
        .createEvent(
          calendarId: 'cal-direct',
          title: 'Direct ring',
          startUtc: start,
          endUtc: start.add(const Duration(hours: 1)),
          alarmPreset: 'full_long',
        );
    expect(await db.select(db.occurrenceCache).get(), isEmpty);

    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);

    final alarms = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceType.equals('event'))).get();
    expect(alarms, hasLength(1));
    expect(alarms.single.preset, 'full_long');
    expect(alarms.single.fireAtUtc, start.millisecondsSinceEpoch);
    expect(alarms.single.sourceId, startsWith('$evId@'));
  });

  test('habit alarm candidates use padded canonical day keys', () async {
    final id = await HabitRepository(db).createHabit(
      name: 'Hydrate',
      reminderTime: _localTimeAhead(const Duration(hours: 2)),
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final rows = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('$id@%'))).get();
    expect(rows, hasLength(1));
    final row = rows.single;
    final fireLocal = DateTime.fromMillisecondsSinceEpoch(row.fireAtUtc);
    expect(row.sourceId, '$id@${habitDateKey(fireLocal)}');
  });

  test(
    'legacy unpadded habit sourceId logs padded day and cancels siblings',
    () async {
      final habitId = await HabitRepository(db).createHabit(name: 'Legacy');
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: 'legacy-main',
              sourceType: 'habit',
              sourceId: '$habitId@2099-1-5',
              fireAtUtc: now + 3600000,
              requestCode: const Value(7701),
              state: const Value('scheduled'),
            ),
          );
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: 'legacy-sibling',
              sourceType: 'habit_reminder',
              sourceId: '$habitId@2099-1-5',
              fireAtUtc: now + 3500000,
              requestCode: const Value(7702),
              state: const Value('scheduled'),
            ),
          );

      await AlarmRepository(db).markDone(7701);

      final logs = await (db.select(
        db.habitLogs,
      )..where((l) => l.habitId.equals(habitId))).get();
      expect(logs, hasLength(1));
      expect(logs.single.dayKey, '2099-01-05');
      final sibling = await (db.select(
        db.alarmsIndex,
      )..where((a) => a.id.equals('legacy-sibling'))).getSingle();
      expect(sibling.state, 'cancelled');
    },
  );

  test('countdown alertTimeMin fires at local wall-clock time', () async {
    final target = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day + 1,
    );
    final id = await CountdownRepository(db).createCountdown(
      title: 'Morning launch',
      targetDate: dateKey(target),
      alertOffsetDays: 0,
      alertTimeMin: 9 * 60 + 30,
      alarmPreset: 'full_short',
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final reminder = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.equals('$id@0d'))).getSingle();
    expect(
      DateTime.fromMillisecondsSinceEpoch(reminder.fireAtUtc),
      DateTime(target.year, target.month, target.day, 9, 30),
    );
  });
}
