import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';

import '../microsoft_graph_client.dart';

/// FNV-1a 64-bit digest in lowercase hex.
///
/// Non-cryptographic: an integrity/dedupe signal for stored resource bytes,
/// not a security hash. It is stable across platforms and has no dependency.
String fnv1a64Hex(List<int> bytes) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  const mask = 0xffffffffffffffff;
  for (final byte in bytes) {
    hash = ((hash ^ (byte & 0xff)) * prime) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Typed failure for a resource that exceeds the per-resource size cap (D5).
class OneNoteResourceSizeExceededException extends MicrosoftGraphException {
  OneNoteResourceSizeExceededException(String message) : super(413, message);
}

/// Typed failure for a page whose accumulated resource bytes exceed the
/// per-page total guard (D5).
class OneNoteResourcePageCapExceededException extends MicrosoftGraphException {
  OneNoteResourcePageCapExceededException(String message) : super(413, message);
}

/// Typed failure when no known OneNote page row exists for an account.
///
/// A placeholder page with unknown notebook/section/note identity is never
/// created: the page module owns page creation.
class OneNotePageMissingException extends MicrosoftGraphException {
  OneNotePageMissingException(String message) : super(404, message);
}

/// Typed failure when a successful multipart response lacks a real remote
/// identity for every uploaded resource.
class OneNoteResourceUploadResponseException extends MicrosoftGraphException {
  OneNoteResourceUploadResponseException(String message) : super(502, message);
}

/// Syncs OneNote page resources (images, attachments, audio, embedded files).
///
/// Binaries are fetched and uploaded with the Graph client's byte APIs, stored
/// in the existing `Attachments` file store, and mapped in `OneNoteResources`.
/// Ink regions and onenote-raw fences are protected from any mutation; the
/// user's editable `Notes.body` is never rewritten.
class OneNoteResourcesModule {
  OneNoteResourcesModule(
    this.db,
    this.client,
    this.account, [
    dynamic attachmentDir,
  ]) {
    if (attachmentDir is Directory) {
      _attachmentDir = attachmentDir;
    } else if (attachmentDir is String) {
      _attachmentDir = Directory(attachmentDir);
    } else {
      _attachmentDir = null;
    }
  }

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;
  Directory? _attachmentDir;

  static const int maxResourceBytes = 10 * 1024 * 1024;
  static const int maxPageResourceBytes = 50 * 1024 * 1024;

  Directory _resolveDir({
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) {
    Directory? resolved;
    if (storeDir is Directory) resolved = storeDir;
    if (resolved == null && storeDir is String) resolved = Directory(storeDir);
    resolved ??= attachmentDir ?? destinationDir ?? _attachmentDir;
    if (resolved == null) {
      final path = storeDirPath ?? attachmentDirPath ?? destinationDirPath;
      if (path != null) resolved = Directory(path);
    }
    resolved ??= Directory(
      '${Directory.systemTemp.path}/ephemeron_onenote_resources',
    );
    return resolved;
  }

  // --- Public API ---

  Future<int> pullForPage(
    String pageId, {
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) {
    return _pullForPage(
      pageId,
      dir: _resolveDir(
        storeDir: storeDir,
        storeDirPath: storeDirPath,
        attachmentDir: attachmentDir,
        attachmentDirPath: attachmentDirPath,
        destinationDir: destinationDir,
        destinationDirPath: destinationDirPath,
      ),
    );
  }

  Future<int> pushForPage(
    String pageId, {
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) {
    // Directory arguments are accepted for API compatibility: uploads carry
    // bytes in the multipart request and never write local files.
    return _pushForPage(pageId);
  }

  /// Rewrites only the stored [OneNotePage.remoteHtml] for display.
  /// The editable note body is deliberately left alone.
  Future<String> rewriteLinks(
    String pageId, {
    bool toRemote = true,
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) {
    return _rewriteLinks(pageId, toRemote: toRemote);
  }

  Future<void> pullPageResources(String pageId) async {
    throw UnimplementedError(
      'OneNoteResourcesModule.pullPageResources: not implemented',
    );
  }

  Future<void> pushPageResources(String pageId) async {
    throw UnimplementedError(
      'OneNoteResourcesModule.pushPageResources: not implemented',
    );
  }

  // --- Page lookup ---

  Future<OneNotePage> _requirePage(String pageId) async {
    final rows =
        await (db.select(db.oneNotePages)..where(
              (t) =>
                  t.account.equals(account) &
                  (t.id.equals(pageId) | t.remoteId.equals(pageId)),
            ))
            .get();
    OneNotePage? page;
    for (final row in rows) {
      if (row.remoteId == pageId) {
        page = row;
        break;
      }
    }
    page ??= rows.isEmpty ? null : rows.first;
    if (page == null) {
      throw OneNotePageMissingException(
        'no OneNote page row for account $account and id $pageId',
      );
    }
    if (page.remoteId.isEmpty) {
      throw OneNotePageMissingException(
        'OneNote page ${page.id} has no remote identity',
      );
    }
    return page;
  }

  String _remotePageId(OneNotePage page) => page.remoteId;

  // --- Pull ---

  Future<int> _pullForPage(String pageId, {required Directory dir}) async {
    final page = await _requirePage(pageId);
    final html = await _fetchPageHtml(page);

    // Protected regions never contain downloadable resource references.
    final stash = <String>[];
    final scanned = _protect(html, stash);
    final refs = _extractResources(scanned).where((r) => !r.isLocal).toList();
    if (refs.isEmpty) {
      await _savePageHtml(page, html);
      return 0;
    }

    final downloads = <_DownloadPlan>[];
    final missing = <_MissingPlan>[];
    for (final ref in refs) {
      final existing = await _resourceFor(page.id, ref.id);
      final etag = await _metadataEtag(ref.id);

      // Unchanged remote resource with a healthy local binary: no download.
      if (existing != null &&
          etag != null &&
          existing.etag == etag &&
          await _hasBinary(existing.attachmentId)) {
        continue;
      }

      Uint8List bytes;
      try {
        // The metadata etag only decides whether to skip a healthy local
        // copy. A content request carrying If-None-Match for the *current*
        // etag gets a 304 from a spec-compliant server, which is not an
        // attachment download.
        bytes = await client.requestBytes(
          'GET',
          '/me/onenote/resources/${Uri.encodeComponent(ref.id)}/content',
        );
      } on MicrosoftGraphException catch (error) {
        // Only a genuinely absent binary is tolerable. Auth, throttling and
        // server failures propagate to the sync engine as typed failures.
        if (!_isMissing(error)) rethrow;
        missing.add(_MissingPlan(ref, existing, etag));
        continue;
      }

      downloads.add(
        _DownloadPlan(ref: ref, existing: existing, bytes: bytes, etag: etag),
      );
    }

    // Validate all size guards before any file or resource row is written.
    await _validateDownloads(page.id, downloads);

    final created = <_CreatedAttachment>[];
    final touched = <_TouchedResource>[];
    final markers = <String>[];
    final replaced = <String>[];
    try {
      for (final plan in missing) {
        if (plan.existing == null) {
          final id = await _upsertResource(
            pageId: page.id,
            remoteId: plan.ref.id,
            attachmentId: null,
            size: null,
            contentType: plan.ref.contentType,
            remoteUrl: plan.ref.url,
            etag: plan.etag,
            existing: null,
          );
          markers.add(id);
        }
      }

      for (final plan in downloads) {
        final attachmentId = newIdValue();
        final file = File('${dir.path}/$attachmentId.bin');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(plan.bytes, flush: true);
        created.add(_CreatedAttachment(attachmentId, file.path));

        await db
            .into(db.attachments)
            .insert(
              AttachmentsCompanion.insert(
                id: attachmentId,
                ownerType: 'onenote-resource',
                ownerId: page.id,
                path: file.path,
                mime: Value(plan.ref.contentType),
                size: Value(plan.bytes.length),
                // Non-cryptographic integrity/dedupe signal, not a secret.
                hash: Value(fnv1a64Hex(plan.bytes)),
                createdAt: nowMs(),
              ),
            );

        final id = await _upsertResource(
          pageId: page.id,
          remoteId: plan.ref.id,
          attachmentId: attachmentId,
          size: plan.bytes.length,
          contentType: plan.ref.contentType ?? plan.existing?.contentType,
          remoteUrl: plan.ref.url ?? plan.existing?.remoteUrl,
          etag: plan.etag ?? fnv1a64Hex(plan.bytes),
          existing: plan.existing,
        );
        touched.add(_TouchedResource(id, plan.existing));

        final previous = plan.existing?.attachmentId;
        if (previous != null && previous != attachmentId) {
          // Keep the old row and file intact until every write has committed:
          // rollback must be able to restore the previous attachment pointer.
          replaced.add(previous);
        }
      }

      await _savePageHtml(page, html);
    } catch (_) {
      await _rollback(touched, created, markers);
      rethrow;
    }
    for (final previous in replaced) {
      await _deleteAttachmentIfUnused(previous);
    }
    return downloads.length;
  }

  Future<void> _validateDownloads(
    String pageId,
    List<_DownloadPlan> downloads,
  ) async {
    final carried = await _pageResourceBytes(
      pageId,
      excludeRemoteIds: {
        for (final plan in downloads)
          if (plan.existing != null) plan.existing!.remoteId ?? plan.ref.id,
      },
    );
    var total = carried;
    for (final plan in downloads) {
      if (plan.bytes.length > maxResourceBytes) {
        throw OneNoteResourceSizeExceededException(
          'OneNote resource ${plan.ref.id} is ${plan.bytes.length} bytes, '
          'exceeds cap of $maxResourceBytes bytes',
        );
      }
      total += plan.bytes.length;
      if (total > maxPageResourceBytes) {
        throw OneNoteResourcePageCapExceededException(
          'page $pageId resources would be $total bytes, '
          'exceeds cap of $maxPageResourceBytes bytes',
        );
      }
    }
  }

  Future<String> _fetchPageHtml(OneNotePage page) async {
    final cached = page.remoteHtml;
    if (cached != null && cached.isNotEmpty) return cached;
    return client.requestText(
      'GET',
      '/me/onenote/pages/${Uri.encodeComponent(_remotePageId(page))}/content',
    );
  }

  Future<void> _savePageHtml(OneNotePage page, String html) async {
    if (html == (page.remoteHtml ?? '')) return;
    await (db.update(db.oneNotePages)..where((t) => t.id.equals(page.id)))
        .write(OneNotePagesCompanion(remoteHtml: Value(html)));
  }

  Future<String?> _metadataEtag(String remoteId) async {
    try {
      final data = await client.requestJson(
        'GET',
        '/me/onenote/resources/${Uri.encodeComponent(remoteId)}',
      );
      final value = data['@odata.etag'] ?? data['etag'] ?? data['eTag'];
      return value is String && value.isNotEmpty ? value : null;
    } on MicrosoftGraphException catch (error) {
      if (_isMissing(error)) return null;
      rethrow;
    }
  }

  static bool _isMissing(MicrosoftGraphException error) =>
      error.status == 404 || error.status == 410;

  Future<OneNoteResource?> _resourceFor(String pageId, String remoteId) =>
      (db.select(db.oneNoteResources)..where(
            (t) => t.pageId.equals(pageId) & t.remoteId.equals(remoteId),
          ))
          .getSingleOrNull();

  Future<bool> _hasBinary(String? attachmentId) async {
    if (attachmentId == null) return false;
    final attachment = await (db.select(
      db.attachments,
    )..where((t) => t.id.equals(attachmentId))).getSingleOrNull();
    return attachment != null && File(attachment.path).existsSync();
  }

  Future<int> _pageResourceBytes(
    String pageId, {
    Set<String> excludeRemoteIds = const <String>{},
  }) async {
    final rows = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.pageId.equals(pageId))).get();
    var total = 0;
    for (final row in rows) {
      if (row.remoteId != null && excludeRemoteIds.contains(row.remoteId!)) {
        continue;
      }
      total += row.size ?? 0;
    }
    return total;
  }

  Future<String> _upsertResource({
    required String pageId,
    required String remoteId,
    required String? attachmentId,
    required int? size,
    required String? contentType,
    required String? remoteUrl,
    required String? etag,
    required OneNoteResource? existing,
  }) async {
    if (existing == null) {
      final id = newIdValue();
      await db
          .into(db.oneNoteResources)
          .insert(
            OneNoteResourcesCompanion.insert(
              id: id,
              attachmentId: Value(attachmentId),
              pageId: pageId,
              remoteId: Value(remoteId),
              contentType: Value(contentType),
              size: Value(size),
              remoteUrl: Value(remoteUrl),
              etag: Value(etag),
            ),
          );
      return id;
    }
    await (db.update(
      db.oneNoteResources,
    )..where((t) => t.id.equals(existing.id))).write(
      OneNoteResourcesCompanion(
        attachmentId: Value(attachmentId),
        remoteId: Value(remoteId),
        contentType: Value(contentType),
        size: Value(size),
        remoteUrl: Value(remoteUrl),
        etag: Value(etag),
      ),
    );
    return existing.id;
  }

  Future<void> _deleteAttachmentIfUnused(String attachmentId) async {
    final users = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.attachmentId.equals(attachmentId))).get();
    if (users.isNotEmpty) return;
    final attachment = await (db.select(
      db.attachments,
    )..where((t) => t.id.equals(attachmentId))).getSingleOrNull();
    if (attachment == null) return;
    await (db.delete(
      db.attachments,
    )..where((t) => t.id.equals(attachmentId))).go();
    final file = File(attachment.path);
    if (file.existsSync()) {
      try {
        file.deleteSync();
      } on FileSystemException {
        // The row is gone; a lost temp file is not a sync error.
      }
    }
  }

  Future<void> _rollback(
    List<_TouchedResource> touched,
    List<_CreatedAttachment> created, [
    List<String> markers = const <String>[],
  ]) async {
    for (final entry in touched.reversed) {
      final previous = entry.previous;
      if (previous == null) {
        await (db.delete(
          db.oneNoteResources,
        )..where((t) => t.id.equals(entry.id))).go();
      } else {
        await (db.update(
          db.oneNoteResources,
        )..where((t) => t.id.equals(entry.id))).write(
          OneNoteResourcesCompanion(
            attachmentId: Value(previous.attachmentId),
            remoteId: Value(previous.remoteId),
            contentType: Value(previous.contentType),
            size: Value(previous.size),
            remoteUrl: Value(previous.remoteUrl),
            etag: Value(previous.etag),
          ),
        );
      }
    }
    // Missing-resource markers inserted by this pull are not part of any
    // touched row; remove them so a failed pull leaves no partial state.
    for (final id in markers.reversed) {
      await (db.delete(
        db.oneNoteResources,
      )..where((t) => t.id.equals(id))).go();
    }
    // Replaced attachment rows and files are only deleted after commit, so
    // the restored resource pointer above always resolves to a live binary.
    for (final item in created.reversed) {
      await (db.delete(
        db.attachments,
      )..where((t) => t.id.equals(item.id))).go();
      final file = File(item.path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } on FileSystemException {
          // Best-effort cleanup after a failed write.
        }
      }
    }
  }

  // --- Push ---

  Future<int> _pushForPage(String pageId) async {
    final page = await _requirePage(pageId);
    final note = page.noteId == null
        ? null
        : await (db.select(
            db.notes,
          )..where((t) => t.id.equals(page.noteId!))).getSingleOrNull();

    final body = note?.body;
    final sources = <String>[
      if (page.remoteHtml != null && page.remoteHtml!.isNotEmpty)
        page.remoteHtml!,
      if (body != null && body.isNotEmpty) body,
    ];
    final filenames = <String, String>{};
    final localIds = <String>{};
    for (final source in sources) {
      final stash = <String>[];
      final protected = _protect(source, stash);
      for (final ref in _extractResources(protected)) {
        if (!ref.isLocal) continue;
        localIds.add(ref.id);
        if (ref.filename != null) filenames[ref.id] = ref.filename!;
      }
    }
    if (localIds.isEmpty) return 0;

    // Preflight every attachment and both size caps before uploading.
    final uploads = <_UploadPlan>[];
    var projected = await _pageResourceBytes(page.id);
    for (final attachmentId in localIds) {
      final attachment = await (db.select(
        db.attachments,
      )..where((t) => t.id.equals(attachmentId))).getSingleOrNull();
      if (attachment == null) continue;
      final file = File(attachment.path);
      if (!file.existsSync()) continue;

      final existing =
          await (db.select(db.oneNoteResources)..where(
                (t) =>
                    t.pageId.equals(page.id) &
                    t.attachmentId.equals(attachmentId),
              ))
              .getSingleOrNull();
      // Already uploaded: its bytes are counted once by the page total.
      if (existing?.remoteId != null) continue;

      final bytes = await file.readAsBytes();
      if (bytes.length > maxResourceBytes) {
        throw OneNoteResourceSizeExceededException(
          'attachment $attachmentId is ${bytes.length} bytes, '
          'exceeds cap of $maxResourceBytes bytes',
        );
      }
      // A mapped row already accounts for its stored size. Count only the
      // growth, otherwise an unchanged attachment is charged twice.
      projected += bytes.length - (existing?.size ?? 0);
      if (projected > maxPageResourceBytes) {
        throw OneNoteResourcePageCapExceededException(
          'page ${page.id} resources would be $projected bytes, '
          'exceeds cap of $maxPageResourceBytes bytes',
        );
      }
      uploads.add(
        _UploadPlan(
          attachmentId: attachmentId,
          filename: filenames[attachmentId] ?? _baseName(attachment.path),
          contentType: attachment.mime,
          bytes: bytes,
          existing: existing,
        ),
      );
    }
    if (uploads.isEmpty) return 0;

    // Graph multipart: the page content part plus binary resource parts.
    // Ink and fences are carried verbatim in the presentation part; no local
    // user-editable text is written back.
    final presentation = sources.isEmpty
        ? Uint8List(0)
        : Uint8List.fromList(utf8.encode(sources.first));
    final parts = <MultipartPart>[
      MultipartPart(
        name: 'Presentation',
        contentType: 'text/html',
        bytes: presentation,
      ),
      for (final upload in uploads)
        MultipartPart(
          name: upload.attachmentId,
          filename: upload.filename,
          contentType: upload.contentType ?? 'application/octet-stream',
          bytes: upload.bytes,
        ),
    ];

    final response = await client.requestMultipart(
      'POST',
      '/me/onenote/pages/${Uri.encodeComponent(_remotePageId(page))}/resources',
      parts: parts,
    );

    // Validate every returned identity before writing anything: a partial
    // or malformed 200 must never be persisted as a successful upload.
    final resolved = _resolveUploadResponses(response, uploads);
    final touched = <_TouchedResource>[];
    try {
      for (final entry in resolved) {
        final upload = entry.upload;
        final id = await _upsertResource(
          pageId: page.id,
          remoteId: entry.remoteId,
          attachmentId: upload.attachmentId,
          size: upload.bytes.length,
          contentType: upload.contentType,
          remoteUrl: entry.contentUrl,
          etag: entry.etag,
          existing: upload.existing,
        );
        touched.add(_TouchedResource(id, upload.existing));
      }
    } catch (_) {
      await _rollback(touched, const <_CreatedAttachment>[]);
      rethrow;
    }
    return uploads.length;
  }

  List<_ResolvedUpload> _resolveUploadResponses(
    Map<String, dynamic> response,
    List<_UploadPlan> uploads,
  ) {
    final value = response['value'];
    final List<dynamic> returned;
    if (value is List) {
      returned = value;
    } else if (uploads.length == 1 && value == null && response['id'] != null) {
      // A single-resource response may omit the collection wrapper.
      returned = <dynamic>[response];
    } else {
      throw OneNoteResourceUploadResponseException(
        'multipart upload of ${uploads.length} resource(s) returned no '
        'resource entries',
      );
    }
    if (returned.length != uploads.length) {
      throw OneNoteResourceUploadResponseException(
        'multipart upload expected ${uploads.length} resource entries, '
        'got ${returned.length}',
      );
    }

    // With one part, position is unambiguous. With several parts the
    // server-echoed name (or part id) is the only safe correlation token.
    final byName = <String, int>{};
    if (uploads.length > 1) {
      for (var i = 0; i < uploads.length; i++) {
        final filename = uploads[i].filename;
        if (filename.isEmpty || byName.containsKey(filename)) {
          throw OneNoteResourceUploadResponseException(
            'multi-resource upload needs unique non-empty filenames',
          );
        }
        byName[filename] = i;
      }
    }

    final resolved = <_ResolvedUpload>[];
    final remoteIds = <String>{};
    final assigned = <int>{};
    for (var i = 0; i < returned.length; i++) {
      final item = returned[i];
      final echoedName = _stringField(item, 'name');
      final partId =
          _stringField(item, 'partId') ?? _stringField(item, 'partName');
      late int uploadIndex;
      if (uploads.length == 1) {
        uploadIndex = 0;
        if (echoedName != null &&
            echoedName.isNotEmpty &&
            echoedName != uploads.single.filename) {
          throw OneNoteResourceUploadResponseException(
            'multipart upload entry $i for ${uploads.single.attachmentId} '
            'has name $echoedName, expected ${uploads.single.filename}',
          );
        }
      } else if (partId != null && partId.isNotEmpty) {
        uploadIndex = uploads.indexWhere(
          (candidate) => candidate.attachmentId == partId,
        );
        if (uploadIndex < 0) {
          throw OneNoteResourceUploadResponseException(
            'multipart upload entry $i has unmatched part id $partId',
          );
        }
        if (echoedName != null &&
            echoedName.isNotEmpty &&
            echoedName != uploads[uploadIndex].filename) {
          throw OneNoteResourceUploadResponseException(
            'multipart upload entry $i has name $echoedName for part '
            '$partId, expected ${uploads[uploadIndex].filename}',
          );
        }
      } else if (echoedName != null && echoedName.isNotEmpty) {
        final match = byName[echoedName];
        if (match == null) {
          throw OneNoteResourceUploadResponseException(
            'multipart upload entry $i has unmatched name $echoedName',
          );
        }
        uploadIndex = match;
      } else {
        throw OneNoteResourceUploadResponseException(
          'multipart upload entry $i has no echoed name or part id',
        );
      }
      if (!assigned.add(uploadIndex)) {
        throw OneNoteResourceUploadResponseException(
          'multipart upload entry $i repeats response for '
          '${uploads[uploadIndex].filename}',
        );
      }

      final upload = uploads[uploadIndex];
      final remoteId =
          _stringField(item, 'id') ?? _stringField(item, 'remoteId');
      if (remoteId == null ||
          remoteId.isEmpty ||
          remoteId == upload.attachmentId) {
        throw OneNoteResourceUploadResponseException(
          'multipart upload entry $i for ${upload.attachmentId} has no real '
          'remote id',
        );
      }
      if (!remoteIds.add(remoteId)) {
        throw OneNoteResourceUploadResponseException(
          'multipart upload returned duplicate remote id $remoteId',
        );
      }
      final contentUrl =
          _stringField(item, 'contentUrl') ?? _stringField(item, 'remoteUrl');
      if (contentUrl == null || contentUrl.isEmpty) {
        throw OneNoteResourceUploadResponseException(
          'multipart upload entry $i for $remoteId has no content URL',
        );
      }
      resolved.add(
        _ResolvedUpload(upload, remoteId, contentUrl, _etagOf(item)),
      );
    }
    if (assigned.length != uploads.length) {
      throw OneNoteResourceUploadResponseException(
        'multipart upload returned responses for ${assigned.length} of '
        '${uploads.length} resources',
      );
    }
    return resolved;
  }

  static String _baseName(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final clean = name.replaceAll(RegExp(r'[\r\n"]'), '');
    return clean.isEmpty ? 'resource.bin' : clean;
  }

  static String? _stringField(dynamic value, String key) {
    if (value is! Map) return null;
    final candidate = value[key];
    if (candidate == null) return null;
    final text = candidate.toString();
    return text.isEmpty ? null : text;
  }

  static String? _etagOf(dynamic value) =>
      _stringField(value, '@odata.etag') ??
      _stringField(value, 'etag') ??
      _stringField(value, 'eTag');

  // --- Display link rewriting (remoteHtml only) ---

  Future<String> _rewriteLinks(String pageId, {required bool toRemote}) async {
    final page = await _requirePage(pageId);
    final resources = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.pageId.equals(page.id))).get();

    final stash = <String>[];
    var html = _protect(page.remoteHtml ?? '', stash);

    for (final resource in resources) {
      if (resource.attachmentId == null) continue;
      final local = 'attachment://${resource.attachmentId}';
      if (toRemote) {
        final remoteUrl = resource.remoteUrl;
        if (remoteUrl == null || remoteUrl.isEmpty) continue;
        html = html.replaceAll(local, remoteUrl);
      } else {
        final remoteUrl =
            resource.remoteUrl ??
            (resource.remoteId == null
                ? null
                : '/me/onenote/resources/${resource.remoteId}/content');
        if (remoteUrl == null || remoteUrl.isEmpty) continue;
        html = html.replaceAll(remoteUrl, local);
      }
    }

    html = _restore(html, stash);
    await _savePageHtml(page, html);
    return html;
  }

  // --- Ink / raw-fence protection ---

  /// Paired and self-closing ink tags plus onenote-raw/ink fences.
  static final RegExp _protectedRegions = RegExp(
    r'```[ \t]*onenote-(?:raw|ink)[^\n]*\n[\s\S]*?```'
    r'|<(?:one:)?ink[\w:.-]*(?:\s[^>]*)?/>'
    r'|<(?:one:)?ink[\w:.-]*(?:\s[^>]*)?>[\s\S]*?</(?:one:)?ink[\w:.-]*\s*>',
    caseSensitive: false,
  );

  static String _protect(String text, List<String> stash) =>
      text.replaceAllMapped(_protectedRegions, (match) {
        stash.add(match.group(0)!);
        return '\u0000EPH${stash.length - 1}\u0000';
      });

  static String _restore(String text, List<String> stash) {
    var out = text;
    for (var i = stash.length - 1; i >= 0; i--) {
      out = out.replaceAll('\u0000EPH$i\u0000', stash[i]);
    }
    return out;
  }

  // --- Resource reference extraction ---

  static List<_ResourceRef> _extractResources(String html) {
    final out = <_ResourceRef>[];
    final seen = <String>{};

    for (final match in RegExp(
      r'<img\b[^>]*/?>',
      caseSensitive: false,
    ).allMatches(html)) {
      final attrs = _parseAttrs(match.group(0)!);
      for (final url in <String?>[attrs['src'], attrs['data-fullres-src']]) {
        if (url == null) continue;
        final id = _resourceIdFromUrl(url);
        if (id == null || !seen.add(id)) continue;
        out.add(
          _ResourceRef(
            id: id,
            url: url,
            contentType:
                attrs['data-fullres-src-type'] ??
                attrs['data-src-type'] ??
                attrs['type'],
            isLocal: url.startsWith('attachment://'),
          ),
        );
      }
    }

    for (final match in RegExp(
      r'<object\b[^>]*/?>',
      caseSensitive: false,
    ).allMatches(html)) {
      final attrs = _parseAttrs(match.group(0)!);
      final data = attrs['data'];
      if (data == null) continue;
      final id = _resourceIdFromUrl(data);
      if (id == null || !seen.add(id)) continue;
      out.add(
        _ResourceRef(
          id: id,
          url: data,
          contentType: attrs['type'],
          filename: attrs['data-attachment'],
          isLocal: data.startsWith('attachment://'),
        ),
      );
    }

    for (final match in RegExp(
      r'attachment://([A-Za-z0-9_.:-]+)',
    ).allMatches(html)) {
      final id = match.group(1)!;
      if (!seen.add(id)) continue;
      out.add(_ResourceRef(id: id, url: match.group(0)!, isLocal: true));
    }

    return out;
  }

  static String? _resourceIdFromUrl(String url) {
    if (url.startsWith('attachment://')) {
      final id = url.substring('attachment://'.length);
      return id.isEmpty ? null : id;
    }
    final match = RegExp(
      r'/onenote/resources/([^/?#]+)|/resources/([^/?#]+)',
      caseSensitive: false,
    ).firstMatch(url);
    final id = match?.group(1) ?? match?.group(2);
    if (id == null || id.isEmpty) return null;
    try {
      return Uri.decodeComponent(id);
    } catch (_) {
      return id;
    }
  }

  static Map<String, String> _parseAttrs(String tag) {
    final out = <String, String>{};
    final re = RegExp(r'''(\w[\w-]*)\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))''');
    for (final match in re.allMatches(tag)) {
      final key = match.group(1)!.toLowerCase();
      out[key] = match.group(3) ?? match.group(4) ?? match.group(5) ?? '';
    }
    return out;
  }

  String newIdValue() => newId();
}

class _ResourceRef {
  const _ResourceRef({
    required this.id,
    this.url,
    this.contentType,
    this.filename,
    this.isLocal = false,
  });

  final String id;
  final String? url;
  final String? contentType;
  final String? filename;
  final bool isLocal;
}

class _MissingPlan {
  const _MissingPlan(this.ref, this.existing, this.etag);

  final _ResourceRef ref;
  final OneNoteResource? existing;
  final String? etag;
}

class _DownloadPlan {
  const _DownloadPlan({
    required this.ref,
    required this.existing,
    required this.bytes,
    required this.etag,
  });

  final _ResourceRef ref;
  final OneNoteResource? existing;
  final Uint8List bytes;
  final String? etag;
}

class _UploadPlan {
  const _UploadPlan({
    required this.attachmentId,
    required this.filename,
    required this.contentType,
    required this.bytes,
    required this.existing,
  });

  final String attachmentId;
  final String filename;
  final String? contentType;
  final Uint8List bytes;
  final OneNoteResource? existing;
}

class _CreatedAttachment {
  const _CreatedAttachment(this.id, this.path);

  final String id;
  final String path;
}

class _ResolvedUpload {
  const _ResolvedUpload(this.upload, this.remoteId, this.contentUrl, this.etag);

  final _UploadPlan upload;
  final String remoteId;
  final String contentUrl;
  final String? etag;
}

class _TouchedResource {
  const _TouchedResource(this.id, this.previous);

  final String id;
  final OneNoteResource? previous;
}
