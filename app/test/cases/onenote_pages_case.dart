import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/pages.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

const String account = 'acct@example.com';
const String nbLocal = 'nb-local';
const String secLocal = 'sec-local';

class FakePageCall {
  const FakePageCall({
    required this.method,
    required this.path,
    required this.body,
    required this.contentType,
    required this.headers,
  });

  final String method;
  final String path;
  final String? body;
  final String? contentType;
  final Map<String, String>? headers;
}

/// Scripted fake Graph page server. Content GETs are counted so the etag
/// short-circuit can be asserted; all mutations are recorded for inspection.
class FakeOneNotePagesServer implements MicrosoftGraphRequestClient {
  FakeOneNotePagesServer() {
    pages = {
      'sec-1': [
        {
          'id': 'page-1',
          'title': 'Alpha',
          'level': 1,
          'order': 1,
          'createdDateTime': '2025-01-01T10:00:00Z',
          'lastModifiedDateTime': '2025-01-02T10:00:00Z',
          '@odata.etag': 'etag-1',
          'contentUrl': '/me/onenote/pages/page-1/content',
        },
        {
          'id': 'page-2',
          'title': 'Beta',
          'level': 2,
          'order': 2,
          'createdDateTime': '2025-02-01T10:00:00Z',
          'lastModifiedDateTime': '2025-02-02T10:00:00Z',
          '@odata.etag': 'etag-2',
          'parentPage': {'id': 'page-1'},
          'contentUrl': '/me/onenote/pages/page-2/content',
        },
      ],
      'sec-2': [
        {
          'id': 'page-3',
          'title': 'Gamma',
          'level': 1,
          'order': 1,
          'createdDateTime': '2025-03-01T10:00:00Z',
          'lastModifiedDateTime': '2025-03-02T10:00:00Z',
          '@odata.etag': 'etag-3',
        },
      ],
      'sec-child-remote': <Map<String, dynamic>>[],
    };
    html = {
      'page-1':
          '<html><head><title>Alpha</title></head>'
          '<body><p>Alpha body</p></body></html>',
      'page-2': '<p>Beta body <strong>x</strong></p>',
      'page-3': '<p>Gamma body</p>',
    };
  }

  late Map<String, List<Map<String, dynamic>>> pages;
  late Map<String, String> html;

  final List<FakePageCall> calls = <FakePageCall>[];
  final List<String> contentGets = <String>[];
  bool failFirstPatch = false;
  bool patchGone = false;
  bool deleteGone = false;
  bool _failedOnce = false;
  String metaEtag = 'etag-refetched';

  /// When set, POST succeeds on the server but its response has no id; the
  /// created page is appended to the target section's listing so the module
  /// has to adopt it from metadata.
  String? createdWithoutIdPageId;

  int get contentGetCount => contentGets.length;
  List<FakePageCall> get patches => calls
      .where((c) => c.method == 'PATCH' && c.path.endsWith('/content'))
      .toList();
  List<FakePageCall> get creates => calls
      .where((c) => c.method == 'POST' && c.path.endsWith('/pages'))
      .toList();
  List<FakePageCall> get deletes =>
      calls.where((c) => c.method == 'DELETE').toList();
  String get lastPatchBody => patches.isEmpty ? '' : (patches.last.body ?? '');

  static String _base(String path) => path.split('?').first;
  static String _pageId(String path) => path.split('/')[4];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add(
      FakePageCall(
        method: method,
        path: path,
        body: body == null ? null : jsonEncode(body),
        contentType: 'application/json',
        headers: headers,
      ),
    );
    final base = _base(path);
    if (method == 'GET' &&
        base.startsWith('/me/onenote/sections/') &&
        base.endsWith('/pages')) {
      final sectionId = base.split('/')[4];
      return {'value': pages[sectionId] ?? <Map<String, dynamic>>[]};
    }
    if (method == 'GET' && base.startsWith('/me/onenote/pages/')) {
      return {'@odata.etag': metaEtag};
    }
    if (method == 'DELETE') {
      if (deleteGone) {
        throw MicrosoftGraphException(404, 'ErrorItemNotFound');
      }
      return <String, dynamic>{};
    }
    return <String, dynamic>{};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    calls.add(
      FakePageCall(
        method: method,
        path: path,
        body: body,
        contentType: contentType,
        headers: headers,
      ),
    );
    final base = _base(path);
    if (method == 'GET' && base.startsWith('/me/onenote/pages/')) {
      final id = _pageId(base);
      contentGets.add(id);
      return html[id] ?? '';
    }
    if (method == 'POST' && base.endsWith('/pages')) {
      final adoptedId = createdWithoutIdPageId;
      if (adoptedId != null) {
        final sectionId = base.split('/')[4];
        final title =
            RegExp(r'<title>(.*?)</title>').firstMatch(body ?? '')?.group(1) ??
            '';
        (pages[sectionId] ??= <Map<String, dynamic>>[]).add({
          'id': adoptedId,
          'title': title,
          'level': 1,
          'order': 2,
          'createdDateTime': DateTime.now().toUtc().toIso8601String(),
          '@odata.etag': 'etag-adopted',
        });
        return jsonEncode({'@odata.etag': 'etag-in-response'});
      }
      return jsonEncode({'id': 'page-created', '@odata.etag': 'etag-created'});
    }
    if (method == 'PATCH' && base.endsWith('/content')) {
      if (patchGone) {
        throw MicrosoftGraphException(404, 'ErrorItemNotFound');
      }
      if (failFirstPatch &&
          !_failedOnce &&
          headers?['If-Match'] == 'etag-old') {
        _failedOnce = true;
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return jsonEncode({'@odata.etag': 'etag-updated'});
    }
    return '';
  }
}

Future<void> seedHierarchy(AppDatabase db) async {
  await db
      .into(db.oneNoteNotebooks)
      .insert(
        OneNoteNotebooksCompanion.insert(
          id: nbLocal,
          account: account,
          remoteId: 'nb-remote',
        ),
      );
  await db
      .into(db.oneNoteSections)
      .insert(
        OneNoteSectionsCompanion.insert(
          id: secLocal,
          account: account,
          notebookId: nbLocal,
          remoteId: 'sec-1',
          displayName: const Value('Notes'),
          localFolderId: const Value('f1'),
        ),
      );
  await db
      .into(db.folders)
      .insert(
        FoldersCompanion.insert(
          id: 'f1',
          name: 'Notes',
          createdAt: 1,
          updatedAt: 1,
          microsoftAccount: Value(account),
          onenoteNotebookId: const Value('nb-remote'),
          onenoteSectionId: const Value('sec-1'),
        ),
      );
}

Future<Note> noteById(AppDatabase db, String id) =>
    (db.select(db.notes)..where((t) => t.id.equals(id))).getSingle();

Future<OneNotePage?> pageByRemote(AppDatabase db, String remoteId) =>
    (db.select(db.oneNotePages)..where(
          (t) => t.remoteId.equals(remoteId) & t.account.equals(account),
        ))
        .getSingleOrNull();

/// Attaches one tag and one resource to a page row. Both tables have an FK
/// to OneNotePages.id with no cascade, so they expose delete-integrity bugs.
Future<void> seedPageChildren(AppDatabase db, String pageId) async {
  await db
      .into(db.oneNotePageTags)
      .insert(
        OneNotePageTagsCompanion.insert(
          id: 'tag-$pageId',
          pageId: pageId,
          tag: 'important',
        ),
      );
  await db
      .into(db.oneNoteResources)
      .insert(
        OneNoteResourcesCompanion.insert(
          id: 'res-$pageId',
          pageId: pageId,
          remoteId: Value('remote-$pageId'),
        ),
      );
}

Future<List<OneNotePageTag>> pageTags(AppDatabase db) =>
    db.select(db.oneNotePageTags).get();

Future<List<OneNoteResource>> pageResources(AppDatabase db) =>
    db.select(db.oneNoteResources).get();

void main() {
  test('pull creates notes and page metadata with base snapshot', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    final fake = FakeOneNotePagesServer();

    final pulled = await OneNotePagesModule(
      db,
      fake,
      account,
    ).pull('sec-1', notebookId: nbLocal);
    expect(pulled, 2);
    expect(fake.calls.first.path, contains(r'$select='));
    expect(fake.calls.first.path, contains('level'));
    expect(fake.calls.first.path, contains('contentUrl'));

    final alpha = await pageByRemote(db, 'page-1');
    expect(alpha, isNotNull);
    expect(alpha!.noteId, isNotNull);
    expect(alpha.level, 1);
    expect(alpha.sortOrder, 1);
    expect(
      alpha.remoteCreatedUtc,
      DateTime.utc(2025, 1, 1, 10).millisecondsSinceEpoch,
    );
    expect(
      alpha.remoteModifiedUtc,
      DateTime.utc(2025, 1, 2, 10).millisecondsSinceEpoch,
    );
    expect(alpha.etag, 'etag-1');
    expect(alpha.baseTitle, 'Alpha');
    expect(alpha.baseBody, contains('Alpha body'));
    expect(alpha.remoteHtml, contains('<p>Alpha body</p>'));
    expect(alpha.lastSyncedUtc, isNotNull);

    final alphaNote = await noteById(db, alpha.noteId!);
    expect(alphaNote.title, 'Alpha');
    expect(alphaNote.body, contains('Alpha body'));
    expect(alphaNote.folderId, 'f1');
    expect(alphaNote.remoteId, 'page-1');
    expect(alphaNote.dirty, false);
    expect(alphaNote.microsoftAccount, account);

    final beta = await pageByRemote(db, 'page-2');
    expect(beta!.level, 2);
    expect(beta.sortOrder, 2);
    final links = await db.select(db.noteLinks).get();
    expect(links, hasLength(1));
    expect(links.first.fromNoteId, alpha.noteId);
    expect(links.first.toNoteId, beta.noteId);
  });

  test('unchanged pull short-circuits content fetch and DB writes', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    final fake = FakeOneNotePagesServer();
    final module = OneNotePagesModule(db, fake, account);

    expect(await module.pull('sec-1', notebookId: nbLocal), 2);
    final before = await pageByRemote(db, 'page-1');
    final gets = fake.contentGetCount;
    expect(gets, 2);

    expect(await module.pull('sec-1', notebookId: nbLocal), 2);
    expect(fake.contentGetCount, gets);
    final after = await pageByRemote(db, 'page-1');
    expect(after!.lastSyncedUtc, before!.lastSyncedUtc);
    expect(after.baseBody, before.baseBody);
  });

  test('dirty local note wins on pull and its body is pushed', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-dirty',
            title: const Value('Local title'),
            body: const Value('Local body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-1'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: Value(account),
            onenoteNotebookId: const Value(nbLocal),
            onenoteSectionId: const Value('sec-1'),
          ),
        );
    final fake = FakeOneNotePagesServer()
      ..pages['sec-1'] = [
        {
          'id': 'page-1',
          'title': 'Remote title',
          'level': 1,
          'order': 1,
          '@odata.etag': 'etag-new',
          'lastModifiedDateTime': '2025-01-02T10:00:00Z',
        },
      ]
      ..html['page-1'] = '<p>Remote body</p>';
    final module = OneNotePagesModule(db, fake, account);

    await module.pull('sec-1', notebookId: nbLocal);
    var note = await noteById(db, 'n-dirty');
    expect(note.title, 'Local title');
    expect(note.body, 'Local body');
    expect(note.dirty, true);

    expect(await module.pushDirty(), 1);
    expect(fake.patches, hasLength(1));
    expect(fake.lastPatchBody, contains('Local body'));
    expect(fake.lastPatchBody, contains('Local title'));
    note = await noteById(db, 'n-dirty');
    expect(note.dirty, false);
    expect(note.remoteEtag, 'etag-updated');
    final page = await pageByRemote(db, 'page-1');
    expect(page!.baseTitle, 'Local title');
    expect(page.baseBody, 'Local body');
  });

  test('push creates page with text/html and stores base snapshot', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-create',
            folderId: const Value('f1'),
            title: const Value('Created'),
            body: const Value('**new** body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    final fake = FakeOneNotePagesServer();

    expect(await OneNotePagesModule(db, fake, account).pushDirty(), 1);
    expect(fake.creates, hasLength(1));
    expect(fake.creates.first.contentType, 'text/html');
    expect(fake.creates.first.body, contains('Created'));
    expect(fake.creates.first.body, contains('<strong>new</strong>'));

    final note = await noteById(db, 'n-create');
    expect(note.remoteId, 'page-created');
    expect(note.remoteEtag, 'etag-created');
    expect(note.dirty, false);
    final page = await pageByRemote(db, 'page-created');
    expect(page!.noteId, note.id);
    expect(page.baseTitle, 'Created');
    expect(page.baseBody, '**new** body');
    expect(page.remoteHtml, contains('<strong>new</strong>'));
    expect(page.sectionId, secLocal);
    expect(page.notebookId, nbLocal);
  });

  test('push retries a 412 once with the refetched etag', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-conflict',
            title: const Value('Conflict'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-existing'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: Value(account),
          ),
        );
    final fake = FakeOneNotePagesServer()..failFirstPatch = true;

    expect(await OneNotePagesModule(db, fake, account).pushDirty(), 1);
    expect(fake.patches, hasLength(2));
    expect(fake.patches.first.headers?['If-Match'], 'etag-old');
    expect(fake.patches.last.headers?['If-Match'], 'etag-refetched');
    expect(
      fake.calls.any(
        (c) => c.method == 'GET' && c.path == '/me/onenote/pages/page-existing',
      ),
      isTrue,
    );
    final note = await noteById(db, 'n-conflict');
    expect(note.remoteEtag, 'etag-updated');
    expect(note.dirty, false);
  });

  test('404 on update treats the remote page as gone', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-gone',
            title: const Value('Gone remote'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-gone'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: Value(account),
          ),
        );
    final fake = FakeOneNotePagesServer()..patchGone = true;

    expect(await OneNotePagesModule(db, fake, account).pushDirty(), 0);
    final note = await noteById(db, 'n-gone');
    expect(note.remoteId, isNull);
    expect(note.remoteEtag, isNull);
    expect(note.dirty, true);
  });

  test('soft-deleted note deletes remote page and tolerates 404', () async {
    for (final gone in <bool>[false, true]) {
      final db = newTestDb();
      addTearDown(db.close);
      await seedHierarchy(db);
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n-deleted',
              title: const Value('Deleted'),
              body: const Value('Body'),
              createdAt: 1,
              updatedAt: 1,
              deletedAt: const Value(10),
              remoteId: const Value('page-del'),
              remoteEtag: const Value('etag-del'),
              microsoftAccount: Value(account),
            ),
          );
      await db
          .into(db.oneNotePages)
          .insert(
            OneNotePagesCompanion.insert(
              id: 'p-deleted',
              noteId: const Value('n-deleted'),
              account: account,
              notebookId: nbLocal,
              sectionId: secLocal,
              remoteId: 'page-del',
            ),
          );
      final fake = FakeOneNotePagesServer()..deleteGone = gone;

      expect(await OneNotePagesModule(db, fake, account).pushDirty(), 0);
      expect(fake.deletes, hasLength(1));
      expect(fake.deletes.first.path, '/me/onenote/pages/page-del');
      final note = await noteById(db, 'n-deleted');
      expect(note.remoteId, isNull);
      expect(await pageByRemote(db, 'page-del'), isNull);
    }
  });

  test('subpage level, order and parent link survive an edit push', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    final fake = FakeOneNotePagesServer();
    final module = OneNotePagesModule(db, fake, account);
    await module.pull('sec-1', notebookId: nbLocal);

    final child = await (db.select(
      db.notes,
    )..where((t) => t.title.equals('Beta'))).getSingle();
    await (db.update(db.notes)..where((t) => t.id.equals(child.id))).write(
      const NotesCompanion(body: Value('Edited child'), dirty: Value(true)),
    );
    final pushed = await module.pushDirty();
    expect(pushed, 1);

    final childPage = await pageByRemote(db, 'page-2');
    expect(childPage!.level, 2);
    expect(childPage.sortOrder, 2);
    expect(childPage.baseBody, 'Edited child');
    final links = await db.select(db.noteLinks).get();
    expect(links, hasLength(1));
    expect(links.first.toNoteId, child.id);
  });

  test('pullAll iterates local leaf sections only', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'sec-local-2',
            account: account,
            notebookId: nbLocal,
            remoteId: 'sec-2',
          ),
        );
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'grp-local',
            account: account,
            notebookId: nbLocal,
            remoteId: 'grp-remote',
            isSectionGroup: const Value(true),
          ),
        );
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'sec-child',
            account: account,
            notebookId: nbLocal,
            remoteId: 'sec-child-remote',
            parentGroupId: const Value('grp-local'),
          ),
        );
    final fake = FakeOneNotePagesServer();

    expect(await OneNotePagesModule(db, fake, account).pullAll(), 3);
    expect(
      fake.calls.any(
        (c) => c.path.startsWith('/me/onenote/sections/sec-1/pages'),
      ),
      isTrue,
      reason: fake.calls.map((c) => c.path).join(' | '),
    );
    expect(
      fake.calls.any(
        (c) => c.path.startsWith('/me/onenote/sections/sec-2/pages'),
      ),
      isTrue,
    );
    expect(fake.calls.any((c) => c.path.contains('grp-remote')), isFalse);
  });

  test('create without id adopts the single fresh listed page once', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-adopt',
            folderId: const Value('f1'),
            title: const Value('Orphaned'),
            body: const Value('adopted body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    final fake = FakeOneNotePagesServer()
      ..createdWithoutIdPageId = 'page-adopted';
    final module = OneNotePagesModule(db, fake, account);

    expect(await module.pushDirty(), 1);
    expect(fake.creates, hasLength(1));
    expect(fake.pages['sec-1'], hasLength(3));
    final note = await noteById(db, 'n-adopt');
    expect(note.remoteId, 'page-adopted');
    expect(note.remoteEtag, 'etag-adopted');
    expect(note.dirty, false);
    final page = await pageByRemote(db, 'page-adopted');
    expect(page, isNotNull);
    expect(page!.noteId, note.id);
    expect(page.baseTitle, 'Orphaned');
    expect(page.baseBody, 'adopted body');

    expect(await module.pushDirty(), 0);
    expect(fake.creates, hasLength(1));
    expect(fake.pages['sec-1'], hasLength(3));
  });

  test('soft delete removes page children before the page row', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-del-children',
            title: const Value('Deleted with children'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            deletedAt: const Value(10),
            remoteId: const Value('page-del-children'),
            microsoftAccount: Value(account),
          ),
        );
    await db
        .into(db.oneNotePages)
        .insert(
          OneNotePagesCompanion.insert(
            id: 'p-del-children',
            noteId: const Value('n-del-children'),
            account: account,
            notebookId: nbLocal,
            sectionId: secLocal,
            remoteId: 'page-del-children',
          ),
        );
    await seedPageChildren(db, 'p-del-children');
    final fake = FakeOneNotePagesServer();

    expect(await OneNotePagesModule(db, fake, account).pushDirty(), 0);
    expect(fake.deletes, hasLength(1));
    expect(await pageByRemote(db, 'page-del-children'), isNull);
    expect(await pageTags(db), isEmpty);
    expect(await pageResources(db), isEmpty);
  });

  test('remote id replacement reparents page children', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-replace',
            title: const Value('Replace'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-old'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: Value(account),
          ),
        );
    await db
        .into(db.oneNotePages)
        .insert(
          OneNotePagesCompanion.insert(
            id: 'p-old',
            noteId: const Value('n-replace'),
            account: account,
            notebookId: nbLocal,
            sectionId: secLocal,
            remoteId: 'page-old',
            level: const Value(2),
            sortOrder: const Value(7),
          ),
        );
    await seedPageChildren(db, 'p-old');
    final fake = FakeOneNotePagesServer()..patchGone = true;
    final module = OneNotePagesModule(db, fake, account);

    expect(await module.pushDirty(), 0);
    expect(await module.pushDirty(), 1);

    final note = await noteById(db, 'n-replace');
    expect(note.remoteId, 'page-created');
    expect(note.dirty, false);
    final oldPage = await (db.select(
      db.oneNotePages,
    )..where((t) => t.id.equals('p-old'))).getSingleOrNull();
    expect(oldPage, isNull);
    final page = await pageByRemote(db, 'page-created');
    expect(page, isNotNull);
    expect(page!.level, 2);
    expect(page.sortOrder, 7);
    final tags = await pageTags(db);
    expect(tags, hasLength(1));
    expect(tags.first.pageId, page.id);
    final resources = await pageResources(db);
    expect(resources, hasLength(1));
    expect(resources.first.pageId, page.id);
  });

  test('dirty pull refreshes etag while preserving the local body', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-dirty-etag',
            title: const Value('Local title'),
            body: const Value('Local body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-1'),
            remoteEtag: const Value('etag-stale'),
            microsoftAccount: Value(account),
          ),
        );
    final fake = FakeOneNotePagesServer()
      ..pages['sec-1'] = [
        {
          'id': 'page-1',
          'title': 'Remote title',
          'level': 1,
          'order': 1,
          '@odata.etag': 'etag-fresh',
          'lastModifiedDateTime': '2025-01-02T10:00:00Z',
        },
      ];
    final module = OneNotePagesModule(db, fake, account);

    expect(await module.pull('sec-1', notebookId: nbLocal), 1);
    var note = await noteById(db, 'n-dirty-etag');
    expect(note.title, 'Local title');
    expect(note.body, 'Local body');
    expect(note.remoteEtag, 'etag-fresh');
    expect(note.dirty, true);

    expect(await module.pushDirty(), 1);
    expect(fake.patches, hasLength(1));
    expect(fake.patches.first.headers?['If-Match'], 'etag-fresh');
    note = await noteById(db, 'n-dirty-etag');
    expect(note.remoteEtag, 'etag-updated');
    expect(note.body, 'Local body');
  });

  test('account A pull, pullAll and pushDirty ignore account B data', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedHierarchy(db);
    const other = 'other@example.com';
    await db
        .into(db.oneNoteNotebooks)
        .insert(
          OneNoteNotebooksCompanion.insert(
            id: 'nb-b',
            account: other,
            remoteId: 'nb-b-remote',
          ),
        );
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'sec-b',
            account: other,
            notebookId: 'nb-b',
            remoteId: 'sec-b-remote',
            displayName: const Value('B notes'),
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-b',
            title: const Value('B note'),
            body: const Value('B body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-1'),
            remoteEtag: const Value('etag-b'),
            microsoftAccount: Value(other),
          ),
        );
    await db
        .into(db.oneNotePages)
        .insert(
          OneNotePagesCompanion.insert(
            id: 'p-b',
            noteId: const Value('n-b'),
            account: other,
            notebookId: 'nb-b',
            sectionId: 'sec-b',
            remoteId: 'page-1',
            baseTitle: const Value('B note'),
            baseBody: const Value('B body'),
            etag: const Value('etag-b'),
          ),
        );
    final fake = FakeOneNotePagesServer();
    final module = OneNotePagesModule(db, fake, account);

    expect(await module.pull('sec-1', notebookId: nbLocal), 2);
    final alpha = await pageByRemote(db, 'page-1');
    expect(alpha!.account, account);
    expect(alpha.noteId, isNot('n-b'));
    final bNote = await noteById(db, 'n-b');
    expect(bNote.title, 'B note');
    expect(bNote.dirty, true);
    final bPage = await (db.select(
      db.oneNotePages,
    )..where((t) => t.id.equals('p-b'))).getSingle();
    expect(bPage.baseTitle, 'B note');

    expect(await module.pullAll(), 2);
    expect(fake.calls.any((c) => c.path.contains('sec-b-remote')), isFalse);

    expect(await module.pushDirty(), 0);
    expect(fake.creates, isEmpty);
    expect(fake.patches, isEmpty);
    expect((await noteById(db, 'n-b')).dirty, true);
  });
}
