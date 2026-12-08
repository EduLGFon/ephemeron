// Note editor: autosave (debounced 800 ms), Read/Edit modes, inline Markdown
// styling while editing, tappable checklists, word count, attachments,
// pin/duplicate/move/delete with undo.
// Split across `note_editor_screen/` parts; this file stays the stable import
// path for callers and owns the public widget, its provider and the enums.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/note_repository.dart';
import '../../settings/application/settings_providers.dart';
import '../../sync/application/pending_operations.dart';
import '../../sync/application/sync_providers/sync_parity_strings.dart';
import '../application/note_markdown.dart';
import '../application/notes_providers.dart';
import 'markdown_editing_controller.dart' show MarkdownEditingController;
import 'markdown_preview.dart' show MarkdownPreview, countWords;

part 'note_editor_screen/state.dart';
part 'note_editor_screen/menu.dart';
part 'note_editor_screen/toolbar.dart';
part 'note_editor_screen/status_line.dart';
part 'note_editor_screen/links_section.dart';
part 'note_editor_screen/attachments_section.dart';

enum _NoteMode { read, edit }

enum _SaveStatus { idle, saving, saved, failed }

final _noteProvider = StreamProvider.family<Note?, String>((ref, id) {
  return ref.watch(noteRepositoryProvider).watchNote(id);
});

/// Display-only sync state for one attachment. Remote mapping rows are the
/// single source of truth; no schema or write path is added here.
enum _AttachmentSyncState {
  localOnly,
  google,
  microsoft,
  oneNote,
  error,
  unknown,
}

class _AttachmentSyncInfo {
  const _AttachmentSyncInfo(this.state);

  final _AttachmentSyncState state;
}

final _attachmentCloudRowsProvider =
    StreamProvider.family<List<CloudAttachment>, String>((ref, attachmentId) {
      final db = ref.watch(appDatabaseProvider);
      return (db.select(
        db.cloudAttachments,
      )..where((t) => t.attachmentId.equals(attachmentId))).watch();
    });

final _attachmentResourceRowsProvider =
    StreamProvider.family<List<OneNoteResource>, String>((ref, attachmentId) {
      final db = ref.watch(appDatabaseProvider);
      return (db.select(
        db.oneNoteResources,
      )..where((t) => t.attachmentId.equals(attachmentId))).watch();
    });

final _attachmentErrorRowsProvider =
    StreamProvider.family<List<OutboxData>, String>((ref, entityId) {
      final db = ref.watch(appDatabaseProvider);
      return (db.select(db.outbox)..where(
            (t) => t.entityId.equals(entityId) & t.lastError.isNotNull(),
          ))
          .watch();
    });

final _attachmentSyncStateProvider =
    Provider.family<
      _AttachmentSyncInfo,
      ({String noteId, String attachmentId})
    >((ref, ids) {
      final clouds =
          ref.watch(_attachmentCloudRowsProvider(ids.attachmentId)).value ??
          const <CloudAttachment>[];
      final resources =
          ref.watch(_attachmentResourceRowsProvider(ids.attachmentId)).value ??
          const <OneNoteResource>[];
      final errors =
          ref.watch(_attachmentErrorRowsProvider(ids.attachmentId)).value ??
          const <OutboxData>[];
      final noteErrors =
          ref.watch(_attachmentErrorRowsProvider(ids.noteId)).value ??
          const <OutboxData>[];
      if (errors.isNotEmpty || noteErrors.isNotEmpty) {
        return const _AttachmentSyncInfo(_AttachmentSyncState.error);
      }
      for (final row in clouds) {
        if ((row.remoteId ?? '').isNotEmpty ||
            (row.remoteUrl ?? '').isNotEmpty) {
          return _AttachmentSyncInfo(
            row.provider == 'microsoft'
                ? _AttachmentSyncState.microsoft
                : _AttachmentSyncState.google,
          );
        }
      }
      if (resources.any(
        (r) => (r.remoteId ?? '').isNotEmpty || (r.remoteUrl ?? '').isNotEmpty,
      )) {
        return const _AttachmentSyncInfo(_AttachmentSyncState.oneNote);
      }
      if (clouds.isNotEmpty || resources.isNotEmpty) {
        return const _AttachmentSyncInfo(_AttachmentSyncState.unknown);
      }
      return const _AttachmentSyncInfo(_AttachmentSyncState.localOnly);
    });

class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({super.key, required this.noteId});

  final String noteId;

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}
