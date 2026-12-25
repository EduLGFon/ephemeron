// OneNote page pull and push for a single account.
//
// Owns the OneNotePages rows and their linked Notes rows. The engine/wiring
// layer chooses which sections to pull; this module only knows how to move
// page metadata, ordering, subpage parent links and base snapshots between
// Graph and the local database. No Flutter/UI imports, no tokens in logs.

import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../../core/ids/ids.dart';
import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'html_markdown.dart';

/// Fields requested from the Graph page listing. C8: metadata-only listing;
/// page HTML is fetched on demand when the etag or modified time changes.
const String _pageFields =
    'id,title,level,order,createdDateTime,lastModifiedDateTime,'
    'contentUrl,parentPage,parentSection';

/// Bounds a paged listing so a malformed nextLink cannot loop forever.
const int _maxListingPages = 50;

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

class _PushTarget {
  const _PushTarget({
    required this.notebookId,
    required this.localSectionId,
    required this.remoteSectionId,
  });

  final String notebookId;
  final String localSectionId;
  final String remoteSectionId;
}

/// Pulls and pushes OneNote pages (including subpages) for [account].
///
/// [sectionId] accepts either a remote Graph section id or a local
/// OneNoteSections row id. Pull requires a notebook context: either a local
/// section row must exist or [notebookId] must be supplied. Rows are never
/// written with an unknown notebook identity.
class OneNotePagesModule {
  OneNotePagesModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  /// Lists pages in [sectionId], materializing/updating their Notes rows.
  ///
  /// Returns the number of remote pages processed (including unchanged ones).
  /// A dirty local note is never overwritten: its body is left intact and its
  /// base snapshot is preserved for the merge unit.
  Future<int> pull(String sectionId, {String? notebookId}) async {
    final ctx = await _resolveSection(sectionId, notebookId);
    final remotePages = await _listPages(ctx.remoteSectionId);
    if (remotePages.isEmpty) return 0;

    final pageRows = await (db.select(
      db.oneNotePages,
    )..where((t) => t.account.equals(account))).get();
    final pagesByRemote = <String, OneNotePage>{
      for (final row in pageRows) row.remoteId: row,
    };
    final allNotes = await db.select(db.notes).get();
    final notesByRemote = <String, Note>{};
    final notesById = <String, Note>{for (final n in allNotes) n.id: n};
    for (final note in allNotes) {
      if (note.remoteId == null) continue;
      if (note.microsoftAccount != null && note.microsoftAccount != account) {
        continue;
      }
      notesByRemote.putIfAbsent(note.remoteId!, () => note);
    }

    final parents = <String, String>{};
    for (final page in remotePages) {
      final id = _text(page['id']);
      final parent = _pageRef(page['parentPage']);
      if (id.isNotEmpty && parent.isNotEmpty && parent != id) {
        parents[id] = parent;
      }
    }
    final levels = <String, int>{};

    var pulled = 0;
    for (var index = 0; index < remotePages.length; index++) {
      final page = remotePages[index];
      final remoteId = _text(page['id']);
      if (remoteId.isEmpty) continue;

      final title = _text(page['title']);
      final etag = _etag(page);
      final createdUtc = _dateUtc(page['createdDateTime']);
      final modifiedUtc = _dateUtc(page['lastModifiedDateTime']);
      final previous = pagesByRemote[remoteId];
      var note = notesByRemote[remoteId];
      if (note == null && previous?.noteId != null) {
        note = notesById[previous!.noteId];
      }
      // Soft-deleted notes belong to reconciliation, not pull.
      if (note != null && note.deletedAt != null) continue;

      final dirty = note?.dirty ?? false;
      final needsContent =
          previous == null ||
          previous.remoteHtml == null ||
          previous.etag != etag ||
          (modifiedUtc != null && previous.remoteModifiedUtc != modifiedUtc) ||
          (!dirty && previous.baseBody == null);
      String? html = previous?.remoteHtml;
      String? markdown = previous?.baseBody;
      if (needsContent) {
        html = await client.requestText(
          'GET',
          _contentPath(remoteId, page['contentUrl']),
        );
        markdown = stripLeadingTitleHeading(htmlToMarkdown(html), title);
      } else if (html != null && markdown != null && !dirty) {
        final legacyEntity = sharesNumericHtmlEntity(markdown, html);
        final legacyHeading =
            stripLeadingTitleHeading(markdown, title) != markdown;
        if (legacyEntity || legacyHeading) {
          // Legacy rows keep raw entities or the duplicate title heading while
          // the etag stays unchanged. Re-derive from cached HTML once.
          final decoded = stripLeadingTitleHeading(htmlToMarkdown(html), title);
          if (decoded != markdown) markdown = decoded;
        }
      }

      final level =
          _level(remoteId, page['level'], parents, levels) ??
          previous?.level ??
          1;
      final sortOrder =
          _order(page['order']) ?? previous?.sortOrder ?? index + 1;

      final resolvedNote = await _upsertNote(
        note: note,
        title: title,
        body: markdown ?? '',
        remoteId: remoteId,
        etag: etag,
        ctx: ctx,
        dirty: dirty,
      );
      await _upsertPageRow(
        previous: previous,
        noteId: resolvedNote.id,
        title: title,
        body: markdown,
        html: html,
        remoteId: remoteId,
        etag: etag,
        createdUtc: createdUtc,
        modifiedUtc: modifiedUtc,
        level: level,
        sortOrder: sortOrder,
        ctx: ctx,
        dirty: dirty,
      );
      notesById[resolvedNote.id] = resolvedNote;
      final savedPage =
          await (db.select(db.oneNotePages)..where(
                (t) => t.remoteId.equals(remoteId) & t.account.equals(account),
              ))
              .getSingleOrNull();
      if (savedPage != null) pagesByRemote[remoteId] = savedPage;
      pulled++;
    }

    await _linkParents(parents, pagesByRemote, notesById);
    return pulled;
  }

  /// Pulls every local leaf section (sections that are not section groups and
  /// have no child sections) belonging to [account].
  Future<int> pullAll() async {
    final sections = await (db.select(
      db.oneNoteSections,
    )..where((t) => t.account.equals(account))).get();
    final parentIds = <String>{
      for (final section in sections)
        if (section.parentGroupId != null) section.parentGroupId!,
    };
    var total = 0;
    for (final section in sections) {
      if (section.isSectionGroup || parentIds.contains(section.id)) continue;
      total += await pull(section.remoteId, notebookId: section.notebookId);
    }
    return total;
  }

  /// Pushes dirty local notes and deletes remote pages of soft-deleted notes.
  ///
  /// Creates use `POST .../pages` with `text/html`; updates use PATCH with
  /// If-Match and one refetch/retry after 412. A 404 on update clears the
  /// remote identity so a later pass can recreate the page. Returns the
  /// number of created/updated pages (deletes do not count).
  Future<int> pushDirty() async {
    final notes = await db.select(db.notes).get();
    final pageRows = await (db.select(
      db.oneNotePages,
    )..where((t) => t.account.equals(account))).get();
    final pagesByRemote = <String, OneNotePage>{
      for (final row in pageRows) row.remoteId: row,
    };
    final pagesByNote = <String, OneNotePage>{
      for (final row in pageRows)
        if (row.noteId != null) row.noteId!: row,
    };
    final folders = <String, Folder>{
      for (final f in await db.select(db.folders).get()) f.id: f,
    };
    final sections = await (db.select(
      db.oneNoteSections,
    )..where((t) => t.account.equals(account))).get();
    final notebooks = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals(account))).get();

    // A create whose response body has no id is adopted only if the page was
    // created during this push. A per-pass boundary keeps a retry from
    // matching an older page with the same title.
    final pushStartedUtc = nowMs();
    var pushed = 0;
    for (final note in notes) {
      if (note.microsoftAccount != null && note.microsoftAccount != account) {
        continue;
      }
      if (note.deletedAt != null) {
        if (note.remoteId != null) {
          await _deleteRemotePage(note, pagesByRemote[note.remoteId!]);
        }
        continue;
      }
      if (!note.dirty && note.remoteId != null) continue;

      final target = _targetFor(
        note,
        sections,
        folders,
        notebooks,
        pagesByNote[note.id],
      );
      final bodyMarkdown = stripLeadingTitleHeading(
        note.body ?? '',
        note.title,
      );
      final html = _pageHtml(note.title, bodyMarkdown);
      final pageId = note.remoteId;
      if (pageId == null || pageId.isEmpty) {
        final response = await client.requestText(
          'POST',
          '/me/onenote/sections/${Uri.encodeComponent(target.remoteSectionId)}/pages',
          body: html,
          contentType: 'text/html',
        );
        final created = await _resolveCreateResult(
          response: response,
          note: note,
          target: target,
          pushStartedUtc: pushStartedUtc,
        );
        final newId = _text(created['id']);
        await _savePushed(
          note: note,
          pageId: newId,
          etag: _etag(created),
          target: target,
          html: html,
          created: created,
          previous: pagesByNote[note.id],
        );
        pushed++;
        continue;
      }

      final patchBody = jsonEncode(<Map<String, dynamic>>[
        {'target': 'title', 'action': 'replace', 'content': note.title},
        {
          'target': 'body',
          'action': 'replace',
          'content': markdownToHtml(bodyMarkdown),
        },
      ]);
      String response;
      try {
        response = await _patchPage(pageId, patchBody, note.remoteEtag);
      } on MicrosoftGraphException catch (e) {
        if (!_isGone(e)) rethrow;
        // Remote page vanished: drop the stale identity but keep the local
        // change dirty so the next pass creates a replacement page.
        await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
          const NotesCompanion(remoteId: Value(null), remoteEtag: Value(null)),
        );
        continue;
      }
      final updated = _decodeMap(response);
      await _savePushed(
        note: note,
        pageId: pageId,
        etag: _etag(updated) ?? note.remoteEtag,
        target: target,
        html: html,
        created: updated,
        previous: pagesByRemote[pageId] ?? pagesByNote[note.id],
      );
      pushed++;
    }
    return pushed;
  }

  // --- Pull helpers ---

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

    final requestedNotebookId = notebookId;
    var resolvedNotebook = requestedNotebookId;
    if (requestedNotebookId != null) {
      final notebooks =
          await (db.select(db.oneNoteNotebooks)..where(
                (t) =>
                    t.account.equals(account) &
                    (t.id.equals(requestedNotebookId) |
                        t.remoteId.equals(requestedNotebookId)),
              ))
              .get();
      for (final nb in notebooks) {
        if (nb.id == requestedNotebookId ||
            nb.remoteId == requestedNotebookId) {
          resolvedNotebook = nb.id;
          break;
        }
      }
    }

    resolvedNotebook ??= section?.notebookId;
    if (resolvedNotebook == null || resolvedNotebook.isEmpty) {
      throw UnimplementedError(
        'OneNotePagesModule.pull: section "$sectionId" is not discovered; '
        'pass notebookId or discover sections first',
      );
    }
    return _SectionContext(
      notebookId: resolvedNotebook,
      localSectionId: section?.id ?? sectionId,
      remoteSectionId: section?.remoteId ?? sectionId,
      folderId: section?.localFolderId,
    );
  }

  Future<List<Map<String, dynamic>>> _listPages(String sectionId) async {
    var path =
        '/me/onenote/sections/${Uri.encodeComponent(sectionId)}/pages?\$select=$_pageFields';
    final pages = <Map<String, dynamic>>[];
    for (var request = 0; request < _maxListingPages; request++) {
      final body = await client.requestJson('GET', path);
      final values = body['value'];
      if (values is List) {
        pages.addAll(values.whereType<Map<String, dynamic>>());
      }
      final next = body['@odata.nextLink'];
      if (next is! String || next.isEmpty) return pages;
      path = next;
    }
    throw MicrosoftGraphException(0, 'pagination limit reached');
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
      return (await (db.select(
        db.notes,
      )..where((t) => t.id.equals(id))).getSingle());
    }
    if (dirty) {
      // Keep the dirty body/title for the pending push, but refresh the remote
      // etag: PATCH then sends the latest If-Match instead of a stale one and
      // avoids a needless 412/refetch. Notes carry no lastSyncedUtc column;
      // _upsertPageRow records that timestamp on the page row.
      if (note.remoteEtag != etag) {
        await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
          NotesCompanion(remoteEtag: Value(etag)),
        );
        return (await (db.select(
          db.notes,
        )..where((t) => t.id.equals(note.id))).getSingle());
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
    return (await (db.select(
      db.notes,
    )..where((t) => t.id.equals(note.id))).getSingle());
  }

  Future<void> _upsertPageRow({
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
      return;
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
      return;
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
  }

  Future<void> _linkParents(
    Map<String, String> parents,
    Map<String, OneNotePage> pagesByRemote,
    Map<String, Note> notesById,
  ) async {
    for (final entry in parents.entries) {
      final parentPage = pagesByRemote[entry.value];
      final childPage = pagesByRemote[entry.key];
      final parentNoteId = parentPage?.noteId;
      final childNoteId = childPage?.noteId;
      if (parentNoteId == null ||
          childNoteId == null ||
          parentNoteId == childNoteId ||
          !notesById.containsKey(parentNoteId) ||
          !notesById.containsKey(childNoteId)) {
        continue;
      }
      final exists =
          await (db.select(db.noteLinks)..where(
                (t) =>
                    t.fromNoteId.equals(parentNoteId) &
                    t.toNoteId.equals(childNoteId),
              ))
              .getSingleOrNull();
      if (exists != null) continue;
      await db
          .into(db.noteLinks)
          .insert(
            NoteLinksCompanion.insert(
              fromNoteId: parentNoteId,
              toNoteId: childNoteId,
            ),
          );
    }
  }

  // --- Push helpers ---

  _PushTarget _targetFor(
    Note note,
    List<OneNoteSection> sections,
    Map<String, Folder> folders,
    List<OneNoteNotebook> notebooks,
    OneNotePage? linkedPage,
  ) {
    String? localNotebook(String? value) {
      if (value == null) return null;
      for (final nb in notebooks) {
        if (nb.id == value || nb.remoteId == value) return nb.id;
      }
      return value;
    }

    String? remoteId = note.onenoteSectionId;
    String? notebookId = localNotebook(note.onenoteNotebookId);
    if (note.folderId != null) {
      final folder = folders[note.folderId!];
      remoteId = folder?.onenoteSectionId ?? remoteId;
      notebookId = localNotebook(folder?.onenoteNotebookId) ?? notebookId;
    }
    OneNoteSection? matching;
    for (final section in sections) {
      if (linkedPage != null &&
          (section.id == linkedPage.sectionId ||
              section.remoteId == linkedPage.sectionId) &&
          remoteId == null) {
        matching = section;
        break;
      }
      if (remoteId != null &&
          (section.remoteId == remoteId || section.id == remoteId)) {
        matching = section;
        break;
      }
      if (note.folderId != null && section.localFolderId == note.folderId) {
        matching = section;
        break;
      }
    }
    if (matching != null) {
      return _PushTarget(
        notebookId: notebookId ?? matching.notebookId,
        localSectionId: matching.id,
        remoteSectionId: matching.remoteId,
      );
    }
    if (remoteId != null && remoteId.isNotEmpty) {
      return _PushTarget(
        notebookId:
            notebookId ?? localNotebook(linkedPage?.notebookId) ?? account,
        localSectionId: linkedPage?.sectionId ?? remoteId,
        remoteSectionId: remoteId,
      );
    }
    for (final section in sections) {
      if (!section.isSectionGroup) {
        return _PushTarget(
          notebookId: notebookId ?? section.notebookId,
          localSectionId: section.id,
          remoteSectionId: section.remoteId,
        );
      }
    }
    throw StateError(
      'OneNotePagesModule.pushDirty: no OneNote section for note ${note.id}',
    );
  }

  /// Resolves the identity of a page created by POST.
  ///
  /// Graph normally returns the new page as JSON. When it does not, the
  /// request client exposes only the response body (no Location/self headers),
  /// so a self link in the body is used first, then a metadata-only listing of
  /// the section. A just-created page has a createdDateTime at or after
  /// [pushStartedUtc]; exactly one page matching that time and the note title
  /// is safe to adopt. Zero or several matches stay ambiguous: adopting an
  /// arbitrary page would strand the note and a retry could silently add
  /// another page, so leave the note dirty and fail explicitly instead.
  Future<Map<String, dynamic>> _resolveCreateResult({
    required String response,
    required Note note,
    required _PushTarget target,
    required int pushStartedUtc,
  }) async {
    final body = _decodeMap(response);
    if (_text(body['id']).isNotEmpty) return body;
    final selfId = _idFromLink(body['self']) ?? _idFromLink(body['@odata.id']);
    if (selfId != null && selfId.isNotEmpty) {
      return <String, dynamic>{...body, 'id': selfId};
    }

    final candidates = <Map<String, dynamic>>[];
    for (final page in await _listPages(target.remoteSectionId)) {
      if (_text(page['id']).isEmpty || _text(page['title']) != note.title) {
        continue;
      }
      final createdUtc = _dateUtc(page['createdDateTime']);
      if (createdUtc != null && createdUtc >= pushStartedUtc) {
        candidates.add(page);
      }
    }
    if (candidates.length == 1) return candidates.single;
    throw MicrosoftGraphException(
      0,
      candidates.isEmpty
          ? 'create page response missing id and no page created in section'
          : 'create page response missing id and ${candidates.length} pages match',
    );
  }

  static String? _idFromLink(Object? value) {
    final link = _text(value);
    if (link.isEmpty) return null;
    final segment = link.split('?').first.split('/').last;
    if (segment.isEmpty) return null;
    try {
      return Uri.decodeComponent(segment);
    } on FormatException {
      return segment;
    }
  }

  Future<String> _patchPage(String pageId, String body, String? etag) async {
    final path = '/me/onenote/pages/${Uri.encodeComponent(pageId)}/content';
    Future<String> send(String? tag) => client.requestText(
      'PATCH',
      path,
      body: body,
      contentType: 'application/json',
      headers: tag == null || tag.isEmpty ? null : {'If-Match': tag},
    );
    try {
      return await send(etag);
    } on MicrosoftGraphException catch (e) {
      if (e.status != 412) rethrow;
      final meta = await client.requestJson(
        'GET',
        '/me/onenote/pages/${Uri.encodeComponent(pageId)}',
      );
      return send(_etag(meta) ?? etag);
    }
  }

  // Both child tables reference OneNotePages.id without ON DELETE CASCADE,
  // and foreign_keys are enabled: the parent row may only be removed after
  // its children are gone. On remote-id replacement children are moved to the
  // new row instead so tags and resources survive the identity change.
  Future<void> _removePageChildren(String pageId) async {
    await (db.delete(
      db.oneNotePageTags,
    )..where((t) => t.pageId.equals(pageId))).go();
    await (db.delete(
      db.oneNoteResources,
    )..where((t) => t.pageId.equals(pageId))).go();
  }

  Future<void> _reparentPageChildren(String fromId, String toId) async {
    await (db.update(db.oneNotePageTags)..where((t) => t.pageId.equals(fromId)))
        .write(OneNotePageTagsCompanion(pageId: Value(toId)));
    await (db.update(db.oneNoteResources)
          ..where((t) => t.pageId.equals(fromId)))
        .write(OneNoteResourcesCompanion(pageId: Value(toId)));
  }

  Future<void> _savePushed({
    required Note note,
    required String pageId,
    required String? etag,
    required _PushTarget target,
    required String html,
    required Map<String, dynamic> created,
    required OneNotePage? previous,
  }) async {
    final now = nowMs();
    await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
      NotesCompanion(
        remoteId: Value(pageId),
        remoteEtag: Value(etag),
        microsoftAccount: Value(account),
        onenoteNotebookId: Value(target.notebookId),
        onenoteSectionId: Value(target.remoteSectionId),
        dirty: const Value(false),
        updatedAt: Value(now),
      ),
    );
    final createdUtc =
        _dateUtc(created['createdDateTime']) ?? previous?.remoteCreatedUtc;
    final modifiedUtc =
        _dateUtc(created['lastModifiedDateTime']) ??
        previous?.remoteModifiedUtc;
    final companion = OneNotePagesCompanion(
      noteId: Value(note.id),
      notebookId: Value(target.notebookId),
      sectionId: Value(target.localSectionId),
      etag: Value(etag),
      baseTitle: Value(note.title),
      baseBody: Value(note.body ?? ''),
      remoteHtml: Value(html),
      remoteCreatedUtc: Value(createdUtc),
      remoteModifiedUtc: Value(modifiedUtc),
      lastSyncedUtc: Value(now),
    );
    if (previous == null) {
      await db
          .into(db.oneNotePages)
          .insert(
            OneNotePagesCompanion.insert(
              id: newId(),
              noteId: Value(note.id),
              account: account,
              notebookId: target.notebookId,
              sectionId: target.localSectionId,
              remoteId: pageId,
              level: const Value(1),
              sortOrder: Value(_order(created['order']) ?? 0),
              etag: Value(etag),
              baseTitle: Value(note.title),
              baseBody: Value(note.body ?? ''),
              remoteHtml: Value(html),
              remoteCreatedUtc: Value(createdUtc),
              remoteModifiedUtc: Value(modifiedUtc),
              lastSyncedUtc: Value(now),
            ),
          );
      return;
    }
    if (previous.remoteId != pageId) {
      // The old page row belongs to a remote page that is gone; replacing it
      // avoids two rows claiming the same new remote id. Insert the new parent
      // first, reparent its children, then delete the old parent so every
      // foreign key check passes inside this one transaction.
      final newRowId = newId();
      await db.transaction(() async {
        await db
            .into(db.oneNotePages)
            .insert(
              OneNotePagesCompanion.insert(
                id: newRowId,
                noteId: Value(note.id),
                account: account,
                notebookId: target.notebookId,
                sectionId: target.localSectionId,
                remoteId: pageId,
                level: Value(previous.level),
                sortOrder: Value(previous.sortOrder),
                etag: Value(etag),
                baseTitle: Value(note.title),
                baseBody: Value(note.body ?? ''),
                remoteHtml: Value(html),
                remoteCreatedUtc: Value(createdUtc),
                remoteModifiedUtc: Value(modifiedUtc),
                lastSyncedUtc: Value(now),
              ),
            );
        await _reparentPageChildren(previous.id, newRowId);
        await (db.delete(
          db.oneNotePages,
        )..where((t) => t.id.equals(previous.id))).go();
      });
      return;
    }
    await (db.update(
      db.oneNotePages,
    )..where((t) => t.id.equals(previous.id))).write(companion);
  }

  Future<void> _deleteRemotePage(Note note, OneNotePage? page) async {
    final remoteId = note.remoteId!;
    try {
      await client.requestJson(
        'DELETE',
        '/me/onenote/pages/${Uri.encodeComponent(remoteId)}',
      );
    } on MicrosoftGraphException catch (e) {
      if (!_isGone(e)) rethrow;
    }
    await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
      const NotesCompanion(remoteId: Value(null), remoteEtag: Value(null)),
    );
    final linked =
        page ??
        await (db.select(db.oneNotePages)..where(
              (t) => t.remoteId.equals(remoteId) & t.account.equals(account),
            ))
            .getSingleOrNull();
    if (linked != null) {
      await db.transaction(() async {
        await _removePageChildren(linked.id);
        await (db.delete(
          db.oneNotePages,
        )..where((t) => t.id.equals(linked.id))).go();
      });
    }
  }

  // --- Value helpers ---

  static String _pageHtml(String title, String markdown) =>
      '<html><head><title>${_escape(title)}</title></head>'
      '<body>${markdownToHtml(markdown)}</body></html>';

  static String _escape(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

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

  static String _pageRef(Object? value) {
    if (value is Map<String, dynamic>) return _text(value['id']);
    return _text(value);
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

  static int? _level(
    String remoteId,
    Object? remoteLevel,
    Map<String, String> parents,
    Map<String, int> cache,
  ) {
    final direct = _order(remoteLevel);
    if (direct != null) {
      if (direct < 1) return 1;
      if (direct > 3) return 3;
      return direct;
    }
    final cached = cache[remoteId];
    if (cached != null) return cached;
    var level = 1;
    var current = remoteId;
    final seen = <String>{remoteId};
    while (level < 3) {
      final parent = parents[current];
      if (parent == null || !seen.add(parent)) break;
      current = parent;
      level++;
    }
    cache[remoteId] = level;
    return level;
  }

  static Map<String, dynamic> _decodeMap(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      return const <String, dynamic>{};
    }
    return const <String, dynamic>{};
  }

  static bool _isGone(MicrosoftGraphException e) =>
      e.isNotFound ||
      e.isGone ||
      e.message.toLowerCase().contains('itemnotfound') ||
      e.message.toLowerCase().contains('not found');
}
