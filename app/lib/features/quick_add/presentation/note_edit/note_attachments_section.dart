import 'package:drift/drift.dart' hide Column;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/sync/application/sync_providers/sync_parity_strings.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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

class NoteAttachmentsSection extends ConsumerWidget {
  const NoteAttachmentsSection({
    super.key,
    required this.noteId,
    this.onPickAttachment,
  });

  final String? noteId;
  final VoidCallback? onPickAttachment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = noteId;
    if (id == null) return const SizedBox.shrink();
    final items =
        ref.watch(noteAttachmentsProvider(id)).value ?? const <Attachment>[];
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
              const Spacer(),
              if (!kIsWeb)
                IconButton(
                  key: const Key('fab-note-attach'),
                  icon: const Icon(Icons.add),
                  tooltip: 'Attach',
                  onPressed: onPickAttachment,
                ),
            ],
          ),
          if (items.isNotEmpty) ...[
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
                    _AttachmentSyncLabel(noteId: id, attachmentId: items[i].id),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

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

/// Shared picker helper used by the FAB note pane.
Future<void> pickNoteAttachment(
  WidgetRef ref,
  BuildContext context,
  String noteId, {
  required bool imageOnly,
}) async {
  if (kIsWeb) return;
  try {
    final picked = await FilePicker.pickFiles(
      type: imageOnly ? FileType.image : FileType.any,
    );
    if (picked.isEmpty) return;
    final file = picked.first;
    final path = file.path;
    if (path == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read the selected file.')),
        );
      }
      return;
    }
    final store = await ref.read(attachmentStoreProvider.future);
    final id = await ref
        .read(noteRepositoryProvider)
        .addAttachment(
          ownerId: noteId,
          sourcePath: path,
          mime: _mimeFor(file.extension),
          destinationDir: store,
        );
    if (id == null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not attach ${file.name}.')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Attach failed: $e')));
    }
  }
}

Future<void> chooseNoteAttachment(
  WidgetRef ref,
  BuildContext context,
  String noteId,
) async {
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
  if (choice == null || !context.mounted) return;
  await pickNoteAttachment(ref, context, noteId, imageOnly: choice == 'image');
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
