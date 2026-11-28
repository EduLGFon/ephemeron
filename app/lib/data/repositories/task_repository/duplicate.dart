part of '../task_repository.dart';

/// Local copy operations. A duplicate is always a fresh, open, local row:
/// completion, tombstones and remote identity are deliberately not carried
/// over, while user-authored content, tags and ordering are. Every public
/// operation is one Drift transaction so a failure never leaves a half copy.
mixin _TaskDuplicateOps on _TaskRepositoryBase {
  /// Copies [taskId] and, by default, its direct subtasks.
  ///
  /// [listId] overrides the destination list; callers duplicating a list pass
  /// the new list id here. Set [includeSubtasks] to false when duplicating a
  /// subtask itself.
  Future<String> duplicateTask(
    String taskId, {
    String? listId,
    bool includeSubtasks = true,
  }) {
    return _db.transaction(() async {
      final source = await (_db.select(
        _db.tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (source == null || source.deletedAt != null) {
        throw ArgumentError.value(taskId, 'taskId', 'Task not found');
      }
      return _copyTaskTree(
        source,
        listId: listId ?? source.listId,
        includeSubtasks: includeSubtasks,
      );
    });
  }

  /// Copies a list, every active top-level task in it and their subtasks.
  /// Returns the id of the new list. The copy is local-only even when the
  /// source list is cloud-backed, so it stays editable on this device.
  Future<String> duplicateList(String listId, {String? name}) {
    return _db.transaction(() async {
      final source = await _list(listId);
      if (source == null || source.deletedAt != null) {
        throw ArgumentError.value(listId, 'listId', 'List not found');
      }
      final copyId = newId();
      final now = nowMs();
      await _db
          .into(_db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: copyId,
              name: name ?? 'Copy of ${source.name}',
              color: Value(source.color),
              sortOrder: Value(source.sortOrder),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _enqueue('task_list', copyId, 'create');

      final tasks =
          await (_db.select(_db.tasks)
                ..where(
                  (t) =>
                      t.listId.equals(listId) &
                      t.parentId.isNull() &
                      t.deletedAt.isNull(),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
              .get();
      for (final task in tasks) {
        await _copyTaskTree(task, listId: copyId);
      }
      return copyId;
    });
  }

  Future<String> _copyTaskTree(
    Task source, {
    required String? listId,
    bool includeSubtasks = true,
  }) async {
    final copyId = newId();
    await _copyTaskRow(
      source,
      copyId: copyId,
      listId: listId,
      parentId: source.parentId,
    );

    if (includeSubtasks) {
      final children =
          await (_db.select(_db.tasks)
                ..where(
                  (t) => t.parentId.equals(source.id) & t.deletedAt.isNull(),
                )
                ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
              .get();
      for (final child in children) {
        await _copyTaskRow(
          child,
          copyId: newId(),
          listId: listId,
          parentId: copyId,
        );
      }
    }
    return copyId;
  }

  Future<void> _copyTaskRow(
    Task source, {
    required String copyId,
    required String? listId,
    String? parentId,
  }) async {
    final now = nowMs();
    final recurring = source.rrule != null && source.rrule!.isNotEmpty;
    final destination = listId == null ? null : await _list(listId);
    await _db
        .into(_db.tasks)
        .insert(
          TasksCompanion.insert(
            id: copyId,
            title: Value(source.title),
            listId: Value(listId),
            notes: Value(source.notes),
            priority: Value(source.priority),
            dueDate: Value(source.dueDate),
            plannedDate: Value(source.plannedDate),
            plannedStart: Value(source.plannedStart),
            plannedEnd: Value(source.plannedEnd),
            // A copy starts a new series so occurrences never collide.
            seriesId: Value(recurring ? copyId : null),
            recurrenceKey: Value(recurring ? source.recurrenceKey : null),
            dueTime: Value(source.dueTime),
            durationMin: Value(source.durationMin),
            rrule: Value(source.rrule),
            repeatMode: Value(source.repeatMode),
            parentId: Value(parentId),
            pinned: Value(source.pinned),
            wontDo: Value(source.wontDo),
            sortOrder: Value(source.sortOrder),
            alarmPreset: Value(source.alarmPreset),
            reminders: Value(source.reminders),
            dirty: const Value(true),
            // Ownership comes from the destination list, never the source row.
            googleAccount: Value(destination?.googleAccount),
            microsoftAccount: Value(destination?.microsoftAccount),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final tags = await (_db.select(
      _db.taskTags,
    )..where((tt) => tt.taskId.equals(source.id))).get();
    for (final tag in tags) {
      await _db
          .into(_db.taskTags)
          .insert(TaskTagsCompanion.insert(taskId: copyId, tagId: tag.tagId));
    }
    await _enqueue('task', copyId, 'create');
  }
}
