// Note detail/action pane rendered inside the FAB pill in detail mode.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/time/device_date_format.dart';
import '../../../../core/ui/app_feedback.dart';
import '../../../../core/db/db_provider.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../data/repositories/note_repository.dart';
import '../../../notes/application/note_markdown.dart';
import '../../../notes/application/notes_providers.dart';
import '../../../notes/presentation/markdown_preview.dart';
import '../../../sync/application/pending_operations.dart';
import '../../application/quick_add_draft.dart' show QuickAddKind;
import '../open_quick_add.dart';
import 'detail_not_found.dart';

class NoteDetailPane extends ConsumerStatefulWidget {
  const NoteDetailPane({
    super.key,
    required this.noteId,
    required this.onEdit,
    required this.onClose,
  });

  final String noteId;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  ConsumerState<NoteDetailPane> createState() => _NoteDetailPaneState();
}

class _NoteDetailPaneState extends ConsumerState<NoteDetailPane> {
  late Future<Event?> _linkedEvent;

  @override
  void initState() {
    super.initState();
    _linkedEvent = _loadLinkedEvent();
  }

  @override
  void didUpdateWidget(covariant NoteDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.noteId != widget.noteId) {
      _linkedEvent = _loadLinkedEvent();
    }
  }

  Future<Event?> _loadLinkedEvent() {
    return ref.read(noteRepositoryProvider).eventForNote(widget.noteId);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(appDatabaseProvider);
    final stream = (db.select(
      db.notes,
    )..where((n) => n.id.equals(widget.noteId))).watchSingleOrNull();
    final folders = ref.watch(allFoldersProvider).value ?? const <Folder>[];

    return StreamBuilder<Note?>(
      stream: stream,
      builder: (context, snap) {
        final note = snap.data;
        if (note == null || note.deletedAt != null) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DetailNotFound(
            label: 'Note not found',
            onClose: widget.onClose,
          );
        }
        return _NoteDetailBody(
          note: note,
          folders: folders,
          linkedEvent: _linkedEvent,
          onEdit: widget.onEdit,
          onClose: widget.onClose,
        );
      },
    );
  }
}

class _NoteDetailBody extends ConsumerWidget {
  const _NoteDetailBody({
    required this.note,
    required this.folders,
    required this.linkedEvent,
    required this.onEdit,
    required this.onClose,
  });

  final Note note;
  final List<Folder> folders;
  final Future<Event?> linkedEvent;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = note.title.trim().isEmpty ? '(untitled)' : note.title;
    String folderLabel = 'No folder';
    for (final folder in folders) {
      if (folder.id == note.folderId && folder.deletedAt == null) {
        folderLabel = folder.name;
        break;
      }
    }
    final updated = DeviceDateFormat.date(
      context,
      DateTime.fromMillisecondsSinceEpoch(note.updatedAt).toLocal(),
    );
    final body = note.body ?? '';
    final tags = NoteRepository.hashtagsFromBody(body);

    return SingleChildScrollView(
      key: const ValueKey<String>('note-detail-pane'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              children: [
                IconButton(icon: const Icon(Icons.close), onPressed: onClose),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.edit),
                  label: const Text('Edit'),
                  onPressed: onEdit,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: const ValueKey<String>('note-detail-title'),
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '$folderLabel  •  Updated $updated',
                  style: theme.textTheme.bodySmall,
                ),
                if (note.pinned || tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (note.pinned)
                        const Chip(
                          avatar: Icon(Icons.push_pin, size: 16),
                          label: Text('Pinned'),
                          visualDensity: VisualDensity.compact,
                        ),
                      for (final tag in tags)
                        Chip(
                          label: Text('#$tag'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          if (body.trim().isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Text(
                'No content yet',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: MarkdownBody(
                body: body,
                onToggleTask: (index) => _toggleTask(ref, note, index),
              ),
            ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey<String>('note-detail-pin'),
            leading: Icon(
              note.pinned ? Icons.push_pin_outlined : Icons.push_pin,
            ),
            title: Text(note.pinned ? 'Unpin note' : 'Pin note'),
            onTap: () async {
              await ref
                  .read(noteRepositoryProvider)
                  .setPinned(note.id, !note.pinned);
              AppFeedback.tap();
            },
          ),
          ListTile(
            leading: const Icon(Icons.copy_all_outlined),
            title: const Text('Copy Markdown'),
            onTap: () => _copyMarkdown(context, note),
          ),
          ListTile(
            key: const ValueKey<String>('note-detail-duplicate'),
            leading: const Icon(Icons.content_copy_outlined),
            title: const Text('Duplicate'),
            onTap: () => _duplicate(context, ref, note),
          ),
          FutureBuilder<Event?>(
            future: linkedEvent,
            builder: (context, snap) {
              if (note.linkedEventId == null) {
                return const SizedBox.shrink();
              }
              if (!snap.hasData && !snap.hasError) {
                return const SizedBox.shrink();
              }
              final event = snap.data;
              if (event == null) {
                return const ListTile(
                  key: ValueKey<String>('note-detail-event-missing'),
                  enabled: false,
                  leading: Icon(Icons.link_off),
                  title: Text('Linked event not found'),
                );
              }
              if (event.deletedAt != null) {
                return const ListTile(
                  key: ValueKey<String>('note-detail-event-missing'),
                  enabled: false,
                  leading: Icon(Icons.link_off),
                  title: Text('Linked event not found'),
                );
              }
              return ListTile(
                key: const ValueKey<String>('note-detail-event'),
                leading: const Icon(Icons.event_outlined),
                title: Text(
                  event.title.trim().isEmpty ? '(no title)' : event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: const Text('Linked event'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openQuickAddDetailContext(
                  context,
                  kind: QuickAddKind.event,
                  entityId: event.id,
                ),
              );
            },
          ),
          ListTile(
            key: const ValueKey<String>('note-detail-delete'),
            leading: Icon(Icons.delete_outline, color: scheme.error),
            title: Text('Delete', style: TextStyle(color: scheme.error)),
            onTap: () => _delete(context, ref, note),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _toggleTask(WidgetRef ref, Note note, int blockIndex) async {
    final lines = (note.body ?? '').split('\n');
    var seen = -1;
    for (var i = 0; i < lines.length; i++) {
      final match = RegExp(r'^(\s*-\s*\[)( |x|X)(\])').firstMatch(lines[i]);
      if (match == null) continue;
      seen++;
      if (seen != blockIndex) continue;
      final checked = match.group(2)!.toLowerCase() == 'x';
      lines[i] = lines[i].replaceFirst(
        match.group(0)!,
        '${match.group(1)}${checked ? ' ' : 'x'}${match.group(3)}',
      );
      await ref
          .read(noteRepositoryProvider)
          .updateNote(note.id, body: () => lines.join('\n'));
      return;
    }
  }

  Future<void> _copyMarkdown(BuildContext context, Note note) async {
    final markdown = noteToMarkdown(title: note.title, body: note.body);
    try {
      await Clipboard.setData(ClipboardData(text: markdown));
      if (context.mounted) {
        showAppSnackBar(context, 'Markdown copied to clipboard');
      }
    } catch (_) {
      if (context.mounted) {
        showErrorSnackBar(context, 'Could not copy Markdown');
      }
    }
  }

  Future<void> _duplicate(
    BuildContext context,
    WidgetRef ref,
    Note note,
  ) async {
    try {
      final newId = await ref
          .read(noteRepositoryProvider)
          .duplicateNote(note.id);
      if (!context.mounted) return;
      showAppSnackBar(context, 'Note duplicated');
      openQuickAddNoteEditContext(context, noteId: newId);
    } catch (_) {
      if (context.mounted) {
        showErrorSnackBar(context, 'Could not duplicate note');
      }
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Note note) async {
    final pending = ref.read(pendingOperationsProvider);
    final opId = await pending.scheduleNoteTrash(note.id);
    AppFeedback.warning();
    onClose();
    if (!context.mounted) return;
    showUndoSnackBar(
      context,
      'Note trashed',
      onUndo: () => pending.cancel(opId),
    );
  }
}
