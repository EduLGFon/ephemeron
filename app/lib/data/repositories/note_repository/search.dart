part of '../note_repository.dart';

mixin _NoteSearchOps on _NoteRepositoryBase {
  Future<List<NoteSearchHit>> searchNotes(String query) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final stripped = sanitizeSearch(q);
    if (stripped.isEmpty) return [];
    final like = '%$stripped%';
    // Notes tagged via a body hashtag match even when the title/body LIKE
    // does not (e.g. case or '#' prefix differences). Tag names are stored
    // lowercased, matching the sanitized query the same way.
    final tagNoteIds = await _noteIdsForTagQuery(stripped);
    final rows =
        await (_db.select(_db.notes)
              ..where((t) {
                var textFilter = t.title.like(like) | t.body.like(like);
                if (tagNoteIds.isNotEmpty) {
                  textFilter = textFilter | t.id.isIn(tagNoteIds);
                }
                return t.deletedAt.isNull() &
                    t.id.isNotInQuery(
                      pendingIdsQuery(
                        _db,
                        entity: 'note',
                        ops: const {'trash'},
                      ),
                    ) &
                    textFilter;
              })
              ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
            .get();
    return [
      for (final n in rows) NoteSearchHit(note: n, snippet: _snippet(n, q)),
    ];
  }

  /// Ids of non-trashed notes whose tag name matches the sanitized query.
  Future<List<String>> _noteIdsForTagQuery(String stripped) async {
    final tagName = stripped.replaceAll('#', '').trim().toLowerCase();
    if (tagName.isEmpty) return const [];
    final tagRows = await (_db.select(
      _db.tags,
    )..where((g) => g.name.like('%$tagName%'))).get();
    if (tagRows.isEmpty) return const [];
    final tagIds = tagRows.map((t) => t.id).toList();
    final linkRows = await (_db.select(
      _db.noteTags,
    )..where((nt) => nt.tagId.isIn(tagIds))).get();
    return linkRows.map((r) => r.noteId).toSet().toList();
  }

  String _snippet(Note note, String query) {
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
}
