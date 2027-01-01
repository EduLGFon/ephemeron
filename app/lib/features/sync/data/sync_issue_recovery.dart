// Auto-recovery of terminal sync diagnostics at the start of every sync pass.
//
// Sync issues must never outlive the next sync: exhausted outbox rows and
// recorded calendar/task-list errors are cleared before the run so the next
// push and pull retry them and re-record only failures that still occur.
// Diagnostics are non-personal; no payload or raw provider error is read.
import 'package:drift/drift.dart';

import '../../../data/drift/app_database.dart';

/// Provider-owned outbox entities. Habit/focus rows are intentionally excluded:
/// they sync through cloud backup snapshots, not provider outbox engines.
const Set<String> providerOutboxEntities = {
  'event',
  'event_remote',
  'task',
  'task_remote',
  'task_list',
};

/// Resets exhausted outbox rows so the upcoming sync push retries them.
/// Returns the number of revived rows.
Future<int> reviveExhaustedOutbox(
  AppDatabase db, {
  Set<String> entities = providerOutboxEntities,
  int maxAttempts = 5,
}) async {
  if (entities.isEmpty) return 0;
  return (db.update(db.outbox)
        ..where(
          (o) =>
              o.attempts.isBiggerOrEqualValue(maxAttempts) &
              o.entity.isIn(entities),
        ))
      .write(
        const OutboxCompanion(
          attempts: Value(0),
          nextTryAt: Value(null),
          lastError: Value(null),
        ),
      );
}

/// Clears recorded per-calendar/task-list errors before a pull so stale
/// diagnostics are retried automatically instead of waiting for manual Retry.
/// Only meta keys written by the engines match; token/reader rows are untouched.
Future<int> clearSyncStateErrors(AppDatabase db) {
  return (db.update(db.syncState)
        ..where(
          (s) =>
              (s.key.like('cal:%:meta') | s.key.like('tasks%:meta')) &
              s.lastError.isNotNull(),
        ))
      .write(const SyncStateCompanion(lastError: Value(null)));
}
