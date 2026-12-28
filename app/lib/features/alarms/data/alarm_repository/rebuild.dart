part of '../alarm_repository.dart';

/// Missed rows stay indexed long enough to populate the Missed alarms list
/// after a normal overnight hibernation. Older settled rows are trimmed.
const _missedRetentionMs = 24 * msPerHour;

mixin _AlarmRebuildOps
    on
        _AlarmRepositoryBase,
        _AlarmEventCandidatesOps,
        _AlarmTaskCandidatesOps,
        _AlarmCountdownCandidatesOps,
        _AlarmHabitCandidatesOps,
        _AlarmReconcileOps {
  /// Rebuilds the rolling window: next 48 h plus next 60 future alarms.
  /// Called on app open, after occurrence rebuilds, and by the daily job.
  Future<int> rebuildWindow({bool dueTomorrowEnabled = true}) {
    return _serialized(() async {
      final now = _now();
      // Settle everything that came due while the app was not running before
      // planning, so a hibernated batch can never ring on wake.
      await reconcileOverdue(nowMs: now);
      final candidates = <AlarmCandidate>[
        ...await _eventCandidates(now),
        ...await _taskCandidates(),
        if (dueTomorrowEnabled) ...await _dueTomorrowCandidates(now),
        ...await _countdownCandidates(now),
        ...await _habitCandidates(now),
      ];
      final existing = await _db.select(_db.alarmsIndex).get();
      // Focus sessions register their end alarm directly, so there is no
      // occurrence candidate to recreate the mirror. Only a live session may
      // keep its row and OS registration; a deleted session (crash window) must
      // not leave a ghost alarm behind.
      final activeFocusKeys = {
        for (final s in await _db.select(_db.focusSessions).get())
          if (s.endUtc == null && s.targetEndUtc != null)
            '${s.id}:${s.targetEndUtc}',
      };
      // Keep the active ring plus fired/snoozed rows alive while they may still
      // ring or wait to fire, and keep recently missed rows so hibernated
      // alarms remain visible in the Missed alarms list. Reconciliation above
      // already settled overdue pending and stale fired rows.
      final activeCode = AlarmScheduler.activeRingRequestCode;
      final preserved = existing.where((r) {
        final code = r.requestCode;
        if (code == null) return false;
        if (r.state == 'missed') {
          return r.fireAtUtc >= now - _missedRetentionMs;
        }
        if (r.state == 'fired') {
          // The active ring survives even when its fire time is old.
          return code == activeCode || r.fireAtUtc >= now - _missedRetentionMs;
        }
        if (r.sourceType == 'focus' && r.state == 'scheduled') {
          return r.fireAtUtc >= now &&
              activeFocusKeys.contains('${r.sourceId}:${r.fireAtUtc}');
        }
        return r.state == 'snoozed' && r.fireAtUtc >= now - _missedRetentionMs;
      }).toList();
      final preservedIds = {for (final r in preserved) r.id};
      final preservedCodes = {for (final r in preserved) r.requestCode!};
      final planned = planAlarmWindow(
        candidates,
        nowUtcMs: now,
        reservedRequestCodes: preservedCodes,
      );
      final existingCodes = {
        for (final r in existing)
          if (r.requestCode != null) r.requestCode!,
      };
      final plannedCodes = {for (final p in planned) p.requestCode};
      String decorate(PlannedAlarm p) {
        final base = p.title.isEmpty ? p.sourceId : p.title;
        return switch ((p.sourceType, p.allDay)) {
          ('task_due_tomorrow', false) => decorateAlarmTitle(
            base,
            p.fireAtUtcMs,
            nowUtcMs: now,
            allDay: false,
            includeDayLabel: false,
          ),
          ('task_due_tomorrow', true) => base,
          _ => decorateAlarmTitle(
            base,
            p.fireAtUtcMs,
            nowUtcMs: now,
            allDay: p.allDay,
          ),
        };
      }

      // Commit all Drift mirror rows BEFORE calling native scheduling. Native
      // AlarmStore mirrors rows back into this same SQLite file; doing native
      // upserts from inside an open Drift transaction deadlocks/times out on the
      // cross-connection write lock and rolls back otherwise good alarms.
      await _db.transaction(() async {
        if (preserved.isEmpty) {
          await _db.delete(_db.alarmsIndex).go();
        } else {
          await (_db.delete(
            _db.alarmsIndex,
          )..where((a) => a.id.isNotIn(preservedIds))).go();
        }
        for (final p in planned) {
          await _db
              .into(_db.alarmsIndex)
              .insert(
                AlarmsIndexCompanion.insert(
                  id: newId(),
                  sourceType: p.sourceType,
                  sourceId: p.sourceId,
                  fireAtUtc: p.fireAtUtcMs,
                  presetStep: const Value(null),
                  requestCode: Value(p.requestCode),
                  state: const Value('scheduled'),
                  kind: Value(p.kind),
                  title: Value(decorate(p)),
                  preset: Value(p.preset),
                  phase: Value(p.phase),
                  body: Value(p.body),
                ),
              );
        }
      });
      // One failed native registration must never abort the remaining window.
      var scheduleFailures = 0;
      for (final p in planned) {
        final decorated = decorate(p);
        try {
          final preset = AlarmPreset.tryParse(p.preset);
          if (p.kind == 'reminder') {
            await AlarmScheduler.scheduleReminder(
              requestCode: p.requestCode,
              fireAtUtcMs: p.fireAtUtcMs,
              title: decorated,
              body: p.body,
              sourceType: p.sourceType,
              sourceId: p.sourceId,
            );
          } else if (preset != null) {
            await AlarmScheduler.schedulePreset(
              requestCode: p.requestCode,
              fireAtUtcMs: p.fireAtUtcMs,
              preset: preset,
              title: decorated,
              body: p.body,
              phase: p.phase,
              sourceType: p.sourceType,
              sourceId: p.sourceId,
            );
          }
        } catch (_) {
          scheduleFailures++;
        }
      }
      var cancelFailures = 0;
      for (final code
          in existingCodes
              .difference(preservedCodes)
              .difference(plannedCodes)) {
        try {
          await AlarmScheduler.cancel(code);
        } catch (_) {
          cancelFailures++;
        }
      }
      if (scheduleFailures + cancelFailures > 0) {
        // Non-personal diagnostic only; never log titles or source ids.
        developer.log(
          'window native sync failures schedule=$scheduleFailures cancel=$cancelFailures',
          name: 'ephemeron.alarm',
        );
      }
      return planned.length;
    });
  }
}
