part of '../note_repository.dart';

mixin _NoteAttachmentOps on _NoteRepositoryBase {
  Future<String> createNote({
    required String title,
    String? body,
    String? folderId,
    String? linkedEventId,
  });

  /// Copies [sourcePath] into the attachment store and records one row owned
  /// by [ownerId]. [destinationDir] lets callers that cannot hand a `Directory`
  /// to the constructor (the UI, on native platforms) supply the store path;
  /// the directory is created when missing.
  Future<String?> addAttachment({
    required String ownerId,
    required String sourcePath,
    String? mime,
    String? destinationDir,
  }) async {
    Directory? dir = destinationDir != null
        ? Directory(destinationDir)
        : _attachmentDir;
    if (dir == null) return null;
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
    } catch (_) {
      return null;
    }
    final src = File(sourcePath);
    if (!await src.exists()) return null;
    var bytes = await src.readAsBytes();
    var ext = sourcePath.contains('.')
        ? sourcePath.split('.').last.toLowerCase()
        : 'bin';
    // Compress large images: max 1600 px on the long edge, JPG quality 80
    // (PNG when the image has alpha; the pinned image pkg has no WebP
    // encoder). Small non-image files are stored as-is.
    final compressed = _compressImage(bytes);
    if (compressed != null) {
      bytes = compressed.bytes;
      ext = compressed.ext;
      mime = compressed.mime;
    }
    var hash = 0;
    for (final b in bytes) {
      hash = ((hash * 31) + b) & 0x7fffffff;
    }
    final dest = File('${dir.path}/$hash.$ext');
    if (!await dest.exists()) {
      await dest.writeAsBytes(bytes, flush: true);
    }
    final id = newId();
    await _db
        .into(_db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: id,
            ownerType: 'note',
            ownerId: ownerId,
            path: dest.path,
            mime: Value(mime),
            size: Value(bytes.length),
            hash: Value(hash.toString()),
            createdAt: nowMs(),
          ),
        );
    return id;
  }

  /// Rows attached to [ownerId], newest first.
  Future<List<Attachment>> attachmentsFor(String ownerId) {
    return (_db.select(_db.attachments)
          ..where((t) => t.ownerType.equals('note') & t.ownerId.equals(ownerId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  /// Reactive variant of [attachmentsFor] for the editor attachment section.
  Stream<List<Attachment>> watchAttachments(String ownerId) {
    return (_db.select(_db.attachments)
          ..where((t) => t.ownerType.equals('note') & t.ownerId.equals(ownerId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch();
  }

  /// Reads one attachment's bytes for an inline image preview. Returns null
  /// when the row is gone or the backing file cannot be read.
  Future<Uint8List?> readAttachmentBytes(String id) async {
    final query = _db.select(_db.attachments)..where((t) => t.id.equals(id));
    final rows = await query.get();
    if (rows.isEmpty) return null;
    try {
      return await File(rows.first.path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Deletes one row. Files are hash-addressed and may be shared, so the
  /// backing file is removed only when no other row points at the same path.
  /// Returns the number of files physically removed (0 or 1).
  Future<int> deleteAttachment(String id) async {
    final query = _db.select(_db.attachments)..where((t) => t.id.equals(id));
    final rows = await query.get();
    if (rows.isEmpty) return 0;
    final row = rows.first;
    await (_db.delete(_db.attachments)..where((t) => t.id.equals(id))).go();
    final inUse = _db.select(_db.attachments)
      ..where((t) => t.path.equals(row.path));
    final stillUsed = await inUse.get();
    if (stillUsed.isNotEmpty) return 0;
    try {
      await File(row.path).delete();
      return 1;
    } catch (_) {
      return 0;
    }
  }

  /// Imports a .md or .txt file as a note. The file name (without
  /// extension) becomes the title; the whole content becomes the body.
  Future<String> importMarkdownFile(String path, {String? folderId}) async {
    final file = File(path);
    final body = await file.readAsString();
    final base = path.split(Platform.pathSeparator).last;
    final title = base.contains('.')
        ? base.substring(0, base.lastIndexOf('.'))
        : base;
    return createNote(title: title, body: body, folderId: folderId);
  }

  /// Number of attachment rows whose note no longer exists. Used to confirm
  /// cleanup with the user before deleting anything.
  Future<int> orphanAttachmentCount() async {
    final ownerIds = <String>{};
    for (final n in await _db.select(_db.notes).get()) {
      ownerIds.add(n.id);
    }
    var count = 0;
    for (final a in await _db.select(_db.attachments).get()) {
      if (!ownerIds.contains(a.ownerId)) count++;
    }
    return count;
  }

  /// Removes attachment rows orphaned by a deleted note and their files.
  /// Returns the number of rows removed.
  Future<int> deleteOrphanAttachments() async {
    final all = await _db.select(_db.attachments).get();
    final ownerIds = <String>{};
    for (final n in await _db.select(_db.notes).get()) {
      ownerIds.add(n.id);
    }
    var removed = 0;
    for (final a in all) {
      if (!ownerIds.contains(a.ownerId)) {
        await (_db.delete(
          _db.attachments,
        )..where((t) => t.id.equals(a.id))).go();
        try {
          await File(a.path).delete();
        } catch (_) {}
        removed++;
      }
    }
    return removed;
  }
}

class _Compressed {
  const _Compressed(this.bytes, this.ext, this.mime);
  final Uint8List bytes;
  final String ext;
  final String mime;
}

/// Resizes to max 1600 px on the long edge and re-encodes: JPG quality 80
/// for opaque images, PNG for images with alpha. Returns null when [bytes]
/// do not decode as an image (caller stores the original file).
_Compressed? _compressImage(Uint8List bytes) {
  const maxEdge = 1600;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;
  var image = decoded;
  final longEdge = image.width > image.height ? image.width : image.height;
  if (longEdge > maxEdge) {
    if (image.width >= image.height) {
      image = img.copyResize(image, width: maxEdge);
    } else {
      image = img.copyResize(image, height: maxEdge);
    }
  } else if (bytes.length < 200 * 1024) {
    // Small enough already: skip re-encoding to avoid quality loss.
    return null;
  }
  if (image.hasAlpha) {
    return _Compressed(img.encodePng(image), 'png', 'image/png');
  }
  return _Compressed(img.encodeJpg(image, quality: 80), 'jpg', 'image/jpeg');
}
