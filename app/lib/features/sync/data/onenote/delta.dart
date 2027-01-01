// OneNote incremental (delta) pull for a single account.
//
// Fetches only pages changed since the stored per-section cursor, short-
// circuits on unchanged ETags, batches listing requests, retries transient
// failures, and advances the cursor only after a successful full pass.
// No Flutter/UI imports, no tokens in logs, no schema changes.
import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';

import '../../../../core/ids/ids.dart';
import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'html_markdown.dart';

/// Progress reported after each processed listing batch.
class OneNoteDeltaProgress {
  const OneNoteDeltaProgress({
    required this.sectionRemoteId,
    required this.processed,
    required this.totalKnown,
    required this.done,
  });

  /// Remote section id being pulled.
  final String sectionRemoteId;

  /// Pages processed so far in this pass (including skipped unchanged).
  final int processed;

  /// Total pages seen in listing so far (null when the server does not
  /// report a count). This is a lower/known bound, not a promise.
  final int? totalKnown;

  /// True when this section finished successfully.
  final bool done;
}

/// Result of one delta pull pass.
class OneNoteDeltaResult {
  const OneNoteDeltaResult({
    required this.processed,
    required this.changed,
    required this.skipped,
    required this.downloads,
    required this.writes,
    required this.cursorAdvanced,
  });

  final int processed;
  final int changed;
  final int skipped;
  final int downloads;
  final int writes;
  final bool cursorAdvanced;
}

/// Typed delta pull failure.
class OneNoteDeltaException implements Exception {
  OneNoteDeltaException(this.message, {this.status, this.cause});

  final String message;
  final int? status;
  final Object? cause;

  @override
  String toString() => 'OneNoteDeltaException($status): $message';
}

class _SectionContext {
  const _SectionContext({
    required this.notebookId,
    required this.localSectionId,
    required this.remoteSectionId,
    this.folderId,
  });

  final String notebookId;
  final String localSectionId;
  final String remoteSectionId;
  final String? folderId;
}

/// Incremental OneNote page pull with cursor, batching, retry and etag
/// short-circuit. Usable by the sync engine; engine wiring is follow-up.
class OneNoteDeltaModule {
  OneNoteDeltaModule(
    this.db,
    this.client,
    this.account, {
    Future<void> Function(Duration)? sleep,
    this.batchSize = 20,
    this.maxAttempts = 4,
    this.initialBackoff = const Duration(milliseconds: 200),
    this.maxPages = 50,
  }) : _sleep = sleep ?? Future<void>.delayed {
    if (batchSize < 1) {
      throw ArgumentError.value(batchSize, 'batchSize', 'must be >= 1');
    }
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be >= 1');
    }
    if (maxPages < 1) {
      throw ArgumentError.value(maxPages, 'maxPages', 'must be >= 1');
    }
  }

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;
  final Future<void> Function(Duration) _sleep;
  final int batchSize;
  final int maxAttempts;
  final Duration initialBackoff;
  final int maxPages;

  static const String _pageFields =
      'id,title,level,order,createdDateTime,lastModifiedDateTime,'
      'contentUrl,parentPage,parentSection';
  static const Duration _cursorOverlap = Duration(minutes: 2);

  /// Cursor key for a section. Public for tests/inspection.
  static String cursorKey(String account, String remoteSectionId) =>
      'delta:$account:$remoteSectionId';

  /// Pulls one section incrementally. [sectionId] accepts a remote Graph
  /// section id or a local OneNoteSections row id.
  Future<OneNoteDeltaResult> pull(
    String sectionId, {
    String? notebookId,
    void Function(OneNoteDeltaProgress)? onProgress,
  }) async {
    final ctx = await _resolveSection(sectionId, notebookId);
    final key = cursorKey(account, ctx.remoteSectionId);
    var cursor = await _readCursor(key);

    // Graph can reject an invalid/stale delta cursor with HTTP 409. Drop the
    // cursor once and retry as a full pull so the next sync heals itself.
    for (var recoveryAttempt = 0; recoveryAttempt < 2; recoveryAttempt++) {
      var processed = 0;
      var changed = 0;
      var skipped = 0;
      var downloads = 0;
      var writes = 0;
      int? maxSeenMs = _parseCursorMs(cursor);

      String? nextPath = _initialPath(ctx.remoteSectionId, cursor);
      var pageCount = 0;
      final visitedNextLinks = <String>{};
      var done = false;
      var cursorRecovered = false;
      while (!done) {
        if (pageCount >= maxPages) {
          throw OneNoteDeltaException(
            'pagination limit reached ($maxPages pages)',
          );
        }
        Map<String, dynamic> body;
        try {
          body = await _withRetry<Map<String, dynamic>>(
            () => client.requestJson('GET', nextPath!),
          );
        } on OneNoteDeltaException catch (e) {
          if (e.status != 409 || cursor == null || recoveryAttempt > 0) {
            rethrow;
          }
          await (db.delete(db.oneNoteSyncCursors)
                ..where((t) => t.key.equals(key)))
              .go();
          cursor = null;
          cursorRecovered = true;
          break;
        }
        pageCount++;
        final values = body['value'];
        final pages = values is List
            ? values.whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];
        for (final page in pages) {
          final outcome = await _applyPage(page, ctx);
          processed++;
          if (outcome.downloaded) downloads++;
          if (outcome.written) {
            writes++;
            changed++;
          } else {
            skipped++;
          }
          final modified = _dateUtc(page['lastModifiedDateTime']);
          if (modified != null && (maxSeenMs == null || modified > maxSeenMs)) {
            maxSeenMs = modified;
          }
        }
        final next = body['@odata.nextLink'];
        final hasNext = next is String && next.isNotEmpty;
        final countRaw = body['@odata.count'];
        final odataCount = countRaw is num ? countRaw.toInt() : null;
        onProgress?.call(
          OneNoteDeltaProgress(
            sectionRemoteId: ctx.remoteSectionId,
            processed: processed,
            totalKnown: odataCount ?? (hasNext ? null : processed),
            done: !hasNext,
          ),
        );
        if (hasNext) {
          if (!visitedNextLinks.add(next)) {
            throw OneNoteDeltaException('cyclic nextLink detected');
          }
          if (pageCount >= maxPages) {
            throw OneNoteDeltaException(
              'pagination limit reached ($maxPages pages)',
            );
          }
          nextPath = next;
        } else {
          done = true;
        }
      }
      if (cursorRecovered) continue;

      // Advance cursor only after a successful full pass. Compare by instant so
      // equivalent ISO forms do not churn the stored cursor.
      final cursorMs = _parseCursorMs(cursor);
      String? newCursor = cursor;
      var cursorAdvanced = false;
      if (maxSeenMs != null && (cursorMs == null || maxSeenMs > cursorMs)) {
        newCursor = DateTime.fromMillisecondsSinceEpoch(
          maxSeenMs,
          isUtc: true,
        ).toIso8601String();
        await _writeCursor(key, newCursor);
        cursorAdvanced = true;
      }
      return OneNoteDeltaResult(
        processed: processed,
        changed: changed,
        skipped: skipped,
        downloads: downloads,
        writes: writes,
        cursorAdvanced: cursorAdvanced,
      );
    }
    // Unreachable: the loop returns on a completed pass or rethrows.
    throw OneNoteDeltaException('delta pull failed');
  }

  /// Pulls every local leaf section for the account.
  Future<OneNoteDeltaResult> pullAll({
    void Function(OneNoteDeltaProgress)? onProgress,
  }) async {
    final sections = await (db.select(
      db.oneNoteSections,
    )..where((t) => t.account.equals(account))).get();
    final parentIds = <String>{
      for (final s in sections)
        if (s.parentGroupId != null) s.parentGroupId!,
    };
    var processed = 0;
    var changed = 0;
    var skipped = 0;
    var downloads = 0;
    var writes = 0;
    var cursorAdvanced = false;
    for (final s in sections) {
      if (s.isSectionGroup || parentIds.contains(s.id)) continue;
      final r = await pull(
        s.remoteId,
        notebookId: s.notebookId,
        onProgress: onProgress,
      );
      processed += r.processed;
      changed += r.changed;
      skipped += r.skipped;
      downloads += r.downloads;
      writes += r.writes;
      cursorAdvanced = cursorAdvanced || r.cursorAdvanced;
    }
    return OneNoteDeltaResult(
      processed: processed,
      changed: changed,
      skipped: skipped,
      downloads: downloads,
      writes: writes,
      cursorAdvanced: cursorAdvanced,
    );
  }

  String _initialPath(String remoteSectionId, String? cursor) {
    final basePath =
        '/me/onenote/sections/${Uri.encodeComponent(remoteSectionId)}/pages';
    final params = <String>[
      '\$select=$_pageFields',
      '\$orderby=lastModifiedDateTime asc',
      '\$top=$batchSize',
    ];
    if (cursor != null && cursor.isNotEmpty) {
      // Graph expects an unquoted ISO8601 datetime literal.
      // Small overlap handles clock skew; etag short-circuit keeps it cheap.
      final cursorMs = _parseCursorMs(cursor);
      final filterCursor = cursorMs == null
          ? cursor
          : DateTime.fromMillisecondsSinceEpoch(
              cursorMs - _cursorOverlap.inMilliseconds,
              isUtc: true,
            ).toIso8601String();
      final filter = 'lastModifiedDateTime ge $filterCursor';
      params.add('\$filter=${Uri.encodeQueryComponent(filter)}');
    }
    return '$basePath?${params.join('&')}';
  }

  Future<_ApplyOutcome> _applyPage(
    Map<String, dynamic> page,
    _SectionContext ctx,
  ) async {
    final remoteId = _text(page['id']);
    if (remoteId.isEmpty) return const _ApplyOutcome(skipped: true);

    final title = _text(page['title']);
    final etag = _etag(page);
    final createdUtc = _dateUtc(page['createdDateTime']);
    final modifiedUtc = _dateUtc(page['lastModifiedDateTime']);

    final previous =
        await (db.select(db.oneNotePages)..where(
              (t) => t.remoteId.equals(remoteId) & t.account.equals(account),
            ))
            .getSingleOrNull();
    Note? note;
    final allByRemote =
        await (db.select(db.notes)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.remoteId.equals(remoteId),
            ))
            .get();
    if (allByRemote.isNotEmpty) note = allByRemote.first;
    if (note == null && previous?.noteId != null) {
      note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals(previous!.noteId!))).getSingleOrNull();
    }
    if (note != null && note.deletedAt != null) {
      return const _ApplyOutcome(skipped: true);
    }

    final dirty = note?.dirty ?? false;
    final etagUnchanged =
        previous != null &&
        etag != null &&
        previous.etag == etag &&
        (modifiedUtc == null || previous.remoteModifiedUtc == modifiedUtc);
    final cachedHtml = previous?.remoteHtml;
    final cachedBody = previous?.baseBody;
    // Heal legacy rows once from cached HTML: either the body shares a raw
    // numeric entity with the HTML, or it still has a duplicate title heading.
    String? healedBody;
    if (!dirty && cachedHtml != null && cachedBody != null) {
      final legacyEntity = sharesNumericHtmlEntity(cachedBody, cachedHtml);
      final legacyHeading =
          stripLeadingTitleHeading(cachedBody, title) != cachedBody;
      if (legacyEntity || legacyHeading) {
        final decoded = stripLeadingTitleHeading(
          htmlToMarkdown(cachedHtml),
          title,
        );
        if (decoded != cachedBody) healedBody = decoded;
      }
    }
    final needsHeal = healedBody != null;
    // ETag short-circuit: unchanged remote page => no body download, no DB write.
    if (etagUnchanged && !dirty && cachedHtml != null && !needsHeal) {
      return const _ApplyOutcome(skipped: true);
    }

    final needsContent =
        previous == null ||
        previous.remoteHtml == null ||
        previous.etag != etag ||
        (modifiedUtc != null && previous.remoteModifiedUtc != modifiedUtc) ||
        (!dirty && previous.baseBody == null);
    String? html = previous?.remoteHtml;
    String? markdown = previous?.baseBody;
    var downloaded = false;
    if (needsContent) {
      html = await _withRetry<String>(
        () => client.requestText(
          'GET',
          _contentPath(remoteId, page['contentUrl']),
        ),
      );
      markdown = stripLeadingTitleHeading(htmlToMarkdown(html), title);
      downloaded = true;
    } else if (needsHeal) {
      // Heal legacy pre-decode rows from the cached HTML without a download.
      markdown = healedBody;
    }

    final level = _order(page['level']) ?? previous?.level ?? 1;
    final sortOrder = _order(page['order']) ?? previous?.sortOrder ?? 0;
    final resolvedNote = await _upsertNote(
      note: note,
      title: title,
      body: markdown ?? '',
      remoteId: remoteId,
      etag: etag,
      ctx: ctx,
      dirty: dirty,
    );
    final wrote = await _upsertPageRow(
      previous: previous,
      noteId: resolvedNote.id,
      title: title,
      body: markdown,
      html: html,
      remoteId: remoteId,
      etag: etag,
      createdUtc: createdUtc,
      modifiedUtc: modifiedUtc,
      level: level < 1 ? 1 : (level > 3 ? 3 : level),
      sortOrder: sortOrder,
      ctx: ctx,
      dirty: dirty,
    );
    return _ApplyOutcome(
      downloaded: downloaded,
      written: wrote || downloaded || note == null,
      skipped: !(wrote || downloaded || note == null),
    );
  }

  Future<_SectionContext> _resolveSection(
    String sectionId,
    String? notebookId,
  ) async {
    final matches =
        await (db.select(db.oneNoteSections)..where(
              (t) =>
                  t.account.equals(account) &
                  (t.remoteId.equals(sectionId) | t.id.equals(sectionId)),
            ))
            .get();
    OneNoteSection? section;
    for (final candidate in matches) {
      if (candidate.remoteId == sectionId) {
        section = candidate;
        break;
      }
    }
    section ??= matches.isEmpty ? null : matches.first;

    var resolvedNotebook = notebookId;
    if (resolvedNotebook != null) {
      final notebooks =
          await (db.select(db.oneNoteNotebooks)..where(
                (t) =>
                    t.account.equals(account) &
                    (t.id.equals(resolvedNotebook!) |
                        t.remoteId.equals(resolvedNotebook)),
              ))
              .get();
      for (final nb in notebooks) {
        if (nb.id == resolvedNotebook || nb.remoteId == resolvedNotebook) {
          resolvedNotebook = nb.id;
          break;
        }
      }
    }
    resolvedNotebook ??= section?.notebookId;
    if (resolvedNotebook == null || resolvedNotebook.isEmpty) {
      throw OneNoteDeltaException(
        'section "$sectionId" is not discovered; pass notebookId or discover sections first',
      );
    }
    return _SectionContext(
      notebookId: resolvedNotebook,
      localSectionId: section?.id ?? sectionId,
      remoteSectionId: section?.remoteId ?? sectionId,
      folderId: section?.localFolderId,
    );
  }

  Future<Note> _upsertNote({
    required Note? note,
    required String title,
    required String body,
    required String remoteId,
    required String? etag,
    required _SectionContext ctx,
    required bool dirty,
  }) async {
    if (note == null) {
      final id = newId();
      final now = nowMs();
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: id,
              folderId: Value(ctx.folderId),
              title: Value(title),
              body: Value(body),
              createdAt: now,
              updatedAt: now,
              dirty: const Value(false),
              remoteId: Value(remoteId),
              remoteEtag: Value(etag),
              microsoftAccount: Value(account),
              onenoteNotebookId: Value(ctx.notebookId),
              onenoteSectionId: Value(ctx.remoteSectionId),
            ),
          );
      return (db.select(db.notes)..where((t) => t.id.equals(id))).getSingle();
    }
    if (dirty) {
      if (note.remoteEtag != etag) {
        await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
          NotesCompanion(remoteEtag: Value(etag)),
        );
        return (db.select(
          db.notes,
        )..where((t) => t.id.equals(note.id))).getSingle();
      }
      return note;
    }
    final changed =
        note.title != title ||
        note.body != body ||
        note.folderId != ctx.folderId ||
        note.remoteEtag != etag ||
        note.microsoftAccount != account ||
        note.onenoteNotebookId != ctx.notebookId ||
        note.onenoteSectionId != ctx.remoteSectionId;
    if (!changed) return note;
    await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
      NotesCompanion(
        title: Value(title),
        body: Value(body),
        folderId: Value(ctx.folderId),
        updatedAt: Value(nowMs()),
        dirty: const Value(false),
        remoteEtag: Value(etag),
        microsoftAccount: Value(account),
        onenoteNotebookId: Value(ctx.notebookId),
        onenoteSectionId: Value(ctx.remoteSectionId),
      ),
    );
    return (db.select(
      db.notes,
    )..where((t) => t.id.equals(note.id))).getSingle();
  }

  Future<bool> _upsertPageRow({
    required OneNotePage? previous,
    required String noteId,
    required String title,
    required String? body,
    required String? html,
    required String remoteId,
    required String? etag,
    required int? createdUtc,
    required int? modifiedUtc,
    required int level,
    required int sortOrder,
    required _SectionContext ctx,
    required bool dirty,
  }) async {
    final baseTitle = dirty ? previous?.baseTitle : title;
    final baseBody = dirty ? previous?.baseBody : (body ?? previous?.baseBody);
    final now = nowMs();
    if (previous == null) {
      await db
          .into(db.oneNotePages)
          .insert(
            OneNotePagesCompanion.insert(
              id: newId(),
              noteId: Value(noteId),
              account: account,
              notebookId: ctx.notebookId,
              sectionId: ctx.localSectionId,
              remoteId: remoteId,
              level: Value(level),
              sortOrder: Value(sortOrder),
              remoteCreatedUtc: Value(createdUtc),
              remoteModifiedUtc: Value(modifiedUtc),
              etag: Value(etag),
              baseTitle: Value(baseTitle),
              baseBody: Value(baseBody),
              remoteHtml: Value(html),
              lastSyncedUtc: Value(now),
            ),
          );
      return true;
    }
    if (!dirty &&
        previous.noteId == noteId &&
        previous.level == level &&
        previous.sortOrder == sortOrder &&
        previous.etag == etag &&
        previous.remoteCreatedUtc == createdUtc &&
        previous.remoteModifiedUtc == modifiedUtc &&
        previous.baseTitle == baseTitle &&
        previous.baseBody == baseBody &&
        previous.remoteHtml == html &&
        previous.notebookId == ctx.notebookId &&
        previous.sectionId == ctx.localSectionId) {
      return false;
    }
    await (db.update(
      db.oneNotePages,
    )..where((t) => t.id.equals(previous.id))).write(
      OneNotePagesCompanion(
        noteId: Value(noteId),
        notebookId: Value(ctx.notebookId),
        sectionId: Value(ctx.localSectionId),
        level: Value(level),
        sortOrder: Value(sortOrder),
        remoteCreatedUtc: Value(createdUtc),
        remoteModifiedUtc: Value(modifiedUtc),
        etag: Value(etag),
        baseTitle: Value(baseTitle),
        baseBody: Value(baseBody),
        remoteHtml: Value(html),
        lastSyncedUtc: Value(now),
      ),
    );
    return true;
  }

  Future<String?> _readCursor(String key) async {
    final row = await (db.select(
      db.oneNoteSyncCursors,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    final value = row?.value;
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> _writeCursor(String key, String value) async {
    await db
        .into(db.oneNoteSyncCursors)
        .insertOnConflictUpdate(
          OneNoteSyncCursorsCompanion.insert(key: key, value: Value(value)),
        );
  }

  Future<T> _withRetry<T>(Future<T> Function() op) async {
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        return await op();
      } on MicrosoftGraphException catch (e) {
        lastError = e;
        if (!_retryableStatus(e.status) || attempt == maxAttempts - 1) {
          throw OneNoteDeltaException(e.message, status: e.status, cause: e);
        }
        await _sleep(_backoff(attempt, e.retryAfterSec));
      } on TimeoutException catch (e) {
        lastError = e;
        if (attempt == maxAttempts - 1) {
          throw OneNoteDeltaException('timeout', cause: e);
        }
        await _sleep(_backoff(attempt, null));
      } catch (e) {
        // Unknown error: surface as typed delta error (not retried).
        throw OneNoteDeltaException('unexpected error', cause: e);
      }
    }
    // unreachable
    // ignore: only_throw_errors
    throw OneNoteDeltaException('retry exhausted', cause: lastError);
  }

  Duration _backoff(int attempt, int? retryAfterSec) {
    if (retryAfterSec != null && retryAfterSec > 0) {
      return Duration(seconds: retryAfterSec);
    }
    final factor = math.pow(2, attempt).toInt();
    final ms = initialBackoff.inMilliseconds * factor;
    return Duration(milliseconds: ms);
  }

  static bool _retryableStatus(int status) => status == 429 || status >= 500;

  static int? _parseCursorMs(String? cursor) {
    if (cursor == null || cursor.isEmpty) return null;
    final parsed = DateTime.tryParse(cursor);
    return parsed?.toUtc().millisecondsSinceEpoch;
  }

  static String _text(Object? value) => value is String ? value : '';

  static String? _etag(Map<String, dynamic> map) {
    final primary = _text(map['@odata.etag']);
    if (primary.isNotEmpty) return primary;
    final fallback = _text(map['etag']);
    return fallback.isEmpty ? null : fallback;
  }

  static String _contentPath(String remoteId, Object? contentUrl) {
    final url = _text(contentUrl);
    if (url.contains('/me/onenote/pages/') && url.contains('/content')) {
      return url;
    }
    return '/me/onenote/pages/${Uri.encodeComponent(remoteId)}/content';
  }

  static int? _dateUtc(Object? value) {
    final text = _text(value);
    if (text.isEmpty) return null;
    return DateTime.tryParse(text)?.toUtc().millisecondsSinceEpoch;
  }

  static int? _order(Object? value) {
    if (value is num) return value.round();
    return int.tryParse(_text(value));
  }
}

class _ApplyOutcome {
  const _ApplyOutcome({
    this.downloaded = false,
    this.written = false,
    this.skipped = false,
  });

  final bool downloaded;
  final bool written;
  final bool skipped;
}
