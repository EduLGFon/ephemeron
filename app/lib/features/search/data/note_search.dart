// Note search with operator filters. Mirrors NoteRepository.searchNotes but
// also supports `has:attachment` and operator-only queries, which the plain
// repository search cannot express because it requires a non-empty text query.
import 'package:drift/drift.dart';
import 'package:ephemeron/core/search/sanitize.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/pending_operations_repository.dart';
import 'package:ephemeron/domain/search/search_query.dart';

/// Returns at most [limit] non-deleted notes matching [filter].
///
/// Task-only operators (tag, list, due, is) are ignored here: notes have no
/// due date, list or completion state. Free text and `has:attachment` apply.
Future<List<NoteSearchHit>> searchNotesWithFilter(
  AppDatabase db,
  SearchQueryFilter filter, {
  int limit = 20,
}) async {
  final text = sanitizeSearch(filter.text);
  if (text.isEmpty && !filter.hasAttachment) return [];
  final q = db.select(db.notes)
    ..where(
      (t) =>
          t.deletedAt.isNull() &
          t.id.isNotInQuery(
            pendingIdsQuery(db, entity: 'note', ops: const {'trash'}),
          ),
    );
  if (text.isNotEmpty) {
    final like = '%$text%';
    q.where((t) => t.title.like(like) | t.body.like(like));
  }
  if (filter.hasAttachment) {
    final attached = db.selectOnly(db.attachments)
      ..addColumns([db.attachments.ownerId])
      ..where(db.attachments.ownerType.equals('note'));
    q.where((t) => t.id.isInQuery(attached));
  }
  // Cap in SQL after ordering so only the requested newest matches are loaded,
  // without fetching and mapping every matching row.
  q
    ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
    ..limit(limit);
  final rows = await q.get();
  return [
    for (final n in rows) NoteSearchHit(note: n, snippet: _snippet(n, text)),
  ];
}

String _snippet(Note note, String query) {
  // Operator-only queries have no free-text match to center a preview on.
  if (query.isEmpty) return '';
  final body = note.body ?? '';
  final idx = body.toLowerCase().indexOf(query.toLowerCase());
  if (idx < 0) {
    final t = note.title;
    return t.length > 80 ? '${t.substring(0, 80)}...' : t;
  }
  final start = (idx - 30).clamp(0, body.length);
  final end = (idx + query.length + 30).clamp(0, body.length);
  final prefix = start > 0 ? '...' : '';
  final suffix = end < body.length ? '...' : '';
  return '$prefix${body.substring(start, end)}$suffix';
}
