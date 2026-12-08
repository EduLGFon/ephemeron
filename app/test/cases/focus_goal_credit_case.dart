import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/focus/application/focus_providers.dart';
import 'package:ephemeron/features/focus/domain/focus_goal_credit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

void main() {
  test('done minute-unit log counts floored minutes', () {
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      25,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 24.7,
        done: true,
        skipped: false,
        unit: 'min',
        linkedFocusMinutes: 0,
      ),
      24,
    );
    for (final unit in ['min', 'mins', 'minute', 'minutes', ' MINUTES ']) {
      expect(
        creditedHabitMinutes(
          loggedAmount: 10,
          done: true,
          skipped: false,
          unit: unit,
          linkedFocusMinutes: 0,
        ),
        10,
        reason: unit,
      );
    }
  });

  test('non-minute units and undone logs contribute nothing', () {
    for (final unit in [null, '', 'count', 'reps', 'hours', 'km']) {
      expect(
        creditedHabitMinutes(
          loggedAmount: 30,
          done: true,
          skipped: false,
          unit: unit,
          linkedFocusMinutes: 0,
        ),
        0,
        reason: '$unit',
      );
    }
    expect(
      creditedHabitMinutes(
        loggedAmount: 30,
        done: false,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      0,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 0,
        done: true,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      0,
    );
  });

  test('skipped logs contribute nothing even when done and set', () {
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        skipped: true,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      0,
    );
    final total = totalCreditedHabitMinutes(
      logs: [
        (
          habitId: 'a',
          dayKey: '2026-12-08',
          amount: 25,
          done: true,
          skipped: true,
          unit: 'minutes',
        ),
        (
          habitId: 'b',
          dayKey: '2026-12-08',
          amount: 10,
          done: true,
          skipped: false,
          unit: 'min',
        ),
      ],
      linkedFocusMinutesByHabitDay: const {},
    );
    expect(total, 10);
  });

  test('linked focus minutes are subtracted once and clamped at zero', () {
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 10,
      ),
      15,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 25,
      ),
      0,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 40,
      ),
      0,
    );
  });

  test('toggling off removes credit and totals sum per-habit credit', () {
    // Toggling off resets the amount to 0 and clears done (see setDone).
    expect(
      creditedHabitMinutes(
        loggedAmount: 0,
        done: false,
        skipped: false,
        unit: 'minutes',
        linkedFocusMinutes: 10,
      ),
      0,
    );
    final total = totalCreditedHabitMinutes(
      logs: [
        (
          habitId: 'a',
          dayKey: '2026-12-08',
          amount: 25,
          done: true,
          skipped: false,
          unit: 'minutes',
        ),
        (
          habitId: 'b',
          dayKey: '2026-12-08',
          amount: 10,
          done: true,
          skipped: false,
          unit: 'min',
        ),
        (
          habitId: 'c',
          dayKey: '2026-12-08',
          amount: 5,
          done: true,
          skipped: false,
          unit: 'count',
        ),
        (
          habitId: 'd',
          dayKey: '2026-12-07',
          amount: 20,
          done: false,
          skipped: false,
          unit: 'minutes',
        ),
      ],
      linkedFocusMinutesByHabitDay: {'a|2026-12-08': 10},
    );
    expect(total, 15 + 10);
  });

  test('next local midnight is the coming midnight', () {
    expect(
      nextLocalMidnight(DateTime(2026, 12, 8, 15, 30)),
      DateTime(2026, 12, 9),
    );
    expect(
      nextLocalMidnight(DateTime(2026, 12, 8, 23, 59, 59)),
      DateTime(2026, 12, 9),
    );
    // Exactly at midnight the next boundary is a full day ahead.
    expect(nextLocalMidnight(DateTime(2026, 12, 8)), DateTime(2026, 12, 9));
  });

  test('goal week keys cover seven local days ending today', () {
    expect(goalWeekDayKeysFor(DateTime(2026, 12, 8, 15, 30)), [
      '2026-12-02',
      '2026-12-03',
      '2026-12-04',
      '2026-12-05',
      '2026-12-06',
      '2026-12-07',
      '2026-12-08',
    ]);
  });

  test('goal credit follows the local day boundary', () async {
    final db = newTestDb();
    addTearDown(db.close);
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Read',
      goalAmount: 25,
      unit: 'minutes',
    );
    final now = DateTime.now();
    final dayA = habitDateKey(now.subtract(const Duration(days: 1)));
    final dayB = habitDateKey(now);
    await habits.logDone(habitId, dayA);

    final days = StreamController<String>();
    addTearDown(days.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        focusGoalDayProvider.overrideWith((ref) => days.stream),
      ],
    );
    addTearDown(container.dispose);
    // Hold a subscription: with no listeners Riverpod pauses the stream
    // chain and provider futures never resolve.
    final sub = container.listen(focusGoalHabitCreditWeekProvider, (_, _) {});
    addTearDown(sub.close);

    days.add(dayA);
    var credits = await container.read(focusGoalHabitCreditWeekProvider.future);
    expect(credits.last, 25);
    expect(credits.fold<int>(0, (a, b) => a + b), 25);

    // Advancing the injected day moves the daily credit to the new day and
    // shifts the weekly window: dayA keeps its credit one slot back.
    days.add(dayB);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    credits = await container.read(focusGoalHabitCreditWeekProvider.future);
    expect(credits.last, 0);
    expect(credits[credits.length - 2], 25);
    expect(credits.fold<int>(0, (a, b) => a + b), 25);
  });

  test(
    'running linked session at the boundary matches the focus total',
    () async {
      final now = DateTime.now();
      final localMidnight = DateTime(now.year, now.month, now.day);
      final utcNow = now.toUtc();
      final utcMidnight = DateTime.utc(utcNow.year, utcNow.month, utcNow.day);
      if (now.difference(localMidnight) < const Duration(minutes: 6) ||
          utcNow.difference(utcMidnight) < const Duration(minutes: 6)) {
        markTestSkipped('too close to a day boundary for a 5-minute session');
      }
      final db = newTestDb();
      addTearDown(db.close);
      final habits = HabitRepository(db);
      final focusRepo = FocusRepository(db);
      final habitId = await habits.createHabit(
        name: 'Run',
        goalAmount: 25,
        unit: 'minutes',
      );
      await habits.logDone(habitId, habitDateKey(now));
      final sessionId = await focusRepo.startSession(
        habitId: habitId,
        durationMin: 30,
        phase: 'focus',
      );
      final startUtc =
          DateTime.now().toUtc().millisecondsSinceEpoch -
          4 * msPerMinute -
          30000;
      await (db.update(db.focusSessions)..where((t) => t.id.equals(sessionId)))
          .write(FocusSessionsCompanion(startUtc: Value(startUtc)));

      // The focus side counts the still-running session via its one-minute
      // lookahead, reaching the 5-minute qualifying threshold.
      final checkUtc = DateTime.now().toUtc().millisecondsSinceEpoch;
      final utcDayStart = checkUtc - (checkUtc % msPerDay);
      expect(
        await focusRepo.totalFocusMinutes(utcDayStart, checkUtc + msPerMinute),
        5,
      );

      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      // Hold a subscription: with no listeners Riverpod pauses the stream
      // chain and provider futures never resolve.
      final sub = container.listen(focusGoalHabitCreditWeekProvider, (_, _) {});
      addTearDown(sub.close);
      final credits = await container.read(
        focusGoalHabitCreditWeekProvider.future,
      );
      expect(credits.last, 20);
      // The 5 focus minutes sit inside the 25 logged minutes: counted once.
      expect(await container.read(focusGoalTodayMinutesProvider.future), 25);
    },
  );

  test('window reference instant matches the focus totals', () {
    const minute = 60000;
    // Past windows use the window end, exactly like totalFocusMinutes.
    expect(
      focusWindowAtUtc(nowUtc: 1_000 * minute, windowEndUtc: 100 * minute),
      100 * minute,
    );
    // The current day uses one minute past now so running sessions count
    // the same elapsed minutes on both sides.
    expect(
      focusWindowAtUtc(nowUtc: 1_000 * minute, windowEndUtc: 2_000 * minute),
      1_001 * minute,
    );
    // ... but never past the window end just before midnight.
    expect(
      focusWindowAtUtc(
        nowUtc: 1_000 * minute,
        windowEndUtc: 1_000 * minute + 30 * 1000,
      ),
      1_000 * minute + 30 * 1000,
    );
  });
}
