import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/domain/countdowns/countdown.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/domain/habits/streaks.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:ephemeron/features/focus/domain/focus_goal_credit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Eisenhower urgency uses calendar days not late-night elapsed hours',
    () {
      expect(
        classifyTask(
          priority: 2,
          now: DateTime(2026, 1, 1, 23),
          dueDate: DateTime(2026, 1, 4),
          urgentDays: 2,
        ),
        EisenhowerQuadrant.schedule,
      );
      expect(
        classifyTask(
          priority: 2,
          now: DateTime(2026, 1, 1, 1),
          dueDate: DateTime(2026, 1, 3),
          urgentDays: 2,
        ),
        EisenhowerQuadrant.doFirst,
      );
    },
  );

  test('daysUntil is calendar-day based across spring-forward', () {
    expect(daysUntil(DateTime(2026, 3, 9), DateTime(2026, 3, 8)), 1);
  });

  test('addCalendarDays and nextLocalMidnight preserve local midnight', () {
    final next = addCalendarDays(DateTime(2026, 11, 1), 1);
    expect(next, DateTime(2026, 11, 2));
    expect(next.hour, 0);
    expect(calendarDaysBetween(DateTime(2026, 3, 8), DateTime(2026, 3, 9)), 1);
    final midnight = nextLocalMidnight(DateTime(2026, 3, 8));
    expect(midnight, DateTime(2026, 3, 9));
    expect(midnight.hour, 0);
  });

  test('goalWeekDayKeysFor returns seven consecutive local dates', () {
    final keys = goalWeekDayKeysFor(DateTime(2026, 3, 9, 12));
    expect(keys, [
      '2026-03-03',
      '2026-03-04',
      '2026-03-05',
      '2026-03-06',
      '2026-03-07',
      '2026-03-08',
      '2026-03-09',
    ]);
  });

  test('weekdays habit with empty mask has zero streak without hanging', () {
    final spec = HabitSpec(frequency: 'weekdays', weekdaysMask: 0);
    expect(currentStreak(spec, '2026-01-06', (_) => true, (_) => false), 0);
  });

  test('interval habits count calendar days across spring-forward', () {
    final spec = HabitSpec(
      frequency: 'interval',
      intervalDays: 2,
      startDate: '2026-03-07',
    );
    expect(isHabitScheduled(spec, DateTime(2026, 3, 9)), isTrue);
    expect(isHabitScheduled(spec, DateTime(2026, 3, 10)), isFalse);
  });

  test('normalizeHabitDayKey pads valid legacy keys only', () {
    expect(normalizeHabitDayKey('2026-1-5'), '2026-01-05');
    expect(normalizeHabitDayKey('2026-02-30'), '2026-02-30');
    expect(normalizeHabitDayKey('bad'), 'bad');
  });
}
