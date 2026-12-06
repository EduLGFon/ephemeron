// Notes: nested folders, Markdown bodies, event links, overflow notes,
// FTS5 search, attachments. Offline-first/local; note sync is OneNote-only
// when configured. Backend sync engine covers habits/focus only, so notes
// (and note tags) are not backend-synced.
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/search/sanitize.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/outbox_helper.dart';
import 'package:ephemeron/data/repositories/pending_operations_repository.dart';
import 'package:ephemeron/data/repositories/tag_store.dart';
import 'package:image/image.dart' as img;

part 'note_repository/folders.dart';
part 'note_repository/notes.dart';
part 'note_repository/search.dart';
part 'note_repository/links.dart';
part 'note_repository/attachments.dart';

class NoteSearchHit {
  const NoteSearchHit({required this.note, required this.snippet});
  final Note note;
  final String snippet;
}

class _NoteRepositoryBase {
  _NoteRepositoryBase(this._db, {this._attachmentDir});

  final AppDatabase _db;
  final Directory? _attachmentDir;
}

class NoteRepository extends _NoteRepositoryBase
    with
        _NoteFolderOps,
        _NoteCrudOps,
        _NoteSearchOps,
        _NoteLinkOps,
        _NoteAttachmentOps {
  NoteRepository(super._db, {super.attachmentDir});

  /// Event column cap. Full description text always lives in the canonical
  /// linked note (Events.notesOverflowNoteId).
  static const int eventDescriptionMaxChars = 8000;

  /// Capped value stored in Events.notes for Google sync. The linked note
  /// keeps the untruncated body.
  static String? cappedEventNotes(String? fullText) {
    final text = fullText?.trim();
    if (text == null || text.isEmpty) return null;
    return text.length > eventDescriptionMaxChars
        ? '${text.substring(0, eventDescriptionMaxChars)}'
              '\n(continued in Ephemeron)'
        : text;
  }

  static final _linkPattern = RegExp(r'\[\[([^\[\]]+)\]\]');

  static List<String> extractLinkedTitles(String? body) {
    if (body == null || body.isEmpty) return [];
    final out = <String>[];
    for (final m in _linkPattern.allMatches(body)) {
      final title = m.group(1)!.trim();
      if (title.isNotEmpty && !out.contains(title)) out.add(title);
    }
    return out;
  }
}
