// Pure credit of completed minute-unit habit logs toward the Focus goals.
// No Flutter/Drift dependencies; aggregation over repositories lives in the
// application layer.
import 'dart:math';

import '../../../core/time/time.dart';
import '../../../domain/habits/date_key.dart';
import '../../../domain/habits/habit_timer.dart';

/// One habit log row feeding the goal credit.
typedef HabitCreditLog = ({
  String habitId,
  String dayKey,
  double amount,
  bool done,
  bool skipped,
  String? unit,
});

/// Joins one habit to one local day for linked-minute lookup.
String habitDayCreditKey(String habitId, String dayKey) => '$habitId|$dayKey';

/// Minutes a habit log contributes to the Focus goals.
///
/// A done minute-unit log contributes its whole logged minutes minus the
/// qualifying focus minutes already counted for the same habit and day (a
/// focus session linked to a habit credits that habit's log on finish).
/// Skipped days contribute nothing even when done and amount are still set
/// (skipping preserves the log row). Unchecking a habit clears its log and
/// removes the credit without manual cleanup. The result never goes below
/// zero.
int creditedHabitMinutes({
  required double loggedAmount,
  required bool done,
  required bool skipped,
  required String? unit,
  required int linkedFocusMinutes,
}) {
  if (skipped || !done || !isMinuteUnit(unit)) return 0;
  return max(0, loggedAmount.floor() - linkedFocusMinutes);
}

/// Sums [creditedHabitMinutes] over [logs].
/// [linkedFocusMinutesByHabitDay] maps [habitDayCreditKey] to the qualifying
/// linked focus minutes already counted for that habit and day.
int totalCreditedHabitMinutes({
  required Iterable<HabitCreditLog> logs,
  required Map<String, int> linkedFocusMinutesByHabitDay,
}) {
  var total = 0;
  for (final log in logs) {
    total += creditedHabitMinutes(
      loggedAmount: log.amount,
      done: log.done,
      skipped: log.skipped,
      unit: log.unit,
      linkedFocusMinutes:
          linkedFocusMinutesByHabitDay[habitDayCreditKey(
            log.habitId,
            log.dayKey,
          )] ??
          0,
    );
  }
  return total;
}

/// Next local midnight strictly after [now] (a full day ahead when [now] is
/// exactly midnight).
DateTime nextLocalMidnight(DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return today.add(const Duration(days: 1));
}

/// Rolling 7-day local-day keys ending on [now], oldest first.
List<String> goalWeekDayKeysFor(DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (var i = 6; i >= 0; i--)
      habitDateKey(today.subtract(Duration(days: i))),
  ];
}

/// Reference instant for qualifying and clipping a session inside a window
/// ending at [windowEndUtc]: the same rule FocusRepository.totalFocusMinutes
/// uses via its window end, capped at one minute past now so running sessions
/// never count future minutes.
int focusWindowAtUtc({required int nowUtc, required int windowEndUtc}) =>
    min(nowUtc + msPerMinute, windowEndUtc);
