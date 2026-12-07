// Google Tasks <-> Drift mapper. Local-only fields are never overwritten by
// remote data; last-writer-wins applies to shared fields.
import 'package:drift/drift.dart';

import '../../data/drift/app_database.dart';

class MappedTask {
  MappedTask({required this.companion, required this.remoteEtag});
  final TasksCompanion companion;
  final String? remoteEtag;
}

MappedTask taskFromGoogle(
  Map<String, dynamic> g,
  String? listId,
  String localId,
) {
  String? dueDate;
  final due = g['due'] as String?;
  if (due != null) dueDate = due.substring(0, 10);
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  return MappedTask(
    companion: TasksCompanion(
      id: Value(localId),
      listId: Value(listId),
      title: Value((g['title'] as String?) ?? ''),
      notes: Value(g['notes'] as String?),
      dueDate: Value(dueDate),
      completedAt: g['status'] == 'completed'
          ? Value(
              DateTime.tryParse(g['completed'] as String? ?? '')
                      ?.toUtc()
                      .millisecondsSinceEpoch ??
                  now,
            )
          : const Value(null),
      deletedAt: (g['deleted'] == true) ? Value(now) : const Value(null),
      // Google Tasks position is an opaque ordering token. Store it so
      // reordering can round-trip via tasks.move(previous=...).
      // Subtasks/parent are API-limited and intentionally not mapped.
      orderPosition: Value(g['position'] as String?),
      remoteId: Value(g['id'] as String?),
      remoteEtag: Value(g['etag'] as String?),
      dirty: const Value(false),
      createdAt: Value(now),
      updatedAt: Value(now),
    ),
    remoteEtag: g['etag'] as String?,
  );
}

Map<String, dynamic> taskToGoogle(Task t) => {
  'title': t.title,
  if (t.notes != null) 'notes': t.notes,
  if (t.dueDate != null) 'due': '${t.dueDate}T00:00:00.000Z',
  if (t.completedAt != null)
    'status': 'completed'
  else if (t.deletedAt != null)
    'deleted': true,
};
