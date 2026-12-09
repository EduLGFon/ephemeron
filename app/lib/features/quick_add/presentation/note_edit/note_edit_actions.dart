import 'dart:convert';

import 'package:ephemeron/features/notes/application/note_markdown.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/sync/application/pending_operations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class NoteEditActions extends ConsumerWidget {
  const NoteEditActions({
    super.key,
    required this.noteId,
    required this.onDuplicate,
  });

  final String? noteId;
  final void Function(String newId) onDuplicate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = noteId;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        OutlinedButton.icon(
          key: const Key('fab-note-meeting-template'),
          onPressed: () => _applyMeetingTemplate(ref),
          icon: const Icon(Icons.groups_outlined),
          label: const Text('Meeting template'),
        ),
        OutlinedButton.icon(
          key: const Key('fab-note-copy-md'),
          onPressed: () => _copyMarkdown(context, ref),
          icon: const Icon(Icons.copy_all_outlined),
          label: const Text('Copy MD'),
        ),
        if (!kIsWeb)
          OutlinedButton.icon(
            key: const Key('fab-note-export-md'),
            onPressed: () => _exportMarkdown(context, ref),
            icon: const Icon(Icons.ios_share_outlined),
            label: const Text('Export MD'),
          ),
        if (id != null) ...[
          OutlinedButton.icon(
            key: const Key('fab-note-duplicate'),
            onPressed: () => _duplicate(context, ref, id),
            icon: const Icon(Icons.content_copy_outlined),
            label: const Text('Duplicate'),
          ),
          TextButton.icon(
            key: const Key('fab-note-delete'),
            onPressed: () => _delete(context, ref, id),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete'),
          ),
        ],
      ],
    );
  }

  void _applyMeetingTemplate(WidgetRef ref) {
    const template = '## Attendees\n\n- \n\n## Agenda\n\n- \n\n## Notes\n\n';
    final ctrl = ref.read(quickAddControllerProvider.notifier);
    ctrl.updateDraft((d) {
      final note = d as NoteDraft;
      final body = note.body.trim().isEmpty ? template : note.body;
      final title = note.title.trim().isEmpty ? 'Meeting notes' : note.title;
      return note.copyWith(title: title, body: body);
    });
    ctrl.setPlainTitle(ref.read(quickAddControllerProvider).draft.title);
  }

  Future<void> _copyMarkdown(BuildContext context, WidgetRef ref) async {
    final draft = ref.read(quickAddControllerProvider).draft;
    if (draft is! NoteDraft) return;
    final markdown = noteToMarkdown(title: draft.title, body: draft.body);
    try {
      await Clipboard.setData(ClipboardData(text: markdown));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Markdown copied to clipboard')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not copy Markdown: $e')));
      }
    }
  }

  Future<void> _exportMarkdown(BuildContext context, WidgetRef ref) async {
    if (kIsWeb) return;
    final draft = ref.read(quickAddControllerProvider).draft;
    if (draft is! NoteDraft) return;
    try {
      final bytes = utf8.encode(
        noteToMarkdown(title: draft.title, body: draft.body),
      );
      final uri = await FilePicker.saveFile(
        fileName: markdownFileName(draft.title),
        bytes: bytes,
        mimeType: 'text/markdown',
        dialogTitle: 'Export note as Markdown',
      );
      if (uri != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported ${uri.pathSegments.lastOrNull ?? uri}'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  Future<void> _duplicate(
    BuildContext context,
    WidgetRef ref,
    String id,
  ) async {
    final newId = await ref.read(noteRepositoryProvider).duplicateNote(id);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Note duplicated')));
    }
    onDuplicate(newId);
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, String id) async {
    final pending = ref.read(pendingOperationsProvider);
    final opId = await pending.scheduleNoteTrash(id);
    ref.read(quickAddControllerProvider.notifier).clear();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Note trashed'),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => pending.cancel(opId),
          ),
        ),
      );
    }
  }
}
