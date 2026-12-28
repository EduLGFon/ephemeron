part of '../task_repository.dart';

mixin _TaskCompletionOps on _TaskRepositoryBase {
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
  });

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
  });

  Future<List<String>> taskTagIds(String taskId);

  String? _seriesOriginKey(Task task) {
    if (task.seriesOrigin != null && task.seriesOrigin!.isNotEmpty) {
      return task.seriesOrigin;
    }
    if (task.recurrenceKey != null && task.recurrenceKey!.isNotEmpty) {
      return task.recurrenceKey;
    }
    final base = _taskBaseUtc(task);
    return dateKey(base);
  }

  DateTime? _seriesOriginUtc(Task task) {
    final key = _seriesOriginKey(task);
    if (key == null) return null;
    final p = key.split('-');
    if (p.length != 3) return null;
    final y = int.tryParse(p[0]);
    final m = int.tryParse(p[1]);
    final d = int.tryParse(p[2]);
    if (y == null || m == null || d == null) return null;
    if (task.dueDate != null || task.dueTime != null) {
      final mins = task.dueTime ?? 0;
      return DateTime.utc(y, m, d, mins ~/ 60, mins % 60);
    }
    if (task.plannedStart != null && task.plannedStart!.length >= 16) {
      final dt = DateTime.tryParse(task.plannedStart!);
      if (dt != null) return DateTime.utc(y, m, d, dt.hour, dt.minute);
    }
    return DateTime.utc(y, m, d);
  }

  Future<int> _seriesRowCount(String seriesId) async {
    final count = _db.tasks.id.count();
    final row =
        await (_db.selectOnly(_db.tasks)
              ..addColumns([count])
              ..where(_db.tasks.seriesId.equals(seriesId)))
            .getSingle();
    return row.read(count) ?? 0;
  }

  Future<DateTime?> _nextOccurrence(
    Task task, {
    required DateTime currentDueUtc,
    required DateTime completedAtUtc,
    required String mode,
    required int? consumedOccurrences,
  }) {
    return Future.value(
      nextTaskDueDate(
        currentDueUtc: currentDueUtc,
        completedAtUtc: completedAtUtc,
        rrule: task.rrule,
        mode: mode,
        seriesOriginUtc: _seriesOriginUtc(task),
        consumedOccurrences: consumedOccurrences,
      ),
    );
  }

  Future<void> completeTask(String id, {DateTime? at}) async {
    final task = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    final completedMs = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final completedUtc = DateTime.fromMillisecondsSinceEpoch(
      completedMs,
      isUtc: true,
    );
    final mode = task.repeatMode ?? 'from_due_date';
    final originKey = _seriesOriginKey(task);
    await _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          completedAt: Value(completedMs),
          updatedAt: Value(nowMs()),
          dirty: const Value(true),
        ),
      );
      if (task.rrule != null && task.rrule!.isNotEmpty) {
        final seriesId = task.seriesId ?? id;
        final consumed = mode == 'from_completion_date'
            ? await _seriesRowCount(seriesId)
            : null;
        var next = await _nextOccurrence(
          task,
          currentDueUtc: _taskBaseUtc(task),
          completedAtUtc: completedUtc,
          mode: mode,
          consumedOccurrences: consumed,
        );
        // Skip occurrence dates that already have a sibling row.
        while (next != null &&
            await _hasSiblingOccurrence(seriesId, dateKey(next))) {
          next = await _nextOccurrence(
            task,
            currentDueUtc: _taskBaseUtcForDate(next),
            completedAtUtc: _taskBaseUtcForDate(next),
            mode: 'from_due_date',
            consumedOccurrences: null,
          );
        }
        if (next != null) {
          final tagIds = await taskTagIds(id);
          final tagNames = <String>[];
          for (final tid in tagIds) {
            final tag = await (_db.select(
              _db.tags,
            )..where((g) => g.id.equals(tid))).getSingleOrNull();
            if (tag != null) tagNames.add(tag.name);
          }
          await createTask(
            title: task.title,
            listId: task.listId,
            notes: task.notes,
            priority: task.priority,
            dueDate: task.dueDate == null ? null : dateKey(next),
            plannedDate: _shiftPlannedDate(
              task.plannedDate,
              _shiftBaseDate(task),
              next,
            ),
            plannedStart: _shiftPlannedStart(
              task.plannedStart,
              _shiftBaseDate(task),
              next,
            ),
            plannedEnd: _shiftPlannedEnd(
              task.plannedEnd,
              _shiftBaseDate(task),
              next,
            ),
            seriesId: task.seriesId,
            recurrenceKey: dateKey(next),
            seriesOrigin: originKey,
            dueTime: task.dueDate == null
                ? null
                : ((next.hour == 0 && next.minute == 0)
                      ? null
                      : next.hour * 60 + next.minute),
            durationMin: task.durationMin,
            rrule: task.rrule,
            repeatMode: task.repeatMode,
            parentId: task.parentId,
            tags: tagNames,
            alarmPreset: task.alarmPreset,
            reminders: task.reminders,
          );
        }
      }
      await _enqueue('task', id, 'update');
    });
    await cancelAlarmsForEntity(_db, id);
  }

  Future<void> markWontDo(String id, {DateTime? at}) async {
    final task = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    final completedMs = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final completedUtc = DateTime.fromMillisecondsSinceEpoch(
      completedMs,
      isUtc: true,
    );
    final mode = task.repeatMode ?? 'from_due_date';
    final originKey = _seriesOriginKey(task);
    await _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          wontDo: const Value(true),
          completedAt: Value(completedMs),
          updatedAt: Value(nowMs()),
          dirty: const Value(true),
        ),
      );
      if (task.rrule != null && task.rrule!.isNotEmpty) {
        final seriesId = task.seriesId ?? id;
        final consumed = mode == 'from_completion_date'
            ? await _seriesRowCount(seriesId)
            : null;
        var next = await _nextOccurrence(
          task,
          currentDueUtc: _taskBaseUtc(task),
          completedAtUtc: completedUtc,
          mode: mode,
          consumedOccurrences: consumed,
        );
        while (next != null &&
            await _hasSiblingOccurrence(seriesId, dateKey(next))) {
          next = await _nextOccurrence(
            task,
            currentDueUtc: _taskBaseUtcForDate(next),
            completedAtUtc: _taskBaseUtcForDate(next),
            mode: 'from_due_date',
            consumedOccurrences: null,
          );
        }
        if (next != null) {
          final tagIds = await taskTagIds(id);
          final tagNames = <String>[];
          for (final tid in tagIds) {
            final tag = await (_db.select(
              _db.tags,
            )..where((g) => g.id.equals(tid))).getSingleOrNull();
            if (tag != null) tagNames.add(tag.name);
          }
          await createTask(
            title: task.title,
            listId: task.listId,
            notes: task.notes,
            priority: task.priority,
            dueDate: task.dueDate == null ? null : dateKey(next),
            plannedDate: _shiftPlannedDate(
              task.plannedDate,
              _shiftBaseDate(task),
              next,
            ),
            plannedStart: _shiftPlannedStart(
              task.plannedStart,
              _shiftBaseDate(task),
              next,
            ),
            plannedEnd: _shiftPlannedEnd(
              task.plannedEnd,
              _shiftBaseDate(task),
              next,
            ),
            seriesId: task.seriesId,
            recurrenceKey: dateKey(next),
            seriesOrigin: originKey,
            dueTime: task.dueDate == null
                ? null
                : ((next.hour == 0 && next.minute == 0)
                      ? null
                      : next.hour * 60 + next.minute),
            durationMin: task.durationMin,
            rrule: task.rrule,
            repeatMode: task.repeatMode,
            parentId: task.parentId,
            tags: tagNames,
            alarmPreset: task.alarmPreset,
            reminders: task.reminders,
          );
        }
      }
      await _enqueue('task', id, 'update');
    });
    await cancelAlarmsForEntity(_db, id);
  }

  /// Materializes the next local occurrence after a recurring task was
  /// completed remotely (for example in Google Tasks' own UI). Leaves the
  /// completed remote row untouched, while creating a normal local successor
  /// (and outbox create) exactly once on the completion transition.
  Future<bool> materializeRemoteCompletionSuccessor(
    String id, {
    required int completedAtMs,
  }) async {
    final task = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (task == null || task.rrule == null || task.rrule!.isEmpty) {
      return false;
    }
    final mode = task.repeatMode ?? 'from_due_date';
    final originKey = _seriesOriginKey(task);
    final completedUtc = DateTime.fromMillisecondsSinceEpoch(
      completedAtMs,
      isUtc: true,
    );
    var created = false;
    await _db.transaction(() async {
      final seriesId = task.seriesId ?? id;
      final consumed = mode == 'from_completion_date'
          ? await _seriesRowCount(seriesId)
          : null;
      var next = await _nextOccurrence(
        task,
        currentDueUtc: _taskBaseUtc(task),
        completedAtUtc: completedUtc,
        mode: mode,
        consumedOccurrences: consumed,
      );
      while (next != null &&
          await _hasSiblingOccurrence(seriesId, dateKey(next))) {
        next = await _nextOccurrence(
          task,
          currentDueUtc: _taskBaseUtcForDate(next),
          completedAtUtc: _taskBaseUtcForDate(next),
          mode: 'from_due_date',
          consumedOccurrences: null,
        );
      }
      if (next == null) return;
      final tagIds = await taskTagIds(id);
      final tagNames = <String>[];
      for (final tid in tagIds) {
        final tag = await (_db.select(
          _db.tags,
        )..where((g) => g.id.equals(tid))).getSingleOrNull();
        if (tag != null) tagNames.add(tag.name);
      }
      await createTask(
        title: task.title,
        listId: task.listId,
        notes: task.notes,
        priority: task.priority,
        dueDate: task.dueDate == null ? null : dateKey(next),
        plannedDate: _shiftPlannedDate(
          task.plannedDate,
          _shiftBaseDate(task),
          next,
        ),
        plannedStart: _shiftPlannedStart(
          task.plannedStart,
          _shiftBaseDate(task),
          next,
        ),
        plannedEnd: _shiftPlannedEnd(
          task.plannedEnd,
          _shiftBaseDate(task),
          next,
        ),
        seriesId: task.seriesId,
        recurrenceKey: dateKey(next),
        seriesOrigin: originKey,
        dueTime: task.dueDate == null
            ? null
            : ((next.hour == 0 && next.minute == 0)
                  ? null
                  : next.hour * 60 + next.minute),
        durationMin: task.durationMin,
        rrule: task.rrule,
        repeatMode: task.repeatMode,
        parentId: task.parentId,
        tags: tagNames,
        alarmPreset: task.alarmPreset,
        reminders: task.reminders,
      );
      created = true;
    });
    return created;
  }

  Future<void> uncompleteTask(String id) async {
    await _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          completedAt: const Value(null),
          updatedAt: Value(nowMs()),
          dirty: const Value(true),
        ),
      );
      await _enqueue('task', id, 'update');
    });
  }

  /// Advances a recurring task to its next due date without completing.
  Future<void> skipOccurrence(String id) async {
    final task = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    if (task.rrule == null || task.rrule!.isEmpty) return;
    final seriesId = task.seriesId ?? id;
    var base = _taskBaseUtc(task);
    var next = await _nextOccurrence(
      task,
      currentDueUtc: base,
      completedAtUtc: base,
      mode: 'from_due_date',
      consumedOccurrences: null,
    );
    while (next != null &&
        await _hasSiblingOccurrence(seriesId, dateKey(next))) {
      base = _taskBaseUtcForDate(next);
      next = await _nextOccurrence(
        task,
        currentDueUtc: base,
        completedAtUtc: base,
        mode: 'from_due_date',
        consumedOccurrences: null,
      );
    }
    if (next == null) return;
    final n = next;
    await _db.transaction(() async {
      await updateTask(
        id,
        dueDate: () => task.dueDate == null ? null : dateKey(n),
        plannedDate: () =>
            _shiftPlannedDate(task.plannedDate, _shiftBaseDate(task), n),
        plannedStart: () =>
            _shiftPlannedStart(task.plannedStart, _shiftBaseDate(task), n),
        plannedEnd: () =>
            _shiftPlannedEnd(task.plannedEnd, _shiftBaseDate(task), n),
        dueTime: () => task.dueDate == null
            ? null
            : ((n.hour == 0 && n.minute == 0) ? null : n.hour * 60 + n.minute),
      );
      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          seriesId: Value(task.seriesId),
          recurrenceKey: Value(dateKey(n)),
          seriesOrigin: Value(task.seriesOrigin ?? _seriesOriginKey(task)),
        ),
      );
    });
  }
}
