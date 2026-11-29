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
    // The 31-bit polynomial hash can collide. Never reuse a hash-named file
    // unless its bytes match; fall back to a numbered name on collision.
    final stem = hash.toString();
    var dest = File('${dir.path}/$stem.$ext');
    var suffix = 0;
    while (await dest.exists()) {
      try {
        if (_sameBytes(await dest.readAsBytes(), bytes)) break;
      } catch (_) {
        // Unreadable file counts as occupied; use the next name.
      }
      suffix++;
      dest = File('${dir.path}/${stem}_$suffix.$ext');
    }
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

  /// Reads one attachment's bytes for an inline image preview. Rows whose
  /// path escapes the attachment store are ignored, so a restored/crafted row
  /// cannot expose an unrelated local file.
  Future<Uint8List?> readAttachmentBytes(String id, {String? storeDir}) async {
    final query = _db.select(_db.attachments)..where((t) => t.id.equals(id));
    final rows = await query.get();
    if (rows.isEmpty) return null;
    final file = await _containedAttachmentFile(storeDir, rows.first.path);
    if (file == null) return null;
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Deletes one row. Files are hash-addressed and may be shared, so the
  /// backing file is removed only when no other row points at the same path
  /// and the path resolves inside the attachment store. The file is removed
  /// before the row so a failed delete leaves the file discoverable.
  /// Returns the number of files physically removed (0 or 1).
  ///
  /// Concurrency limit: the reference check and row deletion are not
  /// serialized against another repository instance writing to the same
  /// store; the transaction only makes the row deletion atomic. Because file
  /// names are content-derived, a concurrent writer targeting the same path
  /// writes the same bytes.
  Future<int> deleteAttachment(String id, {String? storeDir}) async {
    final query = _db.select(_db.attachments)..where((t) => t.id.equals(id));
    final rows = await query.get();
    if (rows.isEmpty) return 0;
    final row = rows.first;

    final refs = _db.select(_db.attachments)
      ..where((t) => t.path.equals(row.path));
    if ((await refs.get()).any((r) => r.id != id)) {
      // Shared file: drop this row only, the file stays for the other rows.
      await (_db.delete(_db.attachments)..where((t) => t.id.equals(id))).go();
      return 0;
    }

    final file = await _containedAttachmentFile(storeDir, row.path);
    if (file != null) {
      try {
        await file.delete();
      } on FileSystemException {
        // Keep the row: the file remains discoverable for a later retry.
        return 0;
      }
    }
    // A path outside the store is not ours to delete; drop the row only.
    await (_db.delete(_db.attachments)..where((t) => t.id.equals(id))).go();
    return file != null ? 1 : 0;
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

  /// Number of note-owned attachment rows whose note no longer exists.
  /// Rows for other owner types are never considered or touched.
  Future<int> orphanAttachmentCount() async {
    final live = <String>{
      for (final n in await _db.select(_db.notes).get()) n.id,
    };
    var count = 0;
    for (final a in await _db.select(_db.attachments).get()) {
      if (a.ownerType == 'note' && !live.contains(a.ownerId)) count++;
    }
    return count;
  }

  /// Removes note-owned attachment rows orphaned by a deleted note and their
  /// files. A file is deleted at most once and only when no surviving row of
  /// any owner type references its path and the path is inside the store.
  /// Returns the number of rows removed.
  ///
  /// Concurrency limit: like [deleteAttachment], the reference check is not
  /// serialized against writes from another repository instance; the
  /// transaction only makes the row deletions atomic.
  Future<int> deleteOrphanAttachments({String? storeDir}) async {
    final all = await _db.select(_db.attachments).get();
    final live = <String>{
      for (final n in await _db.select(_db.notes).get()) n.id,
    };
    final orphans = all
        .where((a) => a.ownerType == 'note' && !live.contains(a.ownerId))
        .toList();
    if (orphans.isEmpty) return 0;

    final orphanIds = <String>{for (final a in orphans) a.id};
    final survivingPaths = <String>{
      for (final a in all)
        if (!orphanIds.contains(a.id)) a.path,
    };
    final deletable = <String>{};
    final handledPaths = <String>{};
    for (final a in orphans) {
      if (survivingPaths.contains(a.path) || !handledPaths.add(a.path)) {
        // Shared with a surviving row, or the same path as an earlier orphan:
        // remove the row, delete the file once at most.
        deletable.add(a.id);
        continue;
      }
      final file = await _containedAttachmentFile(storeDir, a.path);
      if (file == null) {
        // Crafted/legacy path outside the store: drop the row, keep the file.
        deletable.add(a.id);
        continue;
      }
      try {
        await file.delete();
        deletable.add(a.id);
      } on FileSystemException {
        // Keep the row so the file stays discoverable for a later cleanup.
      }
    }
    if (deletable.isEmpty) return 0;
    await _db.transaction(() async {
      for (final id in deletable) {
        await (_db.delete(_db.attachments)..where((t) => t.id.equals(id))).go();
      }
    });
    return deletable.length;
  }

  /// Resolves [path] and returns a handle only when it is a direct child of
  /// the configured attachment store. Both the store and the file are
  /// resolved before comparison so symlinks cannot escape the directory.
  /// Returns null when no store is configured (fail closed).
  Future<File?> _containedAttachmentFile(String? storeDir, String path) async {
    final roots = <FileSystemEntity>[];
    final configured = _attachmentDir;
    if (configured != null) roots.add(configured);
    if (storeDir != null && storeDir.isNotEmpty) roots.add(Directory(storeDir));
    if (roots.isEmpty || path.isEmpty) return null;
    final fileSegments = await _resolvedSegments(File(path));
    if (fileSegments == null) return null;
    for (final root in roots) {
      final rootSegments = await _resolvedSegments(root);
      if (rootSegments == null) continue;
      if (_isDirectChild(rootSegments, fileSegments)) return File(path);
    }
    return null;
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Normalizes `.` and `..` and treats both separator styles alike.
List<String> _pathSegments(String path) {
  final out = <String>[];
  for (final part in path.split(RegExp(r'[\\/]'))) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(part);
  }
  return out;
}

Future<List<String>?> _resolvedSegments(FileSystemEntity entity) async {
  try {
    return _pathSegments(await entity.resolveSymbolicLinks());
  } on FileSystemException {
    // A broken or unreadable symlink can throw during resolution; failing
    // closed prevents path-shape normalization from treating an escaped target
    // as inside the store. Missing plain files keep the path-shape fallback so
    // orphaned rows can still be cleaned up.
    try {
      if (await FileSystemEntity.isLink(entity.path)) return null;
    } catch (_) {
      return null;
    }
    return _pathSegments(entity.absolute.path);
  }
}

bool _isDirectChild(List<String> root, List<String> file) {
  if (file.length != root.length + 1) return false;
  for (var i = 0; i < root.length; i++) {
    if (root[i] != file[i]) return false;
  }
  return true;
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
