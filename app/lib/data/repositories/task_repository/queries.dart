part of '../task_repository.dart';

mixin _TaskQueryOps on _TaskRepositoryBase {
  Stream<List<Task>> watchOpen({String? listId}) {
    final q = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            t.completedAt.isNull() &
            t.id.isNotInQuery(
              pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
            ) &
            (listId == null
                ? t.parentId.isNull()
                : t.listId.equals(listId) & t.parentId.isNull()),
      );
    q.orderBy([
      (t) => OrderingTerm.desc(t.pinned),
      (t) => OrderingTerm.asc(t.dueDate),
      (t) => OrderingTerm.asc(t.sortOrder),
    ]);
    return q.watch();
  }

  Stream<List<Task>> watchTrash() {
    return (_db.select(_db.tasks)
          ..where(
            (t) =>
                t.deletedAt.isNotNull() &
                t.id.isNotInQuery(
                  pendingIdsQuery(_db, entity: 'task', ops: const {'purge'}),
                ),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
        .watch();
  }

  /// Global-search hits: open and completed tasks, newest first.
  Future<List<Task>> searchTasks(String query, {int limit = 20}) async {
    final q = query.trim();
    if (q.isEmpty || _blank(q)) return [];
    final like = _like(q);
    return (_db.select(_db.tasks)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.id.isNotInQuery(
                  pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
                ) &
                (t.title.like(like) | t.notes.like(like)),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
          ..limit(limit))
        .get();
  }

  /// Global-search hits with structured operator constraints.
  ///
  /// [text] keeps the free-text behavior of [searchTasks]. Tag and list values
  /// are names, resolved to ids here. [completed] is null for any status.
  /// Tasks have no attachments, so [hasAttachment] always yields no hits.
  /// No constraints means no rows, matching the empty-query rule.
  Future<List<Task>> searchTasksFiltered({
    String text = '',
    List<String> tagNames = const [],
    List<String> listNames = const [],
    String? dueFrom,
    String? dueTo,
    bool? completed,
    bool hasAttachment = false,
    int limit = 20,
  }) async {
    final freeText = sanitizeSearch(text);
    if (hasAttachment ||
        (freeText.isEmpty &&
            tagNames.isEmpty &&
            listNames.isEmpty &&
            dueFrom == null &&
            dueTo == null &&
            completed == null)) {
      return [];
    }
    final q = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            t.id.isNotInQuery(
              pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
            ),
      );
    if (freeText.isNotEmpty) {
      final like = '%$freeText%';
      q.where((t) => t.title.like(like) | t.notes.like(like));
    }
    if (listNames.isNotEmpty) {
      final names = [for (final n in listNames) n.toLowerCase()];
      final rows = await (_db.select(
        _db.taskLists,
      )..where((l) => l.name.lower().isIn(names) & l.deletedAt.isNull())).get();
      final ids = rows.map((l) => l.id).toList();
      if (ids.isEmpty) return [];
      q.where((t) => t.listId.isIn(ids));
    }
    if (tagNames.isNotEmpty) {
      final names = [for (final n in tagNames) n.toLowerCase()];
      final rows = await (_db.select(
        _db.tags,
      )..where((g) => g.name.lower().isIn(names))).get();
      final ids = rows.map((g) => g.id).toList();
      if (ids.isEmpty) return [];
      final tagged = _db.selectOnly(_db.taskTags)
        ..addColumns([_db.taskTags.taskId])
        ..where(_db.taskTags.tagId.isIn(ids));
      q.where((t) => t.id.isInQuery(tagged));
    }
    if (dueFrom != null) {
      q.where((t) => t.dueDate.isBiggerOrEqualValue(dueFrom));
    }
    if (dueTo != null) {
      q.where((t) => t.dueDate.isSmallerOrEqualValue(dueTo));
    }
    if (completed != null) {
      q.where(
        (t) => completed ? t.completedAt.isNotNull() : t.completedAt.isNull(),
      );
    }
    q
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
      ..limit(limit);
    return q.get();
  }

  /// Open, non-deleted tasks carrying [tagId], newest first.
  Future<List<Task>> searchTasksForTag(
    String tagId, {
    int limit = tagTaskLimit,
  }) async {
    final query =
        _db.select(_db.tasks).join([
          innerJoin(_db.taskTags, _db.taskTags.taskId.equalsExp(_db.tasks.id)),
        ])..where(
          _db.taskTags.tagId.equals(tagId) &
              _db.tasks.deletedAt.isNull() &
              _db.tasks.completedAt.isNull() &
              _db.tasks.id.isNotInQuery(
                pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
              ),
        );
    query
      ..orderBy([OrderingTerm.desc(_db.tasks.updatedAt)])
      ..limit(limit);
    final rows = await query.get();
    return [for (final row in rows) row.readTable(_db.tasks)];
  }

  Future<List<Tag>> searchTags(String query, {int limit = 20}) async {
    final q = query.trim();
    if (q.isEmpty || _blank(q)) return [];
    return (_db.select(_db.tags)
          ..where((t) => t.name.like(_like(q)))
          ..orderBy([(t) => OrderingTerm.asc(t.name)])
          ..limit(limit))
        .get();
  }

  Stream<List<Task>> watchCompleted({String? listId, int limit = 200}) {
    final q = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            t.completedAt.isNotNull() &
            t.id.isNotInQuery(
              pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
            ) &
            (listId == null ? const Constant(true) : t.listId.equals(listId)),
      );
    q
      ..orderBy([(t) => OrderingTerm.desc(t.completedAt)])
      ..limit(limit);
    return q.watch();
  }

  Stream<List<Task>> watchSubtasks(String parentId) {
    return (_db.select(_db.tasks)
          ..where(
            (t) =>
                t.parentId.equals(parentId) &
                t.deletedAt.isNull() &
                t.id.isNotInQuery(
                  pendingIdsQuery(_db, entity: 'task', ops: const {'delete'}),
                ),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .watch();
  }

  /// Returns [done, total] for subtasks.
  Future<List<int>> subtaskProgress(String parentId) async {
    final subs = await (_db.select(
      _db.tasks,
    )..where((t) => t.parentId.equals(parentId) & t.deletedAt.isNull())).get();
    return [subs.where((s) => s.completedAt != null).length, subs.length];
  }
}
