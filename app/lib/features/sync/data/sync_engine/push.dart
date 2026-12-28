part of '../sync_engine.dart';

extension on SyncEngine {
  Future<int> _pushOutbox(GoogleApiClient client) async {
    final ops =
        await (_db.select(_db.outbox)
              ..where(
                (o) =>
                    o.attempts.isSmallerThanValue(SyncEngine.maxAttempts) &
                    (o.nextTryAt.isNull() |
                        o.nextTryAt.isSmallerOrEqualValue(_now())),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.createdAt)]))
            .get();
    var done = 0;
    for (final op in ops) {
      // Habits and focus sync via cloud backup snapshots, not the outbox;
      // the Google engine only pushes its own entities.
      if (!SyncEngine._isGoogleEntity(op.entity)) continue;
      // Multi-account: a row stamped with another signed-in account is
      // left due for that account's loop. Never push it under this token:
      // a wrong-account call 404s and must not delete the row.
      if (!await _ownedByActiveAccount(op)) continue;
      try {
        await _applyOp(client, op);
        await _stampAccount(op);
        await (_db.delete(_db.outbox)..where((o) => o.id.equals(op.id))).go();
        done++;
      } on GoogleApiException catch (e) {
        debugPrint(
          '[sync] push op failed entity=${op.entity} status=${e.status}',
        );
        await _handleOpError(op, e);
      } on Exception catch (e) {
        debugPrint(
          '[sync] push op failed entity=${op.entity} '
          'type=${e.runtimeType}',
        );
        _recordFailure(e);
        await (_db.update(_db.outbox)..where((o) => o.id.equals(op.id))).write(
          OutboxCompanion(
            attempts: Value(op.attempts + 1),
            nextTryAt: Value(_now() + _backoffMs(op.attempts)),
            lastError: const Value('sync failed'),
          ),
        );
      }
    }
    return done;
  }

  /// Whether [op] may be pushed under the active account. Rows stamped
  /// with a different account belong to that account's loop. Legacy rows
  /// without a stamp keep the old single-account behavior (owned).
  Future<bool> _ownedByActiveAccount(OutboxData op) async {
    if (account == null) return true;
    if (op.entity == 'event_remote' || op.entity == 'task_remote') {
      final owner = _opPayload(op)['account'] as String?;
      return owner == null || owner == account;
    }
    if (op.entity == 'event') {
      final e = await (_db.select(
        _db.events,
      )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
      if (e == null) return true;
      return e.googleAccount == null || e.googleAccount == account;
    }
    if (op.entity == 'task') {
      final t = await (_db.select(
        _db.tasks,
      )..where((x) => x.id.equals(op.entityId))).getSingleOrNull();
      if (t == null) return true;
      return t.googleAccount == null || t.googleAccount == account;
    }
    if (op.entity == 'task_list') {
      final l = await (_db.select(
        _db.taskLists,
      )..where((x) => x.id.equals(op.entityId))).getSingleOrNull();
      if (l == null) return true;
      return l.googleAccount == null || l.googleAccount == account;
    }
    return true;
  }

  /// True when the row behind [op] has no verified Google account stamp yet.
  /// Legacy rows must not be dropped on a wrong-account 404.
  Future<bool> _hasUnstampedGoogleOwner(OutboxData op) async {
    if (op.entity == 'event') {
      final row = await (_db.select(
        _db.events,
      )..where((e) => e.id.equals(op.entityId))).getSingleOrNull();
      return row?.googleAccount == null;
    }
    if (op.entity == 'task') {
      final row = await (_db.select(
        _db.tasks,
      )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
      return row?.googleAccount == null;
    }
    if (op.entity == 'task_list') {
      final row = await (_db.select(
        _db.taskLists,
      )..where((l) => l.id.equals(op.entityId))).getSingleOrNull();
      return row?.googleAccount == null;
    }
    if (op.entity == 'event_remote' || op.entity == 'task_remote') {
      return _opPayload(op)['account'] == null;
    }
    return false;
  }

  /// Records which account last pushed a row, so the next run pushes it
  /// under the same account instead of 404ing under another token.
  Future<void> _stampAccount(OutboxData op) async {
    if (account == null) return;
    if (op.entity == 'event') {
      await (_db.update(_db.events)..where((t) => t.id.equals(op.entityId)))
          .write(EventsCompanion(googleAccount: Value(account)));
    } else if (op.entity == 'task') {
      await (_db.update(_db.tasks)..where((t) => t.id.equals(op.entityId)))
          .write(TasksCompanion(googleAccount: Value(account)));
    } else if (op.entity == 'task_list') {
      await (_db.update(_db.taskLists)..where((l) => l.id.equals(op.entityId)))
          .write(TaskListsCompanion(googleAccount: Value(account)));
    }
  }
}
