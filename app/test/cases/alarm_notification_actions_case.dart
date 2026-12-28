import 'package:ephemeron/domain/alarms/alarm_preset.dart';

import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/core/platform/system_launcher.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/alarms/application/alarm_action_handler.dart';
import 'package:ephemeron/features/alarms/application/alarm_providers.dart';
import 'package:ephemeron/features/alarms/data/alarm_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

String _tomorrowKey() {
  final t = DateTime.now().toUtc().add(const Duration(days: 1));
  return '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ephemeron/alarms');
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('snoozeRequest preserves source metadata', () async {
    final db = _db();
    addTearDown(db.close);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'a1',
            sourceType: 'habit_reminder',
            sourceId: 'h1@2026-01-02',
            fireAtUtc: now + 60000,
            requestCode: const Value(1234),
            state: const Value('scheduled'),
            kind: const Value('reminder'),
            title: const Value('Drink water'),
            preset: const Value('notification'),
          ),
        );
    await AlarmRepository(db).snoozeRequest(1234, minutes: 5);
    final row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.requestCode.equals(1234))).getSingle();
    expect(row.state, 'snoozed');
    expect(row.sourceType, 'habit_reminder');
    expect(row.sourceId, 'h1@2026-01-02');
    expect(row.title, 'Drink water');
    expect(row.kind, 'reminder');
    expect(row.preset, 'notification');
    expect(row.fireAtUtc, greaterThan(now));
    // Snoozed alarms stay pending and appear as upcoming.
    final upcoming = await AlarmRepository(db).watchUpcoming().first;
    expect(upcoming.map((r) => r.requestCode), contains(1234));
    final schedule = calls.where((c) => c.method == 'schedule').last;
    expect(schedule.arguments['sourceType'], 'habit_reminder');
    expect(schedule.arguments['sourceId'], 'h1@2026-01-02');
    expect(schedule.arguments['title'], startsWith('Drink water'));
    // Snooze must stop the still-ringing native service before rescheduling.
    final cancelAt = calls.indexWhere((c) => c.method == 'cancel');
    expect(cancelAt, greaterThanOrEqualTo(0));
    expect(calls[cancelAt].arguments['requestCode'], 1234);
    expect(
      cancelAt,
      lessThan(calls.lastIndexWhere((c) => c.method == 'schedule')),
    );
  });

  test('only a fired row may open the ring screen', () {
    expect(canOpenRingScreen('fired'), isTrue);
    for (final state in [
      'scheduled',
      'missed',
      'dismissed',
      'done',
      'cancelled',
      null,
    ]) {
      expect(canOpenRingScreen(state), isFalse, reason: '$state');
    }
  });

  test('consumeRingRequest returns the pending cold-start code', () async {
    const system = MethodChannel('ephemeron/system');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(system, (call) async {
          expect(call.method, 'getRingRequest');
          return 77;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(system, null);
    });
    expect(await SystemLauncher.consumeRingRequest(), 77);
  });

  test('warm alarmRing pushes the request code stream', () async {
    final codes = <int>[];
    SystemLauncher.ensureActionHandlers();
    final sub = SystemLauncher.ringRequests.listen(codes.add);
    addTearDown(sub.cancel);
    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'ephemeron/system',
          codec.encodeMethodCall(const MethodCall('alarmRing', 88)),
          (_) {},
        );
    expect(codes, [88]);
  });

  test('completing a task cancels pending task alarms', () async {
    final db = _db();
    addTearDown(db.close);
    final tasks = TaskRepository(db);
    final id = await tasks.createTask(
      title: 'Pay bill',
      dueDate: _tomorrowKey(),
      dueTime: 9 * 60,
      reminders: '[30,0]',
      alarmPreset: 'full_short',
    );
    await AlarmRepository(db).rebuildWindow(dueTomorrowEnabled: false);
    final before = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.like('%$id%'))).get();
    expect(before, isNotEmpty);
    await tasks.completeTask(id);
    final after =
        await (db.select(db.alarmsIndex)..where(
              (a) => a.sourceId.like('%$id%') & a.state.equals('scheduled'),
            ))
            .get();
    expect(after, isEmpty);
  });

  test('marking habit done cancels that day alarms so snoozed alarm does not recur', () async {
    final db = _db();
    addTearDown(db.close);
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Stretch',
      frequency: 'daily',
    );
    final day = habitDateKey(DateTime.now());
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    // Simulate a snoozed alarm for today that would fire again.
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'snoozed1',
            sourceType: 'habit_reminder',
            sourceId: '$habitId@$day',
            fireAtUtc: now + 10 * 60 * 1000,
            requestCode: const Value(4242),
            state: const Value('scheduled'),
            kind: const Value('reminder'),
            title: const Value('Stretch'),
            preset: const Value('notification'),
          ),
        );
    await habits.setDone(habitId, day, true);
    final row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.id.equals('snoozed1'))).getSingle();
    expect(row.state, isNot('scheduled'));
  });

  test('cancelForHabitDay keeps other days scheduled', () async {
    final db = _db();
    addTearDown(db.close);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'd1',
            sourceType: 'habit_reminder',
            sourceId: 'h9@2026-01-02',
            fireAtUtc: now + 60000,
            requestCode: const Value(1),
            state: const Value('scheduled'),
          ),
        );
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'd2',
            sourceType: 'habit_reminder',
            sourceId: 'h9@2026-01-03',
            fireAtUtc: now + 120000,
            requestCode: const Value(2),
            state: const Value('scheduled'),
          ),
        );
    await AlarmRepository(db).cancelForHabitDay('h9', '2026-01-02');
    final a = await (db.select(
      db.alarmsIndex,
    )..where((r) => r.id.equals('d1'))).getSingleOrNull();
    final b = await (db.select(
      db.alarmsIndex,
    )..where((r) => r.id.equals('d2'))).getSingle();
    expect(a, isNull);
    expect(b.state, 'scheduled');
  });

  test('numeric habit addAmount reaching goal cancels day alarms', () async {
    final db = _db();
    addTearDown(db.close);
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Water',
      frequency: 'daily',
      goalAmount: 8,
      increment: 1,
      unit: 'glasses',
    );
    final day = habitDateKey(DateTime.now());
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'hw1',
            sourceType: 'habit',
            sourceId: '$habitId@$day',
            fireAtUtc: now + 60000,
            requestCode: const Value(777),
            state: const Value('scheduled'),
            kind: const Value('alarm'),
            preset: const Value('full_short'),
          ),
        );
    await habits.addAmount(habitId, day, 8);
    final row = await (db.select(
      db.alarmsIndex,
    )..where((r) => r.id.equals('hw1'))).getSingle();
    expect(row.state, isNot('scheduled'));
  });

  test('snoozeRequest preserves phase and body', () async {
    final db = _db();
    addTearDown(db.close);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: 'a2',
            sourceType: 'focus',
            sourceId: 'sess1',
            fireAtUtc: now + 60000,
            requestCode: const Value(2222),
            state: const Value('scheduled'),
            kind: const Value('alarm'),
            title: const Value('Focus done'),
            preset: const Value('notification'),
            phase: const Value('focus'),
            body: const Value('next body'),
          ),
        );
    await AlarmRepository(db).snoozeRequest(2222, minutes: 5);
    final row = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.requestCode.equals(2222))).getSingle();
    expect(row.phase, 'focus');
    expect(row.body, 'next body');
    final schedule = calls.where((c) => c.method == 'schedule').last;
    expect(schedule.arguments['phase'], 'focus');
    expect(schedule.arguments['body'], 'next body');
  });

  test(
    'snoozeRequest uses alarm clock for full preset and due rows ordered',
    () async {
      final db = _db();
      addTearDown(db.close);
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: 'snooze-full',
              sourceType: 'task',
              sourceId: 't-full',
              fireAtUtc: now - 120000,
              requestCode: const Value(3333),
              preset: const Value('full_long'),
              state: const Value('scheduled'),
            ),
          );
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: 'due-later',
              sourceType: 'task',
              sourceId: 't-later',
              fireAtUtc: now - 60000,
              requestCode: const Value(3334),
              state: const Value('scheduled'),
            ),
          );

      final repo = AlarmRepository(db);
      expect((await repo.dueAlarms()).map((r) => r.id), [
        'snooze-full',
        'due-later',
      ]);

      await repo.snoozeRequest(3333, minutes: 5);
      final schedule = calls.where((c) => c.method == 'schedule').last;
      expect(schedule.arguments['useAlarmClock'], isTrue);
    },
  );

  test(
    'scheduleTestAlarm writes a verifiable firing-ready mirror row',
    () async {
      final db = _db();
      addTearDown(db.close);
      final repo = AlarmRepository(db);

      await repo.scheduleTestAlarm(AlarmPreset.fullScreenLong);

      final rows = await db.select(db.alarmsIndex).get();
      expect(rows, hasLength(1));
      expect(rows.single.requestCode, 1);
      expect(rows.single.state, 'scheduled');
      expect(rows.single.preset, 'full_long');
      final schedule = calls.where((c) => c.method == 'schedule').single;
      expect(schedule.arguments['requestCode'], 1);
      expect(schedule.arguments['useAlarmClock'], isTrue);

      // Simulate native fire markState on the shared alarms_index row.
      await (db.update(db.alarmsIndex)..where((a) => a.requestCode.equals(1)))
          .write(const AlarmsIndexCompanion(state: Value('fired')));
      final fired = await repo.byRequestCode(1);
      expect(fired?.state, 'fired');
    },
  );

  test('SerialPayloadQueue runs concurrent arrivals in FIFO order', () async {
    final gate = Completer<void>();
    final order = <String>[];
    final queue = SerialPayloadQueue((payload) async {
      order.add(payload);
      if (payload == 'first') await gate.future;
      if (payload == 'boom') throw StateError('boom');
    });

    final first = queue.add('first');
    final second = queue.add('second');
    final third = queue.add('third');
    await Future<void>.delayed(Duration.zero);
    expect(order, ['first']);

    gate.complete();
    await Future.wait([first, second, third]);
    expect(order, ['first', 'second', 'third']);
    await expectLater(queue.add('boom'), throwsStateError);
    expect(order, ['first', 'second', 'third', 'boom']);
  });
}
