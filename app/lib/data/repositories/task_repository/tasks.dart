part of '../task_repository.dart';

mixin _TaskCrudOps on _TaskRepositoryBase {
  Future<void> setTaskTags(String taskId, List<String> names);

  Future<Task?> getTask(String id) async {
    return (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  // Tasks.

  Future<String> createTask({
    required String title,
    String? listId,
    String? notes,
    int priority = 0,
    String? dueDate,
    String? plannedDate,
    String? plannedStart,
    String? plannedEnd,
    String? seriesId,
    String? recurrenceKey,
    String? seriesOrigin,
    int? dueTime,
    int? durationMin,
    String? rrule,
    String? repeatMode,
    String? parentId,
    bool pinned = false,
    List<String> tags = const [],
    String? alarmPreset,
    String? reminders,
  }) async {
    final id = newId();
    final now = nowMs();
    var list = listId;
    list ??= await _defaultListId();
    final account = await _accountOfList(list);
    final msAccount = await _microsoftAccountOfList(list);
    String? sid = seriesId;
    String? rkey = recurrenceKey;
    if (rrule != null && rrule.isNotEmpty) {
      sid ??= id;
      rkey ??= _effectiveOccurrenceDate(
        plannedStart: plannedStart,
        plannedDate: plannedDate,
        dueDate: dueDate,
      );
    }
    await _db.transaction(() async {
      await _db
          .into(_db.tasks)
          .insert(
            TasksCompanion.insert(
              id: id,
              title: Value(title),
              listId: Value(list),
              notes: Value(notes),
              priority: Value(priority),
              dueDate: Value(dueDate),
              plannedDate: Value(plannedDate),
              plannedStart: Value(plannedStart),
              plannedEnd: Value(plannedEnd),
              seriesId: Value(sid),
              recurrenceKey: Value(rkey),
              seriesOrigin: Value(
                rrule != null && rrule.isNotEmpty
                    ? (seriesOrigin ?? rkey)
                    : null,
              ),
              dueTime: Value(dueTime),
              durationMin: Value(durationMin),
              rrule: Value(rrule),
              repeatMode: Value(repeatMode ?? 'from_due_date'),
              parentId: Value(parentId),
              pinned: Value(pinned),
              alarmPreset: Value(alarmPreset),
              reminders: Value(reminders),
              dirty: const Value(true),
              googleAccount: Value(account),
              microsoftAccount: Value(msAccount),
              createdAt: now,
              updatedAt: now,
            ),
          );
      if (tags.isNotEmpty) await setTaskTags(id, tags);
      await _enqueue('task', id, 'create');
    });
    return id;
  }

  /// Persists the user-defined task order immediately and queues an update so
  /// sync can round-trip it through tasks.move(previous): Google Tasks patch
  /// has no position field.
  Future<void> reorderTasks(List<String> orderedIds) async {
    final now = nowMs();
    await _db.transaction(() async {
      for (var i = 0; i < orderedIds.length; i++) {
        final id = orderedIds[i];
        await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
          TasksCompanion(
            sortOrder: Value(i),
            dirty: const Value(true),
            updatedAt: Value(now),
          ),
        );
        await _enqueueReorderUpdate(id, now);
      }
    });
  }

  /// Reorders are frequent (including undo): keep exactly one pending update
  /// per task instead of appending an op per call. The existing op's backoff
  /// is preserved so repeated reorders cannot bypass retry throttling.
  Future<void> _enqueueReorderUpdate(String taskId, int now) async {
    final existing =
        await (_db.select(_db.outbox)
              ..where(
                (o) =>
                    o.entity.equals('task') &
                    o.entityId.equals(taskId) &
                    o.op.equals('update'),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.createdAt)]))
            .get();
    if (existing.isEmpty) {
      await _enqueue('task', taskId, 'update');
      return;
    }
    for (final duplicate in existing.skip(1)) {
      await (_db.delete(
        _db.outbox,
      )..where((o) => o.id.equals(duplicate.id))).go();
    }
    await (_db.update(_db.outbox)..where((o) => o.id.equals(existing.first.id)))
        .write(OutboxCompanion(createdAt: Value(now)));
  }

  Future<void> updateTask(
    String id, {
    String? title,
    String? notes,
    int? priority,
    String? Function()? dueDate,
    String? Function()? plannedDate,
    String? Function()? plannedStart,
    String? Function()? plannedEnd,
    int? Function()? dueTime,
    int? Function()? durationMin,
    String? Function()? rrule,
    String? listId,
    bool? pinned,
    bool? wontDo,
    int? sortOrder,
    String? Function()? alarmPreset,
    String? Function()? reminders,
  }) async {
    // Evaluate once so the stored value and the linked countdown agree.
    String? previousDueDate;
    if (dueDate != null) {
      previousDueDate = (await (_db.select(
        _db.tasks,
      )..where((t) => t.id.equals(id))).getSingleOrNull())?.dueDate;
    }
    final newDueDate = dueDate == null ? null : dueDate();
    final msStamp = await _msStampForListChange(id, listId);
    await _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          title: title == null ? const Value.absent() : Value(title),
          notes: notes == null ? const Value.absent() : Value(notes),
          priority: priority == null ? const Value.absent() : Value(priority),
          dueDate: dueDate == null ? const Value.absent() : Value(newDueDate),
          plannedDate: plannedDate == null
              ? const Value.absent()
              : Value(plannedDate()),
          plannedStart: plannedStart == null
              ? const Value.absent()
              : Value(plannedStart()),
          plannedEnd: plannedEnd == null
              ? const Value.absent()
              : Value(plannedEnd()),
          dueTime: dueTime == null ? const Value.absent() : Value(dueTime()),
          durationMin: durationMin == null
              ? const Value.absent()
              : Value(durationMin()),
          rrule: rrule == null ? const Value.absent() : Value(rrule()),
          listId: listId == null ? const Value.absent() : Value(listId),
          microsoftAccount: msStamp,
          pinned: pinned == null ? const Value.absent() : Value(pinned),
          wontDo: wontDo == null ? const Value.absent() : Value(wontDo),
          sortOrder: sortOrder == null
              ? const Value.absent()
              : Value(sortOrder),
          alarmPreset: alarmPreset == null
              ? const Value.absent()
              : Value(alarmPreset()),
          reminders: reminders == null
              ? const Value.absent()
              : Value(reminders()),
          updatedAt: Value(nowMs()),
          dirty: const Value(true),
        ),
      );
      if (newDueDate != null &&
          newDueDate.isNotEmpty &&
          newDueDate != previousDueDate) {
        await CountdownRepository(_db)
            .syncLinkedTargetDate('task', id, newDueDate);
      }
      await _enqueue('task', id, 'update');
    });
  }
}
