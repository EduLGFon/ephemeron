// Task, list, tag and smart-list repository. Drift/local only.
// Every mutation writes optimistically and enqueues an outbox row;
// the user never waits on the network.
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/search/limits.dart';
import 'package:ephemeron/core/search/sanitize.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/outbox_helper.dart';
import 'package:ephemeron/data/repositories/pending_operations_repository.dart';
import 'package:ephemeron/data/repositories/tag_store.dart';
import 'package:ephemeron/data/services/alarm_cancel.dart';
import 'package:ephemeron/domain/sources/source_move.dart';
import 'package:ephemeron/domain/tasks/recurring_task.dart';
import 'package:ephemeron/domain/tasks/smart_filter.dart';

part 'task_repository/lists.dart';
part 'task_repository/tasks.dart';
part 'task_repository/completion.dart';
part 'task_repository/occurrences.dart';
part 'task_repository/queries.dart';
part 'task_repository/move.dart';
part 'task_repository/tags.dart';
part 'task_repository/smart_lists.dart';
part 'task_repository/trash.dart';
part 'task_repository/duplicate.dart';

class _TaskRepositoryBase {
  _TaskRepositoryBase(this._db);

  final AppDatabase _db;

  Future<void> _enqueue(
    String entity,
    String entityId,
    String op, {
    String? payload,
  }) => enqueueOutbox(
    _db,
    entity: entity,
    entityId: entityId,
    op: op,
    payload: payload,
  );

  Future<void> _enqueueRemoteDelete({
    required String taskId,
    required String listRemoteId,
    required String taskRemoteId,
    required String account,
  }) {
    return enqueueOutbox(
      _db,
      entity: 'task_remote',
      entityId: taskId,
      op: 'delete',
      payload: jsonEncode({
        'account': account,
        'listRemoteId': listRemoteId,
        'taskRemoteId': taskRemoteId,
      }),
    );
  }

  Future<String?> _defaultListId() async {
    final lists =
        await (_db.select(_db.taskLists)
              ..where((l) => l.deletedAt.isNull())
              ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)])
              ..limit(1))
            .get();
    return lists.isEmpty ? null : lists.single.id;
  }

  Future<String?> _accountOfList(String? listId) async {
    if (listId == null) return null;
    return (await _list(listId))?.googleAccount;
  }

  Future<String?> _microsoftAccountOfList(String? listId) async {
    if (listId == null) return null;
    return (await _list(listId))?.microsoftAccount;
  }

  /// Microsoft stamp for a cross-list reassignment via [updateTask].
  /// Returns absent when the list does not change. Cross-source moves
  /// (Microsoft to/from any other source) are blocked with a clear message
  /// because Graph has no move endpoint and silently re-homing the row
  /// would orphan or duplicate the remote task.
  Future<Value<String?>> _msStampForListChange(
    String taskId,
    String? newListId,
  ) async {
    if (newListId == null) return const Value.absent();
    final current = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(taskId))).getSingleOrNull();
    if (current == null || current.listId == newListId) {
      return const Value.absent();
    }
    final sourceMs =
        current.microsoftAccount ??
        await _microsoftAccountOfList(current.listId);
    final targetMs = await _microsoftAccountOfList(newListId);
    if (sourceMs != targetMs && (sourceMs != null || targetMs != null)) {
      throw SourceMoveException(
        'Moving tasks between Microsoft and other lists '
        'is not supported yet.',
      );
    }
    return Value(targetMs);
  }

  Future<TaskList?> _list(String listId) {
    return (_db.select(
      _db.taskLists,
    )..where((l) => l.id.equals(listId))).getSingleOrNull();
  }

  String _like(String query) => '%${sanitizeSearch(query)}%';

  bool _blank(String query) => sanitizeSearch(query).trim().isEmpty;

  String _effectiveOccurrenceDate({
    String? plannedStart,
    String? plannedDate,
    String? dueDate,
  }) {
    if (plannedStart != null && plannedStart.length >= 10) {
      return plannedStart.substring(0, 10);
    }
    if (plannedDate != null) return plannedDate;
    if (dueDate != null) return dueDate;
    return dateKey(DateTime.now());
  }

  DateTime _parseDateKey(String value) {
    final p = value.split('-');
    return DateTime.utc(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }

  DateTime _taskBaseUtcForDate(DateTime d) {
    return DateTime.utc(d.year, d.month, d.day, d.hour, d.minute);
  }

  String _formatLocalIso(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}T'
      '${dt.hour.toString().padLeft(2, '0')}:'
      '${dt.minute.toString().padLeft(2, '0')}';
  String _shiftBaseDate(Task task) => task.dueDate ?? _baseDateKey(task);

  String? _shiftPlannedDate(
    String? plannedDate,
    String? dueDate,
    DateTime nextDue,
  ) {
    if (plannedDate == null || dueDate == null) return plannedDate;
    final nextKey = dateKey(nextDue);
    final deltaDays = _parseDateKey(nextKey)
        .difference(_parseDateKey(dueDate))
        .inDays;
    final p = plannedDate.split('-');
    return dateKey(
      DateTime.utc(
        int.parse(p[0]),
        int.parse(p[1]),
        int.parse(p[2]) + deltaDays,
      ),
    );
  }

  String? _shiftPlannedStart(
    String? plannedStart,
    String? dueDate,
    DateTime nextDue,
  ) {
    if (plannedStart == null || dueDate == null) return plannedStart;
    final nextKey = dateKey(nextDue);
    final deltaDays = _parseDateKey(nextKey)
        .difference(_parseDateKey(dueDate))
        .inDays;
    final dt = DateTime.parse(plannedStart);
    final shifted = DateTime(
      dt.year,
      dt.month,
      dt.day + deltaDays,
      dt.hour,
      dt.minute,
    );
    return _formatLocalIso(shifted);
  }

  String? _shiftPlannedEnd(
    String? plannedEnd,
    String? dueDate,
    DateTime nextDue,
  ) {
    if (plannedEnd == null || dueDate == null) return plannedEnd;
    final nextKey = dateKey(nextDue);
    final deltaDays = _parseDateKey(nextKey)
        .difference(_parseDateKey(dueDate))
        .inDays;
    final dt = DateTime.parse(plannedEnd);
    final shifted = DateTime(
      dt.year,
      dt.month,
      dt.day + deltaDays,
      dt.hour,
      dt.minute,
    );
    return _formatLocalIso(shifted);
  }

  Future<bool> _hasSiblingOccurrence(
    String seriesId,
    String occurrenceDate,
  ) async {
    final rows =
        await (_db.select(_db.tasks)..where(
              (t) =>
                  t.seriesId.equals(seriesId) &
                  t.recurrenceKey.equals(occurrenceDate) &
                  t.deletedAt.isNull(),
            ))
            .get();
    return rows.isNotEmpty;
  }

  DateTime _taskBaseUtc(Task task) {
    if (task.dueDate != null) {
      final p = task.dueDate!.split('-');
      final mins = task.dueTime ?? 0;
      return DateTime.utc(
        int.parse(p[0]),
        int.parse(p[1]),
        int.parse(p[2]),
        mins ~/ 60,
        mins % 60,
      );
    }
    if (task.plannedStart != null && task.plannedStart!.isNotEmpty) {
      return DateTime.parse(task.plannedStart!).toUtc();
    }
    if (task.plannedDate != null) {
      final p = task.plannedDate!.split('-');
      return DateTime.utc(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
    }
    return DateTime.now().toUtc();
  }

  String _baseDateKey(Task task) {
    if (task.plannedStart != null && task.plannedStart!.isNotEmpty) {
      return task.plannedStart!.substring(0, 10);
    }
    if (task.plannedDate != null) return task.plannedDate!;
    if (task.dueDate != null) return task.dueDate!;
    return dateKey(DateTime.now());
  }
}

class TaskRepository extends _TaskRepositoryBase
    with
        _TaskListOps,
        _TaskCrudOps,
        _TaskCompletionOps,
        _TaskOccurrenceOps,
        _TaskQueryOps,
        _TaskMoveOps,
        _TaskTagOps,
        _TaskSmartListOps,
        _TaskTrashOps,
        _TaskDuplicateOps {
  TaskRepository(super._db);

  /// Creates a task in the Inbox without the default-list fallback used by
  /// [createTask]. Local-only: no list means no cloud account ownership.
  Future<String> createInboxTask({
    required String title,
    int priority = 0,
    String? dueDate,
    int? dueTime,
    String? rrule,
    List<String> tags = const [],
  }) async {
    final id = newId();
    final now = nowMs();
    await _db.transaction(() async {
      await _db
          .into(_db.tasks)
          .insert(
            TasksCompanion.insert(
              id: id,
              title: Value(title),
              listId: const Value(null),
              priority: Value(priority),
              dueDate: Value(dueDate),
              dueTime: Value(dueTime),
              seriesId: Value(rrule != null && rrule.isNotEmpty ? id : null),
              recurrenceKey: Value(
                rrule != null && rrule.isNotEmpty ? dueDate : null,
              ),
              seriesOrigin: Value(
                rrule != null && rrule.isNotEmpty ? dueDate : null,
              ),
              rrule: Value(rrule),
              dirty: const Value(true),
              createdAt: now,
              updatedAt: now,
            ),
          );
      if (tags.isNotEmpty) await setTaskTags(id, tags);
      await _enqueue('task', id, 'create');
    });
    return id;
  }
}

/// Computes planned-field shifts for a bulk/row reschedule to [targetDate].
/// The delta is measured from the task's effective old date (planned date or
/// planned start, else due date) so plannedDate, plannedStart and plannedEnd
/// move by the same calendar-day delta as the task's displayed day.
({String? plannedDate, String? plannedStart, String? plannedEnd})
taskReschedulePlan(Task task, String targetDate) {
  String? shiftDate(String? value, int delta) {
    if (value == null || value.length < 10) return value;
    final p = value.substring(0, 10).split('-');
    if (p.length != 3) return value;
    final y = int.tryParse(p[0]);
    final m = int.tryParse(p[1]);
    final d = int.tryParse(p[2]);
    if (y == null || m == null || d == null) return value;
    final shifted = DateTime.utc(y, m, d + delta);
    final key =
        '${shifted.year.toString().padLeft(4, '0')}-'
        '${shifted.month.toString().padLeft(2, '0')}-'
        '${shifted.day.toString().padLeft(2, '0')}';
    return value.length > 10 ? '$key${value.substring(10)}' : key;
  }

  int deltaDays = 0;
  final oldKey = (task.plannedStart != null && task.plannedStart!.length >= 10)
      ? task.plannedStart!.substring(0, 10)
      : (task.plannedDate ?? task.dueDate);
  if (oldKey != null && oldKey.length >= 10) {
    final old = DateTime.tryParse(oldKey);
    final target = DateTime.tryParse(targetDate);
    if (old != null && target != null) {
      deltaDays = DateTime.utc(
        target.year,
        target.month,
        target.day,
      ).difference(DateTime.utc(old.year, old.month, old.day)).inDays;
    }
  }
  return (
    plannedDate: shiftDate(task.plannedDate, deltaDays),
    plannedStart: shiftDate(task.plannedStart, deltaDays),
    plannedEnd: shiftDate(task.plannedEnd, deltaDays),
  );
}
