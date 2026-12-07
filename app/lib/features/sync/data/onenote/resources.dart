import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';

import '../microsoft_graph_client.dart';

/// Typed failure for a resource that exceeds the per-resource size cap (D5).
class OneNoteResourceSizeExceededException extends MicrosoftGraphException {
  OneNoteResourceSizeExceededException(String message) : super(413, message);
}

/// Typed failure for a page whose accumulated resource bytes exceed the
/// per-page total guard (D5).
class OneNoteResourcePageCapExceededException extends MicrosoftGraphException {
  OneNoteResourcePageCapExceededException(String message) : super(413, message);
}

/// Syncs OneNote page resources (images, attachments, audio, embedded files).
///
/// Binary bytes are stored through the existing `Attachments` table/file store;
/// this module only records the remote identity in `OneNoteResources`. Ink
/// regions are never mutated.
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
    return;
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
    try {
      if (!resolved.existsSync()) resolved.createSync(recursive: true);
    } catch (_) {}
    return resolved;
  }

  // --- Public API (brief names) ---

  Future<int> pullForPage(
    String pageId, {
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) async {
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
  }) async {
    return _pushForPage(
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

  Future<String> rewriteLinks(
    String pageId, {
    bool toRemote = true,
    dynamic storeDir,
    String? storeDirPath,
    Directory? attachmentDir,
    String? attachmentDirPath,
    Directory? destinationDir,
    String? destinationDirPath,
  }) async {
    return _rewriteLinks(
      pageId,
      toRemote: toRemote,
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

  // --- Implementation ---

  Future<OneNotePage> _ensurePage(String pageId) async {
    final rows =
        await (db.select(db.oneNotePages)..where(
              (t) =>
                  t.account.equals(account) &
                  (t.id.equals(pageId) | t.remoteId.equals(pageId)),
            ))
            .get();
    OneNotePage? page;
    for (final r in rows) {
      if (r.remoteId == pageId) {
        page = r;
        break;
      }
    }
    page ??= rows.isEmpty ? null : rows.first;
    if (page != null) return page;

    final id = newIdValue();
    await db
        .into(db.oneNotePages)
        .insert(
          OneNotePagesCompanion.insert(
            id: id,
            account: account,
            notebookId: '',
            sectionId: '',
            remoteId: pageId,
            noteId: const Value(null),
          ),
        );
    final created = await (db.select(
      db.oneNotePages,
    )..where((t) => t.id.equals(id))).getSingle();
    return created;
  }

  Future<int> _pullForPage(String pageId, {required Directory dir}) async {
    final page = await _ensurePage(pageId);
    final remotePageId = page.remoteId.isEmpty ? pageId : page.remoteId;

    String html = page.remoteHtml ?? '';
    if (html.isEmpty) {
      html = await client.requestText(
        'GET',
        '/me/onenote/pages/${Uri.encodeComponent(remotePageId)}/content',
      );
      await (db.update(db.oneNotePages)..where((t) => t.id.equals(page.id)))
          .write(OneNotePagesCompanion(remoteHtml: Value(html)));
    }

    // Never touch ink regions: strip them before scanning for resources.
    final scanHtml = _stripInk(html);
    final refs = _extractResources(scanHtml);
    if (refs.isEmpty) return 0;

    int pulled = 0;
    for (final ref in refs) {
      final resId = ref.id;
      final existing =
          await (db.select(db.oneNoteResources)..where(
                (t) => t.pageId.equals(page.id) & t.remoteId.equals(resId),
              ))
              .getSingleOrNull();

      // Already stored with a healthy attachment file: do not re-download.
      if (existing != null && existing.attachmentId != null) {
        final attachment = await (db.select(
          db.attachments,
        )..where((t) => t.id.equals(existing.attachmentId!))).getSingleOrNull();
        if (attachment != null) {
          final file = File(attachment.path);
          if (file.existsSync()) {
            await _upsertResource(
              page.id,
              resId,
              existing.attachmentId,
              existing.size,
              ref.contentType ?? existing.contentType,
              ref.url ?? existing.remoteUrl,
              existing.etag,
              existing,
            );
            continue;
          }
        }
      }

      // Download the binary once.
      String? text;
      try {
        text = await client.requestText(
          'GET',
          '/me/onenote/resources/${Uri.encodeComponent(resId)}/content',
        );
      } catch (_) {
        // Missing binary: keep the page and mark the resource as missing.
        await _upsertResource(
          page.id,
          resId,
          null,
          null,
          ref.contentType ?? existing?.contentType,
          ref.url ?? existing?.remoteUrl,
          existing?.etag,
          existing,
        );
        continue;
      }

      final bytes = utf8.encode(text);
      if (bytes.length > maxResourceBytes) {
        throw OneNoteResourceSizeExceededException(
          'OneNote resource $resId is ${bytes.length} bytes, '
          'exceeds cap of $maxResourceBytes bytes',
        );
      }

      final currentTotal = await _pageResourceBytes(
        page.id,
        excludeRemoteId: resId,
      );
      if (currentTotal + bytes.length > maxPageResourceBytes) {
        throw OneNoteResourcePageCapExceededException(
          'page ${page.id} resources would exceed $maxPageResourceBytes bytes',
        );
      }

      final attachmentId = newIdValue();
      final file = File('${dir.path}/$attachmentId.bin');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);

      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              id: attachmentId,
              ownerType: 'onenote-resource',
              ownerId: page.id,
              path: file.path,
              mime: Value(ref.contentType),
              size: Value(bytes.length),
              hash: Value(bytes.length.toString()),
              createdAt: nowMs(),
            ),
          );

      await _upsertResource(
        page.id,
        resId,
        attachmentId,
        bytes.length,
        ref.contentType ?? existing?.contentType,
        ref.url ?? existing?.remoteUrl,
        existing?.etag,
        existing,
      );
      pulled++;
    }
    return pulled;
  }

  Future<int> _pageResourceBytes(
    String pageId, {
    String? excludeRemoteId,
  }) async {
    final rows = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.pageId.equals(pageId))).get();
    var total = 0;
    for (final r in rows) {
      if (excludeRemoteId != null && r.remoteId == excludeRemoteId) continue;
      total += r.size ?? 0;
    }
    return total;
  }

  Future<void> _upsertResource(
    String pageId,
    String remoteId,
    String? attachmentId,
    int? size,
    String? contentType,
    String? remoteUrl,
    String? etag,
    OneNoteResource? existing,
  ) async {
    if (existing == null) {
      await db
          .into(db.oneNoteResources)
          .insert(
            OneNoteResourcesCompanion.insert(
              id: newIdValue(),
              attachmentId: Value(attachmentId),
              pageId: pageId,
              remoteId: Value(remoteId),
              contentType: Value(contentType),
              size: Value(size),
              remoteUrl: Value(remoteUrl),
              etag: Value(etag),
            ),
          );
      return;
    }
    await (db.update(
      db.oneNoteResources,
    )..where((t) => t.id.equals(existing.id))).write(
      OneNoteResourcesCompanion(
        attachmentId: Value(attachmentId),
        contentType: Value(contentType),
        size: Value(size),
        remoteUrl: Value(remoteUrl),
        etag: Value(etag),
      ),
    );
  }

  Future<int> _pushForPage(String pageId, {required Directory dir}) async {
    final page = await _ensurePage(pageId);
    final remotePageId = page.remoteId.isEmpty ? pageId : page.remoteId;

    Note? note;
    if (page.noteId != null) {
      note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals(page.noteId!))).getSingleOrNull();
    }

    final htmlSources = <String>[
      if (page.remoteHtml != null) page.remoteHtml!,
      if (note?.body != null) note!.body!,
    ];
    final refs = <String>{};
    for (final src in htmlSources) {
      for (final m in RegExp(
        r'attachment://([A-Za-z0-9_-]+)',
      ).allMatches(src)) {
        refs.add(m.group(1)!);
      }
    }

    int pushed = 0;
    for (final attachmentId in refs) {
      final attachment = await (db.select(
        db.attachments,
      )..where((t) => t.id.equals(attachmentId))).getSingleOrNull();
      if (attachment == null) continue;

      final existing =
          await (db.select(db.oneNoteResources)..where(
                (t) =>
                    t.pageId.equals(page.id) &
                    t.attachmentId.equals(attachmentId),
              ))
              .getSingleOrNull();
      if (existing?.remoteId != null) continue;

      final file = File(attachment.path);
      if (!file.existsSync()) continue;
      final bytes = await file.readAsBytes();
      if (bytes.length > maxResourceBytes) {
        throw OneNoteResourceSizeExceededException(
          'attachment $attachmentId is ${bytes.length} bytes, '
          'exceeds cap of $maxResourceBytes bytes',
        );
      }

      final resp = await client.requestJson(
        'POST',
        '/me/onenote/pages/${Uri.encodeComponent(remotePageId)}/resources',
        body: <String, dynamic>{
          'contentType': attachment.mime,
          'name': attachment.path.split(RegExp(r'[/\\]')).last,
          'size': bytes.length,
        },
      );
      final remoteId = (resp['id'] ?? resp['remoteId'] ?? attachmentId)
          .toString();
      final remoteUrl =
          (resp['contentUrl'] ??
                  resp['remoteUrl'] ??
                  '/me/onenote/resources/$remoteId/content')
              .toString();

      await _upsertResource(
        page.id,
        remoteId,
        attachmentId,
        bytes.length,
        attachment.mime,
        remoteUrl,
        existing?.etag,
        existing,
      );
      pushed++;
    }

    await _rewriteLinks(pageId, toRemote: true, dir: dir);
    return pushed;
  }

  Future<String> _rewriteLinks(
    String pageId, {
    required bool toRemote,
    required Directory dir,
  }) async {
    final page = await _ensurePage(pageId);
    final resources = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.pageId.equals(page.id))).get();

    Note? note;
    if (page.noteId != null) {
      note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals(page.noteId!))).getSingleOrNull();
    }

    String html = page.remoteHtml ?? '';
    String? body = note?.body;

    final htmlStash = <String>[];
    final bodyStash = <String>[];
    var protectedHtml = _protectInk(html, htmlStash);
    var protectedBody = body == null ? null : _protectInk(body, bodyStash);

    for (final r in resources) {
      if (toRemote) {
        if (r.attachmentId != null && r.remoteUrl != null) {
          protectedHtml = protectedHtml.replaceAll(
            'attachment://${r.attachmentId}',
            r.remoteUrl!,
          );
          if (protectedBody != null) {
            protectedBody = protectedBody.replaceAll(
              'attachment://${r.attachmentId}',
              r.remoteUrl!,
            );
          }
        }
      } else {
        if (r.attachmentId != null) {
          final remoteUrl =
              r.remoteUrl ??
              (r.remoteId == null
                  ? null
                  : '/me/onenote/resources/${r.remoteId}/content');
          if (remoteUrl != null) {
            protectedHtml = protectedHtml.replaceAll(
              remoteUrl,
              'attachment://${r.attachmentId}',
            );
            if (protectedBody != null) {
              protectedBody = protectedBody.replaceAll(
                remoteUrl,
                'attachment://${r.attachmentId}',
              );
            }
          }
        }
      }
    }

    html = _restoreInk(protectedHtml, htmlStash);
    if (body != null && protectedBody != null) {
      body = _restoreInk(protectedBody, bodyStash);
    }

    if (html != (page.remoteHtml ?? '')) {
      await (db.update(db.oneNotePages)..where((t) => t.id.equals(page.id)))
          .write(OneNotePagesCompanion(remoteHtml: Value(html)));
    }
    if (note != null && body != null && body != (note.body ?? '')) {
      await (db.update(db.notes)..where((t) => t.id.equals(note!.id))).write(
        NotesCompanion(body: Value(body), updatedAt: Value(nowMs())),
      );
    }

    return html;
  }

  // --- Helpers ---

  static String _stripInk(String html) {
    return html.replaceAll(
      RegExp(
        r'<(?:one:)?ink[\w:.-]*\b[^>]*>[\s\S]*?</(?:one:)?ink[\w:.-]*\s*>',
        caseSensitive: false,
      ),
      '',
    );
  }

  static String _protectInk(String text, List<String> stash) {
    return text.replaceAllMapped(
      RegExp(
        r'<(?:one:)?ink[\w:.-]*\b[^>]*>[\s\S]*?</(?:one:)?ink[\w:.-]*\s*>',
        caseSensitive: false,
      ),
      (m) {
        stash.add(m.group(0)!);
        return '\u0000INK${stash.length - 1}\u0000';
      },
    );
  }

  static String _restoreInk(String text, List<String> stash) {
    var out = text;
    for (var i = 0; i < stash.length; i++) {
      out = out.replaceAll('\u0000INK$i\u0000', stash[i]);
    }
    return out;
  }

  static List<_ResourceRef> _extractResources(String html) {
    final out = <_ResourceRef>[];
    final seen = <String>{};

    // Images.
    for (final m in RegExp(
      r'<img\b[^>]*/?>',
      caseSensitive: false,
    ).allMatches(html)) {
      final tag = m.group(0)!;
      final attrs = _parseAttrs(tag);
      final urls = <String>[
        if (attrs['src'] != null) attrs['src']!,
        if (attrs['data-fullres-src'] != null) attrs['data-fullres-src']!,
      ];
      for (final url in urls) {
        final id = _resourceIdFromUrl(url);
        if (id == null || !seen.add(id)) continue;
        final contentType =
            attrs['data-fullres-src-type'] ??
            attrs['data-src-type'] ??
            attrs['type'];
        out.add(_ResourceRef(id: id, url: url, contentType: contentType));
      }
    }

    // File attachments / objects.
    for (final m in RegExp(
      r'<object\b[^>]*/?>',
      caseSensitive: false,
    ).allMatches(html)) {
      final tag = m.group(0)!;
      final attrs = _parseAttrs(tag);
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
        ),
      );
    }

    return out;
  }

  static String? _resourceIdFromUrl(String url) {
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
    for (final m in re.allMatches(tag)) {
      final key = m.group(1)!.toLowerCase();
      final value = m.group(3) ?? m.group(4) ?? m.group(5) ?? '';
      out[key] = value;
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
  });

  final String id;
  final String? url;
  final String? contentType;
  final String? filename;
}
