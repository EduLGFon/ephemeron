part of '../task_repository.dart';

mixin _TaskTagOps on _TaskRepositoryBase {
  // Tags.

  Future<String> ensureTag(String name, {String? color}) =>
      ensureTagRow(_db, name, color: color);

  Stream<List<Tag>> watchTags() {
    return (_db.select(
      _db.tags,
    )..orderBy([(g) => OrderingTerm.asc(g.name)])).watch();
  }

  Future<List<String>> taskTagIds(String taskId) async {
    final rows = await (_db.select(
      _db.taskTags,
    )..where((tt) => tt.taskId.equals(taskId))).get();
    return rows.map((r) => r.tagId).toList();
  }

  Future<List<String>> taskTagNames(String taskId) async {
    final ids = await taskTagIds(taskId);
    if (ids.isEmpty) return const <String>[];
    final rows = await (_db.select(
      _db.tags,
    )..where((t) => t.id.isIn(ids))).get();
    return rows.map((r) => r.name).toList();
  }

  Future<void> setTaskTags(String taskId, List<String> names) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.taskTags,
      )..where((tt) => tt.taskId.equals(taskId))).go();
      for (final n in names) {
        final tagId = await ensureTag(n);
        await _db
            .into(_db.taskTags)
            .insert(TaskTagsCompanion.insert(taskId: taskId, tagId: tagId));
      }
      await (_db.update(_db.tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(updatedAt: Value(nowMs())),
      );
      await _enqueue('task', taskId, 'update');
    });
  }
}
