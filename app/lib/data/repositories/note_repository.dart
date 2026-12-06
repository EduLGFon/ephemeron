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

  /// Matches `#tag` tokens in a note body. Letters and numbers are unicode
  /// aware so accented and CJK tags work; `_` and `-` may appear inside a
  /// tag. Trailing punctuation (`,.!?;:`) is excluded by the character
  /// class, and stray leading/trailing `-`/`_` are trimmed.
  static final _hashtagPattern = RegExp(r'#([\p{L}\p{N}_-]+)', unicode: true);

  /// Hashtag names derived from [body], lowercased and de-duplicated.
  /// The stored body is never altered; use the result with [setNoteTags].
  static List<String> hashtagsFromBody(String? body) {
    if (body == null || body.isEmpty) return [];
    final out = <String>[];
    final seen = <String>{};
    for (final match in _hashtagPattern.allMatches(body)) {
      var tag = match
          .group(1)!
          .toLowerCase()
          .replaceAll(RegExp('^[-_]+|[-_]+\$'), '');
      if (tag.isEmpty || !seen.add(tag)) continue;
      out.add(tag);
    }
    return out;
  }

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
