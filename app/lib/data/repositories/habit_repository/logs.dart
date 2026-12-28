part of '../habit_repository.dart';

mixin _HabitLogOps on _HabitRepositoryBase {
  Stream<List<HabitLog>> watchLogs(String habitId) {
    final q = _db.select(_db.habitLogs)
      ..where((l) => l.habitId.equals(habitId))
      ..orderBy([(l) => OrderingTerm.asc(l.dayKey)]);
    return q.watch();
  }

  Future<HabitLog?> logFor(String habitId, String dayKey) {
    return (_db.select(_db.habitLogs)
          ..where((l) => l.habitId.equals(habitId) & l.dayKey.equals(dayKey)))
        .getSingleOrNull();
  }

  Future<double> _habitGoal(String habitId) async {
    final habit = await (_db.select(
      _db.habits,
    )..where((h) => h.id.equals(habitId))).getSingleOrNull();
    return habit?.goalAmount ?? 0;
  }

  /// Done logs fill a positive goal without capping overfill.
  double _fillGoal(double amount, double goal) =>
      goal > 0 && amount < goal ? goal : amount;

  Future<void> _upsertLogRow({
    required String habitId,
    required String dayKey,
    required double amount,
    required bool done,
    required bool skipped,
    required int now,
  }) async {
    final existing =
        await (_db.select(_db.habitLogs)..where(
              (l) => l.habitId.equals(habitId) & l.dayKey.equals(dayKey),
            ))
            .getSingleOrNull();
    if (existing == null) {
      await _db
          .into(_db.habitLogs)
          .insert(
            HabitLogsCompanion.insert(
              id: newId(),
              habitId: habitId,
              dayKey: dayKey,
              amount: Value(amount),
              done: Value(done),
              skipped: Value(skipped),
              createdAt: now,
              updatedAt: now,
            ),
          );
    } else {
      await (_db.update(
        _db.habitLogs,
      )..where((l) => l.id.equals(existing.id))).write(
        HabitLogsCompanion(
          amount: Value(amount),
          done: Value(done),
          skipped: Value(skipped),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<void> logDone(String habitId, String dayKey, {double? amount}) async {
    await _db.transaction(() async {
      final goal = await _habitGoal(habitId);
      final existing = await logFor(habitId, dayKey);
      final nextAmount = _fillGoal(
        (existing?.amount ?? 0) + (amount ?? 0),
        goal,
      );
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: nextAmount,
        done: true,
        skipped: false,
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
    });
    await cancelHabitDayAlarms(_db, habitId, dayKey);
  }

  /// Adds [amount] to the day's goal progress, creating the log if needed.
  /// Done and skipped are preserved; the log is marked done when a positive
  /// goal amount is reached.
  Future<void> addAmount(String habitId, String dayKey, double amount) async {
    final reachedDone = await _db.transaction(() async {
      final goal = await _habitGoal(habitId);
      final existing = await logFor(habitId, dayKey);
      final next = (existing?.amount ?? 0) + amount;
      final reached = existing?.done == true || (goal > 0 && next >= goal);
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: next,
        done: reached,
        skipped: existing?.skipped ?? false,
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
      return reached;
    });
    if (reachedDone) {
      await cancelHabitDayAlarms(_db, habitId, dayKey);
    }
  }

  Future<void> setSkipped(String habitId, String dayKey, bool skipped) async {
    await _db.transaction(() async {
      final existing = await logFor(habitId, dayKey);
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: existing?.amount ?? 0,
        done: existing?.done ?? false,
        skipped: skipped,
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
    });
  }

  /// Marks the day done or not done. Unmarking resets the amount to 0 but
  /// preserves the skipped flag and does not cancel scheduled alarms.
  Future<void> setDone(String habitId, String dayKey, bool done) async {
    await _db.transaction(() async {
      final existing = await logFor(habitId, dayKey);
      final nextAmount = done
          ? _fillGoal(existing?.amount ?? 0, await _habitGoal(habitId))
          : 0.0;
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: nextAmount,
        done: done,
        skipped: done ? false : (existing?.skipped ?? false),
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
    });
    if (done) {
      await cancelHabitDayAlarms(_db, habitId, dayKey);
    }
  }

  /// Subtracts [amount] from the day's progress. Does nothing when no log
  /// exists so decrementing never creates a negative or zero row. A positive
  /// goal clears done when no longer reached and sets it when still reached;
  /// the skipped flag is preserved.
  Future<void> subtractAmount(
    String habitId,
    String dayKey,
    double amount,
  ) async {
    if (amount <= 0) return;
    final reachedDone = await _db.transaction(() async {
      final existing = await logFor(habitId, dayKey);
      if (existing == null) return false;
      final goal = await _habitGoal(habitId);
      final raw = existing.amount - amount;
      final next = raw < 0 ? 0.0 : raw;
      final reached = goal > 0 ? next >= goal : existing.done;
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: next,
        done: reached,
        skipped: existing.skipped,
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
      return reached;
    });
    if (reachedDone) {
      await cancelHabitDayAlarms(_db, habitId, dayKey);
    }
  }

  /// One row tap advances progress by one [step] for goal habits. The done
  /// flag follows the goal, so a partial step never marks the day complete.
  /// Goal-less habits have no amount to advance, so a tap flips their done
  /// flag. Marking a day fully done is the leading circle's job and goes
  /// through [toggleHabitDone], the same API the Today strip uses.
  Future<void> advanceHabit(String habitId, String dayKey, double step) async {
    final goal = await _habitGoal(habitId);
    if (goal <= 0) {
      await toggleHabitDone(habitId, dayKey);
      return;
    }
    await addAmount(habitId, dayKey, step);
    // Reaching the goal through a row tap must match setDone: a day is never
    // both done and skipped. addAmount deliberately preserves skip for its
    // other callers, so clear it here once completion has actually been
    // reached, leaving partial progress on a skipped day untouched.
    final log = await logFor(habitId, dayKey);
    if (log != null && log.done && log.skipped) {
      await setSkipped(habitId, dayKey, false);
    }
  }

  Future<void> toggleHabitDone(String habitId, String dayKey) async {
    final existing = await logFor(habitId, dayKey);
    if (existing != null && existing.done) {
      await setDone(habitId, dayKey, false);
    } else {
      await logDone(habitId, dayKey);
    }
  }

  Future<void> backfill(
    String habitId,
    String dayKey,
    double amount,
    bool done,
  ) async {
    await _db.transaction(() async {
      final existing = await logFor(habitId, dayKey);
      final now = nowMs();
      await _upsertLogRow(
        habitId: habitId,
        dayKey: dayKey,
        amount: amount,
        done: done,
        skipped: existing?.skipped ?? false,
        now: now,
      );
      await _enqueue('habit_log:$habitId', '$habitId@$dayKey', 'update');
      await _touchHabit(habitId);
    });
  }
}
