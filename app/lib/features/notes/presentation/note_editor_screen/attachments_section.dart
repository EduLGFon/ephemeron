part of '../note_editor_screen.dart';

// Note attachments: native file picking, a horizontal strip of image
// thumbnails and file rows, a preview dialog and confirmed removal.
// All file I/O lives in the repository; the UI only hands it a store path.
// Full local paths are never shown or copied.

mixin _EditorAttachmentOps on ConsumerState<NoteEditorScreen> {
  Future<void> _chooseAttachment() async {
    if (kIsWeb) return;
    final choice = await showDialog<String?>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Attach to note'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('image'),
            child: const Text('Image'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('file'),
            child: const Text('Other file'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await _pickAttachment(imageOnly: choice == 'image');
  }

  Future<void> _pickAttachment({required bool imageOnly}) async {
    if (kIsWeb) return;
    try {
      final picked = await FilePicker.pickFiles(
        type: imageOnly ? FileType.image : FileType.any,
      );
      if (picked.isEmpty) return;
      final file = picked.first;
      final path = file.path;
      if (path == null) {
        _attachMessage('Could not read the selected file.');
        return;
      }
      final store = await ref.read(attachmentStoreProvider.future);
      final id = await ref
          .read(noteRepositoryProvider)
          .addAttachment(
            ownerId: widget.noteId,
            sourcePath: path,
            mime: _mimeFor(file.extension),
            destinationDir: store,
          );
      if (id == null && mounted) {
        _attachMessage('Could not attach ${file.name}.');
      }
    } catch (e) {
      if (mounted) _attachMessage('Attach failed: $e');
    }
  }

  void _attachMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

String? _mimeFor(String? ext) {
  if (ext == null) return null;
  switch (ext.toLowerCase()) {
    case 'png':
      return 'image/png';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'pdf':
      return 'application/pdf';
    case 'txt':
    case 'md':
      return 'text/plain';
    default:
      return 'application/octet-stream';
  }
}

String _attachmentName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.isEmpty ? 'attachment' : parts.last;
}

String _formatSize(int? size) {
  final bytes = size ?? 0;
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _AttachmentsSection extends ConsumerWidget {
  const _AttachmentsSection({required this.noteId});

  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items =
        ref.watch(noteAttachmentsProvider(noteId)).value ??
        const <Attachment>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.attach_file, size: 16),
              const SizedBox(width: 6),
              Text('Attachments (${items.length})'),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 78,
            child: ListView.separated(
              key: const Key('note-attachments'),
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _AttachmentTile(
                    key: ValueKey(items[i].id),
                    attachment: items[i],
                  ),
                  const SizedBox(height: 2),
                  _AttachmentSyncLabel(
                    noteId: noteId,
                    attachmentId: items[i].id,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Read-only sync label derived from the existing remote mapping and outbox
/// rows. Errors take precedence over an older successful upload mapping.
class _AttachmentSyncLabel extends ConsumerWidget {
  const _AttachmentSyncLabel({
    required this.noteId,
    required this.attachmentId,
  });

  final String noteId;
  final String attachmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref
        .watch(
          _attachmentSyncStateProvider((
            noteId: noteId,
            attachmentId: attachmentId,
          )),
        )
        .state;
    final strings = SyncParityStrings.of(context);
    final label = switch (state) {
      _AttachmentSyncState.localOnly => strings.syncParityAttachmentLocal,
      _AttachmentSyncState.google => strings.syncParityAttachmentCloud(
        strings.syncParityProviderGoogle,
      ),
      _AttachmentSyncState.microsoft => strings.syncParityAttachmentCloud(
        strings.syncParityProviderMicrosoft,
      ),
      _AttachmentSyncState.oneNote => strings.syncParityAttachmentCloud(
        strings.syncParityProviderOneNote,
      ),
      _AttachmentSyncState.error => strings.syncParityAttachmentSyncError,
      _AttachmentSyncState.unknown => strings.syncParityAttachmentSyncUnknown,
    };
    return Text(
      label,
      key: ValueKey('attachment-sync-$attachmentId'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

class _AttachmentTile extends ConsumerStatefulWidget {
  const _AttachmentTile({super.key, required this.attachment});

  final Attachment attachment;

  @override
  ConsumerState<_AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends ConsumerState<_AttachmentTile> {
  late final Future<Uint8List?> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _loadBytes();
  }

  Future<Uint8List?> _loadBytes() async {
    if (kIsWeb || !(widget.attachment.mime ?? '').startsWith('image/')) {
      return null;
    }
    final store = await ref.read(attachmentStoreProvider.future);
    return ref
        .read(noteRepositoryProvider)
        .readAttachmentBytes(widget.attachment.id, storeDir: store);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    final isImage = (a.mime ?? '').startsWith('image/');
    final tile = isImage ? _imageTile(context) : _fileTile(context);
    return Stack(
      children: [
        tile,
        Positioned(
          right: 0,
          top: 0,
          child: SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              key: ValueKey('remove-${a.id}'),
              icon: const Icon(Icons.close, size: 18),
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              tooltip: 'Remove attachment',
              onPressed: () => _confirmRemove(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _imageTile(BuildContext context) {
    return InkWell(
      key: ValueKey('attachment-${widget.attachment.id}'),
      onTap: () => _preview(context),
      child: Container(
        width: 56,
        height: 56,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (ctx, snap) => snap.data == null
              ? const Icon(Icons.image_outlined, size: 24)
              : Image.memory(
                  snap.data!,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                ),
        ),
      ),
    );
  }

  Widget _fileTile(BuildContext context) {
    final a = widget.attachment;
    return InkWell(
      key: ValueKey('attachment-${a.id}'),
      onTap: () => _showDetails(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.insert_drive_file_outlined, size: 16),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    _attachmentName(a.path),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Text(
              _formatSize(a.size),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  void _preview(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_attachmentName(widget.attachment.path)),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 320,
                  maxHeight: 320,
                ),
                child: FutureBuilder<Uint8List?>(
                  future: _bytes,
                  builder: (_, snap) => snap.data == null
                      ? const Icon(Icons.image_outlined, size: 48)
                      : Image.memory(snap.data!),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    final a = widget.attachment;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_attachmentName(a.path)),
        content: Text('Size: ${_formatSize(a.size)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final a = widget.attachment;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove attachment?'),
        content: const Text('This removes the attachment from this note.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final store = await ref.read(attachmentStoreProvider.future);
      await ref
          .read(noteRepositoryProvider)
          .deleteAttachment(a.id, storeDir: store);
      ref.invalidate(noteAttachmentsProvider(a.ownerId));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not remove attachment: $e')),
        );
      }
    }
  }
}
