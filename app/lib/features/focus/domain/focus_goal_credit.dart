// Pure credit of completed minute-unit habit logs toward the Focus goals.
// No Flutter/Drift dependencies; aggregation over repositories lives in the
// application layer.
import 'dart:math';

import '../../../domain/habits/habit_timer.dart';

/// One habit log row feeding the goal credit.
typedef HabitCreditLog = ({
  String habitId,
  String dayKey,
  double amount,
  bool done,
  String? unit,
});

/// Joins one habit to one local day for linked-minute lookup.
String habitDayCreditKey(String habitId, String dayKey) => '$habitId|$dayKey';

/// Minutes a habit log contributes to the Focus goals.
///
/// A done minute-unit log contributes its whole logged minutes minus the
/// qualifying focus minutes already counted for the same habit and day (a
/// focus session linked to a habit credits that habit's log on finish).
/// The result never goes below zero: unchecking a habit clears its log and
/// removes the credit without manual cleanup.
int creditedHabitMinutes({
  required double loggedAmount,
  required bool done,
  required String? unit,
  required int linkedFocusMinutes,
}) {
  if (!done || !isMinuteUnit(unit)) return 0;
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
