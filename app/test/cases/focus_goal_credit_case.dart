import 'package:ephemeron/features/focus/domain/focus_goal_credit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('done minute-unit log counts floored minutes', () {
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      25,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 24.7,
        done: true,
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
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      0,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 0,
        done: true,
        unit: 'minutes',
        linkedFocusMinutes: 0,
      ),
      0,
    );
  });

  test('linked focus minutes are subtracted once and clamped at zero', () {
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        unit: 'minutes',
        linkedFocusMinutes: 10,
      ),
      15,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
        unit: 'minutes',
        linkedFocusMinutes: 25,
      ),
      0,
    );
    expect(
      creditedHabitMinutes(
        loggedAmount: 25,
        done: true,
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
          unit: 'minutes',
        ),
        (
          habitId: 'b',
          dayKey: '2026-12-08',
          amount: 10,
          done: true,
          unit: 'min',
        ),
        (
          habitId: 'c',
          dayKey: '2026-12-08',
          amount: 5,
          done: true,
          unit: 'count',
        ),
        (
          habitId: 'd',
          dayKey: '2026-12-07',
          amount: 20,
          done: false,
          unit: 'minutes',
        ),
      ],
      linkedFocusMinutesByHabitDay: {'a|2026-12-08': 10},
    );
    expect(total, 15 + 10);
  });
}
