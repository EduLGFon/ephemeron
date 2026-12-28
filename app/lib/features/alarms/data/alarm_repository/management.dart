part of '../alarm_repository.dart';

/// Alarm states that still represent a pending alarm.
const _pendingAlarmStates = ['scheduled', 'snoozed'];

mixin _AlarmManagementOps on _AlarmRepositoryBase {
  Future<void> cancelForSource(String sourceType, String sourceId) async {
    final rows =
        await (_db.select(_db.alarmsIndex)..where(
              (a) =>
                  a.sourceType.equals(sourceType) & a.sourceId.equals(sourceId),
            ))
            .get();
    final cancelledIds = <String>[];
    var failures = 0;
    for (final r in rows) {
      if (r.requestCode != null) {
        try {
          await AlarmScheduler.cancel(r.requestCode!);
        } catch (_) {
          failures++;
          continue;
        }
      }
      cancelledIds.add(r.id);
    }
    if (cancelledIds.isNotEmpty) {
      await (_db.delete(
        _db.alarmsIndex,
      )..where((a) => a.id.isIn(cancelledIds))).go();
    }
    if (failures > 0) {
      developer.log(
        'source cancel failures count=$failures',
        name: 'ephemeron.alarm',
      );
    }
  }

  Stream<List<AlarmsIndexData>> watchMissed() {
    return (_db.select(_db.alarmsIndex)
          ..where((a) => a.state.equals('missed'))
          ..orderBy([(a) => OrderingTerm.desc(a.fireAtUtc)]))
        .watch();
  }

  Stream<List<AlarmsIndexData>> watchUpcoming({int limit = 20}) {
    return (_db.select(_db.alarmsIndex)
          ..where((a) => a.state.isIn(_pendingAlarmStates))
          ..orderBy([(a) => OrderingTerm.asc(a.fireAtUtc)])
          ..limit(limit))
        .watch();
  }

  Future<List<AlarmsIndexData>> dueAlarms() async {
    final now = _now();
    return (_db.select(_db.alarmsIndex)
          ..where(
            (a) =>
                a.state.isIn(_pendingAlarmStates) &
                a.fireAtUtc.isSmallerOrEqualValue(now),
          )
          ..orderBy([(a) => OrderingTerm.asc(a.fireAtUtc)]))
        .get();
  }

  /// Schedules the Settings "Test" button as a real mirrored alarm row.
  /// Native startRing verifies a stored 'fired' row in alarms_index, so a
  /// native-only schedule without a Drift row could never produce audio.
  Future<void> scheduleTestAlarm(
    AlarmPreset preset, {
    int delaySeconds = 10,
  }) async {
    final seconds = delaySeconds < 1 ? 1 : delaySeconds;
    final now = _now();
    final fireAt = now + seconds * 1000;
    await (_db.delete(_db.alarmsIndex)..where(
          (a) => a.requestCode.equals(1) | a.sourceId.equals('alarm-test'),
        ))
        .go();
    await _db
        .into(_db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: newId(),
            sourceType: 'test',
            sourceId: 'alarm-test',
            fireAtUtc: fireAt,
            requestCode: const Value(1),
            state: const Value('scheduled'),
            kind: const Value('alarm'),
            title: const Value('Test alarm'),
            preset: Value(preset.id),
          ),
        );
    await AlarmScheduler.schedulePreset(
      requestCode: 1,
      fireAtUtcMs: fireAt,
      preset: preset,
      title: 'Test alarm',
      body: 'If you see this, alarms work.',
      sourceType: 'test',
      sourceId: 'alarm-test',
      kind: 'alarm',
    );
  }

  Future<void> markFired(String id) async {
    await (_db.update(_db.alarmsIndex)..where((a) => a.id.equals(id))).write(
      const AlarmsIndexCompanion(state: Value('fired')),
    );
  }

  Future<AlarmsIndexData?> latestFired() async {
    return (_db.select(_db.alarmsIndex)
          ..where((a) => a.state.equals('fired'))
          ..orderBy([(a) => OrderingTerm.desc(a.fireAtUtc)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<AlarmsIndexData?> byRequestCode(int requestCode) async {
    return (_db.select(
      _db.alarmsIndex,
    )..where((a) => a.requestCode.equals(requestCode))).getSingleOrNull();
  }

  Future<void> snoozeRequest(int requestCode, {int minutes = 10}) {
    return _serialized(() async {
      // Stop the native ring before rescheduling; snooze reuses this request
      // code, so a still-running ring service would keep playing.
      await AlarmScheduler.cancel(requestCode);
      final row = await (_db.select(
        _db.alarmsIndex,
      )..where((a) => a.requestCode.equals(requestCode))).getSingleOrNull();
      final fireAt =
          DateTime.now().toUtc().millisecondsSinceEpoch + minutes * msPerMinute;
      final preset = AlarmPreset.tryParse(row?.preset);
      await AlarmScheduler.schedule(
        requestCode: requestCode,
        fireAtUtcMs: fireAt,
        useAlarmClock: preset?.needsAlarmClock ?? false,
        title: decorateAlarmTitle(
          stripAlarmTitleSuffix(row?.title ?? 'Snoozed alarm'),
          fireAt,
          nowUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          allDay: false,
        ),
        body: row?.body ?? '',
        preset: row?.preset ?? AlarmPreset.notification.id,
        sourceType: row?.sourceType,
        sourceId: row?.sourceId,
        phase: row?.phase,
        kind: row?.kind ?? 'alarm',
        fullScreen: preset?.usesFullScreen ?? false,
      );
      // Schedule's native upsert writes state 'scheduled', so the snoozed state
      // must be written after it. Rebuilds preserve 'snoozed' rows and codes.
      await (_db.update(
        _db.alarmsIndex,
      )..where((a) => a.requestCode.equals(requestCode))).write(
        AlarmsIndexCompanion(
          fireAtUtc: Value(fireAt),
          state: const Value('snoozed'),
          body: Value(row?.body),
          phase: Value(row?.phase),
        ),
      );
    });
  }

  Future<void> markDone(int requestCode) {
    return _serialized(() async {
      final row = await (_db.select(
        _db.alarmsIndex,
      )..where((a) => a.requestCode.equals(requestCode))).getSingleOrNull();
      await AlarmScheduler.cancel(requestCode);
      await (_db.update(_db.alarmsIndex)
            ..where((a) => a.requestCode.equals(requestCode)))
          .write(const AlarmsIndexCompanion(state: Value('done')));
      if (row != null) {
        await _completeSource(row.sourceType, row.sourceId);
      }
    });
  }

  Future<void> completeHabitPlusOne(int requestCode) {
    return _serialized(() async {
      final row = await (_db.select(
        _db.alarmsIndex,
      )..where((a) => a.requestCode.equals(requestCode))).getSingleOrNull();
      await AlarmScheduler.cancel(requestCode);
      await (_db.update(_db.alarmsIndex)
            ..where((a) => a.requestCode.equals(requestCode)))
          .write(const AlarmsIndexCompanion(state: Value('done')));
      if (row == null) return;
      final st = row.sourceType;
      if (st != 'habit' && st != 'habit_reminder') return;
      final baseId = _baseSourceId(row.sourceId);
      final dayKey = _habitDayKey(row.sourceId);
      final habit = await (_db.select(
        _db.habits,
      )..where((h) => h.id.equals(baseId))).getSingleOrNull();
      final rawStep = habit?.increment;
      final step = (rawStep == null || rawStep == 0) ? 1.0 : rawStep;
      await HabitRepository(_db).addAmount(baseId, dayKey, step);
      await cancelHabitDayAlarms(_db, baseId, dayKey);
    });
  }

  Future<void> _completeSource(String sourceType, String sourceId) async {
    final baseId = _baseSourceId(sourceId);
    try {
      if (sourceType == 'task' ||
          sourceType == 'task_reminder' ||
          sourceType == 'task_due_tomorrow') {
        final task = await (_db.select(
          _db.tasks,
        )..where((t) => t.id.equals(baseId))).getSingleOrNull();
        if (task == null || task.completedAt != null) return;
        await TaskRepository(_db).completeTask(baseId);
        await cancelAlarmsForEntity(_db, baseId);
        return;
      }
      if (sourceType == 'habit' || sourceType == 'habit_reminder') {
        final dayKey = _habitDayKey(sourceId);
        await HabitRepository(_db).logDone(baseId, dayKey);
        await cancelHabitDayAlarms(_db, baseId, dayKey);
      }
    } catch (_) {
      // Best effort: the alarm itself is already resolved.
    }
  }

  String _baseSourceId(String sourceId) {
    final at = sourceId.indexOf('@');
    if (at >= 0) return sourceId.substring(0, at);
    final hash = sourceId.indexOf('#');
    return hash >= 0 ? sourceId.substring(0, hash) : sourceId;
  }

  String _habitDayKey(String sourceId) {
    final at = sourceId.indexOf('@');
    if (at >= 0 && at + 1 < sourceId.length) {
      return normalizeHabitDayKey(sourceId.substring(at + 1));
    }
    return habitDateKey(DateTime.now());
  }

  Future<void> dismissRequest(int requestCode) {
    return _serialized(() async {
      await AlarmScheduler.cancel(requestCode);
      await (_db.update(_db.alarmsIndex)
            ..where((a) => a.requestCode.equals(requestCode)))
          .write(const AlarmsIndexCompanion(state: Value('dismissed')));
    });
  }

  /// Cancels pending alarms for a habit on [dayKey] (YYYY-MM-DD local key)
  /// without removing future days' reminders.
  Future<void> cancelForHabitDay(String habitId, String dayKey) async {
    final canonical = normalizeHabitDayKey(dayKey);
    final parsed = DateTime.tryParse(canonical);
    final sourceIds = <String>{'$habitId@$canonical'};
    if (parsed != null) {
      sourceIds.add('$habitId@${parsed.year}-${parsed.month}-${parsed.day}');
    }
    for (final sourceId in sourceIds) {
      await cancelForSource('habit', sourceId);
      await cancelForSource('habit_reminder', sourceId);
    }
  }
}
