part of '../../sync_engine.dart';

extension on SyncEngine {
  Future<void> _applyTaskOp(GoogleApiClient client, OutboxData op) async {
    final t = await (_db.select(
      _db.tasks,
    )..where((x) => x.id.equals(op.entityId))).getSingleOrNull();
    if (t == null) return;
    final listId = await _remoteTaskListId(t.listId) ?? '@default';
    if (t.deletedAt != null) {
      if (t.remoteId != null) {
        await client.taskDelete(listId, t.remoteId!);
      }
      return;
    }
    if (op.op == 'move' && t.remoteId != null) {
      final p = _opPayload(op);
      final fromRemote =
          p['fromRemoteListId'] as String? ??
          (p['fromListId'] == null
              ? null
              : await _remoteTaskListId(p['fromListId'] as String));
      final destinationRemote = await _remoteTaskListId(t.listId);
      if (fromRemote != null &&
          destinationRemote != null &&
          fromRemote != destinationRemote) {
        final previous = await _previousRemoteTaskId(t);
        final moved = await _taskMoveWithConflictRetry(
          client,
          sourceListId: fromRemote,
          taskId: t.remoteId!,
          destinationListId: destinationRemote,
          previous: previous,
          onFresh: (etag, position) => _saveTaskSyncState(
            t.id,
            remoteEtag: Value(etag),
            orderPosition: Value(position),
            dirty: true,
          ),
        );
        final current = await (_db.select(
          _db.tasks,
        )..where((x) => x.id.equals(t.id))).getSingleOrNull();
        await _saveTaskSyncState(
          t.id,
          remoteId: Value(moved['id'] as String? ?? t.remoteId),
          remoteEtag: Value(moved['etag'] as String?),
          orderPosition: Value(moved['position'] as String?),
          dirty: current?.updatedAt != t.updatedAt,
        );
        return;
      }
      if (fromRemote == listId) {
        // Insert/patch already succeeded and was persisted before the move.
        // This op now only applies local ordering; never re-insert or re-patch.
        await _applyTaskOrder(client, t, listId, remoteId: t.remoteId!);
        return;
      }
    }
    if (t.remoteId == null) {
      final created = await client.taskInsert(listId, taskToGoogle(t));
      final remoteId = created['id'] as String?;
      if (remoteId == null) {
        throw GoogleApiException(500, 'Google insert returned no id');
      }
      // Persist before moving: a failed move must not cause a second insert
      // on the next sync. The op becomes move-only below.
      await _saveTaskSyncState(
        t.id,
        remoteId: Value(remoteId),
        remoteEtag: Value(created['etag'] as String?),
        orderPosition: Value(created['position'] as String?),
        dirty: true,
      );
      await _switchTaskOpToMove(op.id, listId);
      await _applyTaskOrder(client, t, listId, remoteId: remoteId);
      return;
    }
    Map<String, dynamic> updated;
    try {
      updated = await client.taskPatch(
        listId,
        t.remoteId!,
        taskToGoogle(t),
        etag: t.remoteEtag,
      );
    } on GoogleApiException catch (err) {
      // Stale If-Match etag can never succeed by blind backoff retries. Fetch
      // the current etag once and re-apply local intent with it.
      if (err.status != 412 || client is! GoogleItemReader) rethrow;
      final remote = await (client as GoogleItemReader).taskGet(
        listId,
        t.remoteId!,
      );
      final freshEtag = remote['etag'] as String?;
      if (freshEtag == null || freshEtag.isEmpty) rethrow;
      updated = await client.taskPatch(
        listId,
        t.remoteId!,
        taskToGoogle(t),
        etag: freshEtag,
      );
    }
    // Same split as insert: keep the patched etag/position even if the
    // following move fails, so the retry is move-only with a fresh etag.
    await _saveTaskSyncState(
      t.id,
      remoteEtag: Value(updated['etag'] as String?),
      orderPosition: Value(updated['position'] as String?),
      dirty: true,
    );
    await _switchTaskOpToMove(op.id, listId);
    await _applyTaskOrder(client, t, listId, remoteId: t.remoteId!);
  }

  /// Applies the locally stored order through tasks.move(previous) and marks
  /// the row clean only after the move succeeds.
  Future<void> _applyTaskOrder(
    GoogleApiClient client,
    Task t,
    String remoteListId, {
    required String remoteId,
  }) async {
    final previous = await _previousRemoteTaskId(t, remoteId: remoteId);
    final moved = await _taskMoveWithConflictRetry(
      client,
      sourceListId: remoteListId,
      taskId: remoteId,
      destinationListId: remoteListId,
      previous: previous,
      onFresh: (etag, position) => _saveTaskSyncState(
        t.id,
        remoteEtag: Value(etag),
        orderPosition: Value(position),
        dirty: true,
      ),
    );
    final current = await (_db.select(
      _db.tasks,
    )..where((x) => x.id.equals(t.id))).getSingleOrNull();
    await _saveTaskSyncState(
      t.id,
      remoteId: Value(moved['id'] as String? ?? remoteId),
      remoteEtag: Value(moved['etag'] as String?),
      orderPosition: Value(moved['position'] as String?),
      dirty: current?.updatedAt != t.updatedAt,
    );
  }

  /// Writes the remote identity/ordering reply without implicitly clearing
  /// anything else: insert/patch keep [dirty] true until the move succeeds.
  Future<void> _saveTaskSyncState(
    String taskId, {
    Value<String?> remoteId = const Value.absent(),
    Value<String?> remoteEtag = const Value.absent(),
    Value<String?> orderPosition = const Value.absent(),
    required bool dirty,
  }) async {
    await (_db.update(_db.tasks)..where((x) => x.id.equals(taskId))).write(
      TasksCompanion(
        remoteId: remoteId,
        remoteEtag: remoteEtag,
        orderPosition: orderPosition,
        dirty: Value(dirty),
      ),
    );
  }

  /// Converts a successful insert/patch into a move-only retry. Retry state
  /// (attempts, nextTryAt) is kept, so an interrupted push cannot bypass
  /// backoff by rewriting its op.
  Future<void> _switchTaskOpToMove(String opId, String remoteListId) async {
    await (_db.update(_db.outbox)..where((o) => o.id.equals(opId))).write(
      OutboxCompanion(
        op: const Value('move'),
        payload: Value(jsonEncode({'fromRemoteListId': remoteListId})),
      ),
    );
  }

  /// Calls tasks.move, recovering once from a stale etag (412): re-read the
  /// task from the remote list, persist the fresh etag/position, then retry.
  /// The second failure propagates, leaving the row dirty and its op due.
  Future<Map<String, dynamic>> _taskMoveWithConflictRetry(
    GoogleApiClient client, {
    required String sourceListId,
    required String taskId,
    required String destinationListId,
    required String? previous,
    required Future<void> Function(String? etag, String? position) onFresh,
  }) async {
    try {
      return await _taskMove(
        client,
        sourceListId,
        taskId,
        destinationListId,
        previous: previous,
      );
    } on GoogleApiException catch (e) {
      if (!e.isConflict) rethrow;
      Map<String, dynamic>? fresh;
      for (final listId in <String>{sourceListId, destinationListId}) {
        final page = await client.tasksList(listId);
        for (final item in page.items) {
          if (item['id'] == taskId) {
            fresh = item;
            break;
          }
        }
        if (fresh != null) break;
      }
      if (fresh == null) rethrow;
      await onFresh(fresh['etag'] as String?, fresh['position'] as String?);
      return await _taskMove(
        client,
        sourceListId,
        taskId,
        destinationListId,
        previous: previous,
      );
    }
  }

  /// Computes the remoteId of the task immediately before [t] in local order.
  /// Used as the `previous` argument for tasks.move (null = top of list).
  Future<String?> _previousRemoteTaskId(Task t, {String? remoteId}) async {
    // An unassigned task has no reliable sibling scope: do not group it with
    // unrelated rows that happen to have an empty listId.
    if (t.listId == null) return null;
    final all =
        await (_db.select(_db.tasks)
              ..where((x) => x.listId.equals(t.listId!) & x.deletedAt.isNull())
              ..orderBy([
                (x) => OrderingTerm.asc(x.sortOrder),
                (x) => OrderingTerm.asc(x.createdAt),
              ]))
            .get();
    final idx = all.indexWhere((x) => x.id == t.id);
    if (idx <= 0) return null;
    for (var i = idx - 1; i >= 0; i--) {
      final rid = all[i].id == t.id ? remoteId : all[i].remoteId;
      if (rid != null && rid.isNotEmpty) return rid;
    }
    return null;
  }

  /// Calls tasks.move, passing `previous` when supported. The shared
  /// [GoogleApiClient] interface does not expose `previous`; the concrete
  /// client/fake accepts it as an optional named parameter. When previous is
  /// null (top of list) we use the typed 3-arg call so existing fakes that do
  /// not declare the named parameter remain compatible.
  Future<Map<String, dynamic>> _taskMove(
    GoogleApiClient client,
    String sourceTaskListId,
    String taskId,
    String destinationTaskListId, {
    String? previous,
  }) {
    if (previous == null) {
      return client.taskMove(sourceTaskListId, taskId, destinationTaskListId);
    }
    final dynamic c = client;
    return c.taskMove(
      sourceTaskListId,
      taskId,
      destinationTaskListId,
      previous: previous,
    ) as Future<Map<String, dynamic>>;
  }

  Future<void> _applyTaskListOp(GoogleApiClient client, OutboxData op) async {
    final list = await (_db.select(
      _db.taskLists,
    )..where((l) => l.id.equals(op.entityId))).getSingleOrNull();
    if (list == null) return;
    if (op.op == 'delete' || list.deletedAt != null) {
      if (list.remoteId != null) {
        await client.taskListDelete(list.remoteId!);
      }
      await _hardDeleteTaskList(list.id);
      return;
    }
    if (list.remoteId == null) {
      final created = await client.taskListCreate(list.name);
      await (_db.update(
        _db.taskLists,
      )..where((l) => l.id.equals(list.id))).write(
        TaskListsCompanion(
          remoteId: Value(created['id'] as String?),
          remoteEtag: Value(created['etag'] as String?),
          dirty: const Value(false),
        ),
      );
    } else {
      final updated = await client.taskListPatch(list.remoteId!, list.name);
      await (_db.update(
        _db.taskLists,
      )..where((l) => l.id.equals(list.id))).write(
        TaskListsCompanion(
          remoteEtag: Value(updated['etag'] as String?),
          dirty: const Value(false),
        ),
      );
    }
  }
}
