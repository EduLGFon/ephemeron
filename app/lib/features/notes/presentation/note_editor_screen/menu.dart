part of '../note_editor_screen.dart';

// App bar menu actions (pin, duplicate, move, Markdown copy/export, delete
// with undo) and the folder picker dialog, mixed into the editor state so the
// methods keep plain `mounted`, `setState` and `ref` access.

mixin _EditorMenuOps on ConsumerState<NoteEditorScreen> {
  bool _moveConfirmed = false;

  /// Live controller text: Markdown actions must not copy a stale, debounced
  /// database snapshot while the user is still typing.
  String get editorTitle;
  String get editorBody;

  Future<void> _menu(String action, Note note) async {
    final repo = ref.read(noteRepositoryProvider);
    switch (action) {
      case 'pin':
        await repo.setPinned(note.id, !note.pinned);
        if (mounted) setState(() {});
      case 'duplicate':
        final id = await repo.duplicateNote(note.id);
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => NoteEditorScreen(noteId: id),
            ),
          );
        }
      case 'move':
        final folderId = await _pickFolder();
        if (folderId != null || _moveConfirmed) {
          await repo.updateNote(note.id, folderId: () => folderId);
        }
      case 'copy_markdown':
        await _copyMarkdown();
      case 'export_md':
        await _exportMarkdown();
      case 'delete':
        final pending = ref.read(pendingOperationsProvider);
        final opId = await pending.scheduleNoteTrash(note.id);
        if (mounted) {
          Navigator.of(context).pop();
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

  Future<void> _copyMarkdown() async {
    final markdown = noteToMarkdown(title: editorTitle, body: editorBody);
    try {
      await Clipboard.setData(ClipboardData(text: markdown));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Markdown copied to clipboard')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not copy Markdown: $e')));
      }
    }
  }

  Future<void> _exportMarkdown() async {
    // File export is native-only; the menu item is hidden on web.
    if (kIsWeb) return;
    try {
      final bytes = utf8.encode(
        noteToMarkdown(title: editorTitle, body: editorBody),
      );
      final uri = await FilePicker.saveFile(
        fileName: markdownFileName(editorTitle),
        bytes: bytes,
        mimeType: 'text/markdown',
        dialogTitle: 'Export note as Markdown',
      );
      if (uri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported ${uri.pathSegments.lastOrNull ?? uri}'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  Future<String?> _pickFolder() async {
    final folders = await ref.read(noteRepositoryProvider).childFolders(null);
    if (!mounted) return null;
    _moveConfirmed = false;
    return showDialog<String?>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Move to folder'),
        children: [
          SimpleDialogOption(
            onPressed: () {
              _moveConfirmed = true;
              Navigator.of(ctx).pop(null);
            },
            child: const Text('(no folder)'),
          ),
          for (final f in folders)
            SimpleDialogOption(
              onPressed: () {
                _moveConfirmed = true;
                Navigator.of(ctx).pop(f.id);
              },
              child: Text(f.name),
            ),
        ],
      ),
    );
  }
}
