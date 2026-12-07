part of '../../sync_engine.dart';

extension on SyncEngine {
  Future<void> _applyTaskOp(GoogleApiClient client, OutboxData op) async {
    final t = await (_db.select(
      _db.tasks,
    )..where((x) => x.id.equals(op.entityId))).getSingleOrNull();
    if (t == null) return;
    final listId = await _remoteTaskListId(t.listId) ?? '@default';
    if (op.op == 'delete' || t.deletedAt != null) {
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
        final moved = await _taskMove(
          client,
          fromRemote,
          t.remoteId!,
          destinationRemote,
          previous: previous,
        );
        await (_db.update(_db.tasks)..where((x) => x.id.equals(t.id))).write(
          TasksCompanion(
            remoteId: Value(moved['id'] as String? ?? t.remoteId),
            remoteEtag: Value(moved['etag'] as String?),
            orderPosition: Value(moved['position'] as String?),
            dirty: const Value(false),
          ),
        );
        return;
      }
    }
    if (t.remoteId == null) {
      final created = await client.taskInsert(listId, taskToGoogle(t));
      var remoteId = created['id'] as String?;
      var remoteEtag = created['etag'] as String?;
      var orderPosition = created['position'] as String?;
      if (remoteId != null) {
        // Place the new task according to local ordering. Google inserts at
        // top by default; move(previous=...) makes local reorder round-trip.
        final previous = await _previousRemoteTaskId(t, remoteId: remoteId);
        final moved = await _taskMove(
          client,
          listId,
          remoteId,
          listId,
          previous: previous,
        );
        remoteId = moved['id'] as String? ?? remoteId;
        remoteEtag = moved['etag'] as String? ?? remoteEtag;
        orderPosition = moved['position'] as String? ?? orderPosition;
      }
      await (_db.update(_db.tasks)..where((x) => x.id.equals(t.id))).write(
        TasksCompanion(
          remoteId: Value(remoteId),
          remoteEtag: Value(remoteEtag),
          orderPosition: Value(orderPosition),
          dirty: const Value(false),
        ),
      );
    } else {
      final updated = await client.taskPatch(
        listId,
        t.remoteId!,
        taskToGoogle(t),
        etag: t.remoteEtag,
      );
      var remoteEtag = updated['etag'] as String?;
      var orderPosition = updated['position'] as String?;
      // Re-apply local ordering so a reorder (dirty+update) round-trips.
      // Google does not expose position via patch; only tasks.move does.
      final previous = await _previousRemoteTaskId(t, remoteId: t.remoteId);
      final moved = await _taskMove(
        client,
        listId,
        t.remoteId!,
        listId,
        previous: previous,
      );
      remoteEtag = moved['etag'] as String? ?? remoteEtag;
      orderPosition = moved['position'] as String? ?? orderPosition;
      await (_db.update(_db.tasks)..where((x) => x.id.equals(t.id))).write(
        TasksCompanion(
          remoteEtag: Value(remoteEtag),
          orderPosition: Value(orderPosition),
          dirty: const Value(false),
        ),
      );
    }
  }

  /// Computes the remoteId of the task immediately before [t] in local order.
  /// Used as the `previous` argument for tasks.move (null = top of list).
  Future<String?> _previousRemoteTaskId(Task t, {String? remoteId}) async {
    final all =
        await (_db.select(_db.tasks)
              ..where(
                (x) => x.listId.equals(t.listId ?? '') & x.deletedAt.isNull(),
              )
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
