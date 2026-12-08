part of '../habit_repository.dart';

/// Input rows for the Focus-goal habit credit: habit logs for the goal
/// window, the overlapping focus sessions linked to those habits, and each
/// habit's unit so minute-unit logs can be recognised.
typedef HabitGoalCreditRows = ({
  List<HabitLog> logs,
  List<FocusSession> sessions,
  Map<String, String?> unitsByHabit,
});

mixin _HabitStatsOps on _HabitRepositoryBase {
  HabitSpec specOf(Habit h);
  Future<HabitLog?> logFor(String habitId, String dayKey);

  Future<({int current, int best})> streaks(
    String habitId,
    String todayKey,
  ) async {
    final habit = await (_db.select(
      _db.habits,
    )..where((h) => h.id.equals(habitId))).getSingleOrNull();
    if (habit == null) return (current: 0, best: 0);
    final logs = await (_db.select(
      _db.habitLogs,
    )..where((l) => l.habitId.equals(habitId))).get();
    final spec = specOf(habit);
    bool isDone(String day) {
      for (final l in logs) {
        if (l.dayKey != day) continue;
        if (l.done) return true;
        if ((habit.goalAmount ?? 0) > 0 && l.amount >= habit.goalAmount!) {
          return true;
        }
      }
      return false;
    }

    bool isSkipped(String day) {
      for (final l in logs) {
        if (l.dayKey == day && l.skipped) return true;
      }
      return false;
    }

    return (
      current: currentStreak(spec, todayKey, isDone, isSkipped),
      best: bestStreak(spec, todayKey, isDone, isSkipped),
    );
  }

  Future<double> weeklyRate(String habitId, String todayKey) async {
    final today = parseKey(todayKey);
    var done = 0, total = 0;
    for (var i = 0; i < 7; i++) {
      final key = habitDateKey(today.subtract(Duration(days: i)));
      final log = await logFor(habitId, key);
      if (log == null) continue;
      total++;
      if (log.done) done++;
    }
    if (total == 0) return 0;
    return done / total;
  }

  Stream<HabitStatsSummary?> watchHabitStats(String habitId, String todayKey) {
    final q = _db.select(_db.habits).join([
      leftOuterJoin(
        _db.habitLogs,
        _db.habitLogs.habitId.equalsExp(_db.habits.id),
      ),
    ])..where(_db.habits.id.equals(habitId) & _db.habits.deletedAt.isNull());
    return q.watch().map((rows) {
      if (rows.isEmpty) return null;
      final habit = rows.first.readTable(_db.habits);
      final spec = specOf(habit);
      final logs = rows
          .map((r) => r.readTableOrNull(_db.habitLogs))
          .whereType<HabitLog>()
          .map(
            (l) => HabitLogEntry(
              dayKey: l.dayKey,
              amount: l.amount,
              done: l.done,
              skipped: l.skipped,
            ),
          )
          .toList();
      return computeHabitStats(
        todayKey: todayKey,
        spec: spec,
        unit: habit.unit,
        goalAmount: habit.goalAmount,
        logs: logs,
      );
    });
  }

  /// Watches the habit logs for [dayKeys] plus the focus sessions overlapping
  /// [windowStartUtc, windowEndUtc) that are linked to those habits.
  ///
  /// A single watched join so the Focus-goal habit credit refreshes when a
  /// habit is toggled or a linked focus session finishes. Sessions pending
  /// deletion are excluded to match the focus totals. No schema change.
  Stream<HabitGoalCreditRows> watchFocusGoalCredit({
    required List<String> dayKeys,
    required int windowStartUtc,
    required int windowEndUtc,
  }) {
    final q = _db.select(_db.habitLogs).join([
      innerJoin(_db.habits, _db.habits.id.equalsExp(_db.habitLogs.habitId)),
      leftOuterJoin(
        _db.focusSessions,
        _db.focusSessions.habitId.equalsExp(_db.habits.id) &
            _db.focusSessions.startUtc.isSmallerThanValue(windowEndUtc) &
            (_db.focusSessions.endUtc.isNull() |
                _db.focusSessions.endUtc.isBiggerOrEqualValue(windowStartUtc)) &
            _db.focusSessions.id.isNotInQuery(
              pendingIdsQuery(_db, entity: 'focus', ops: const {'delete'}),
            ),
      ),
    ])..where(_db.habitLogs.dayKey.isIn(dayKeys));
    return q.watch().map((rows) {
      final logs = <HabitLog>[];
      final seenLogs = <String>{};
      final sessions = <FocusSession>[];
      final seenSessions = <String>{};
      final unitsByHabit = <String, String?>{};
      for (final row in rows) {
        final log = row.readTable(_db.habitLogs);
        if (seenLogs.add(log.id)) logs.add(log);
        final habit = row.readTable(_db.habits);
        unitsByHabit[habit.id] = habit.unit;
        final session = row.readTableOrNull(_db.focusSessions);
        if (session != null && seenSessions.add(session.id)) {
          sessions.add(session);
        }
      }
      return (logs: logs, sessions: sessions, unitsByHabit: unitsByHabit);
    });
  }
}
