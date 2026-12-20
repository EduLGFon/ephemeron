// Google Tasks <-> Drift mapper. Local-only fields are never overwritten by
// remote data; last-writer-wins applies to shared fields.
import 'package:drift/drift.dart';

import '../../data/drift/app_database.dart';
import '../../domain/tasks/eisenhower.dart';

class MappedTask {
  MappedTask({required this.companion, required this.remoteEtag});
  final TasksCompanion companion;
  final String? remoteEtag;
}

final RegExp _googleTaskPrioritySuffix = RegExp(
  r'(?:^|\s+)-p([1-4])\s*$',
  caseSensitive: false,
);

({String title, int priority}) decodeGoogleTaskTitle(String? rawTitle) {
  final title = rawTitle ?? '';
  final match = _googleTaskPrioritySuffix.firstMatch(title);
  if (match == null) {
    return (title: title, priority: 0);
  }
  final visual = int.parse(match.group(1)!);
  final clean = title.substring(0, match.start).trimRight();
  return (title: clean, priority: storedPriority(visual));
}

String encodeGoogleTaskTitle(String title, int priority) {
  final clean = decodeGoogleTaskTitle(title).title;
  final visual = visualPriority(priority);
  if (visual == 0) return clean;
  return clean.isEmpty ? '-p$visual' : '$clean -p$visual';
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
  final decoded = decodeGoogleTaskTitle(g['title'] as String?);
  return MappedTask(
    companion: TasksCompanion(
      id: Value(localId),
      listId: Value(listId),
      title: Value(decoded.title),
      notes: Value(g['notes'] as String?),
      priority: Value(decoded.priority),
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
  'title': encodeGoogleTaskTitle(t.title, t.priority),
  if (t.notes != null) 'notes': t.notes,
  if (t.dueDate != null) 'due': '${t.dueDate}T00:00:00.000Z',
  if (t.completedAt != null)
    'status': 'completed'
  else if (t.deletedAt != null)
    'deleted': true,
};
