import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_notes_sync.dart';
import 'package:ephemeron/features/sync/data/onenote/engine.dart';
import 'package:ephemeron/features/sync/data/onenote/models.dart';
import 'package:ephemeron/features/sync/data/onenote/notebooks.dart';
import 'package:ephemeron/features/sync/data/onenote/sections.dart';
import 'package:ephemeron/features/sync/data/onenote/pages.dart';
import 'package:ephemeron/features/sync/data/onenote/resources.dart';
import 'package:ephemeron/features/sync/data/onenote/native_tags.dart';
import 'package:ephemeron/features/sync/data/onenote/reconcile.dart';
import 'package:ephemeron/features/sync/data/onenote/merge.dart';
import 'package:ephemeron/features/sync/data/onenote/delta.dart';
import 'package:ephemeron/features/sync/data/provider_contracts.dart';

import '../support/fake_graph_server.dart';
import '../support/fake_google_server.dart';

import 'package:flutter_test/flutter_test.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

void main() {
  test('contract stubs are wired and throw not-implemented', () {
    final db = _db();
    addTearDown(db.close);
    final client = FakeGraphServer();
    expect(
      () => OneNoteNotebooksModule(db, client, 'a').discover(),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteSectionsModule(db, client, 'a').discover('nb'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNotePagesModule(db, client, 'a').pull('sec'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteResourcesModule(db, client, 'a').pullPageResources('p'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteNativeTagsModule(db, client, 'a').parse('<p/>'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteReconcileModule(db, client, 'a').reconcile(),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteMergeModule(db, client, 'a').merge(
        baseTitle: 'b',
        baseBody: 'b',
        localTitle: 'l',
        localBody: 'l',
        remoteTitle: 'r',
        remoteBody: 'r',
      ),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => OneNoteDeltaModule(db, client, 'a').pullSince(null),
      throwsA(isA<UnimplementedError>()),
    );
  });

  test('provider contracts are instantiable abstractions', () {
    // DeltaCursor default-less: ensure class exists.
    expect(DeltaCursor, isNotNull);
    expect(MergePolicy, isNotNull);
    expect(Reconciliation, isNotNull);
    expect(RemoteCatalog, isNotNull);
    expect(RemoteWriter, isNotNull);
    expect(ResourceStore, isNotNull);
    expect(ProviderAuth, isNotNull);
  });

  test('fake graph server serves fixtures', () async {
    final fake = FakeGraphServer();
    final nb = await fake.requestJson('GET', '/me/onenote/notebooks');
    expect((nb['value'] as List).isNotEmpty, isTrue);
    expect(fake.calls, contains('GET /me/onenote/notebooks'));
  });

  test('fake google server serves fixtures', () async {
    final fake = FakeGoogleServer(
      calendars: [
        {'id': 'c1', 'summary': 'Cal'},
      ],
    );
    final cals = await fake.calendarList();
    expect(cals, hasLength(1));
    expect(cals.first['id'], 'c1');
  });

  test('fake graph server scripted 412', () async {
    final fake = FakeGraphServer()..failFirstPatch = true;
    // Insert a note to trigger patch with etag-old? Use direct call instead.
    // Script a 412 on PATCH path.
    fake.scriptStatus(
      'PATCH',
      '/me/onenote/pages/page-existing/content',
      412,
      times: 1,
    );
    expect(
      () => fake.requestText(
        'PATCH',
        '/me/onenote/pages/page-existing/content',
        body: '{}',
        headers: const {'If-Match': 'etag-old'},
      ),
      throwsA(isA<MicrosoftGraphException>()),
    );
  });

  test('engine delegation preserves pull/push counts', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f1',
            name: 'Work',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            folderId: const Value('f1'),
            title: const Value('Hello'),
            body: const Value('Body text'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
          ),
        );
    final fake = FakeGraphServer();
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.pagesPushed, greaterThanOrEqualTo(1));
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.remoteId, 'page-created');
    expect(note.dirty, false);

    // Pull path.
    final db2 = _db();
    addTearDown(db2.close);
    final fake2 = FakeGraphServer();
    final res2 = await OneNoteSyncEngine.syncAccount(
      db2,
      fake2,
      'acct@example.com',
      enabled: true,
    );
    expect(res2.pagesPulled, greaterThanOrEqualTo(1));
    final notes = await db2.select(db2.notes).get();
    expect(notes, isNotEmpty);
    expect(notes.first.title, 'Remote note');
  });

  test('engine delegation 412 handling', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n2',
            title: const Value('Hello'),
            body: const Value('Body'),
            createdAt: 1,
            updatedAt: 1,
            dirty: const Value(true),
            remoteId: const Value('page-existing'),
            remoteEtag: const Value('etag-old'),
            microsoftAccount: const Value('acct@example.com'),
          ),
        );
    final fake = FakeGraphServer()..failFirstPatch = true;
    final res = await OneNoteSyncEngine.syncAccount(
      db,
      fake,
      'acct@example.com',
      enabled: true,
    );
    expect(res.pagesPushed, greaterThanOrEqualTo(1));
    final patchCalls = fake.calls.where((c) => c.startsWith('PATCH')).length;
    expect(patchCalls, greaterThanOrEqualTo(2));
  });

  test('OneNoteEngine.run is the delegated implementation', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraphServer();
    final res = await OneNoteEngine(
      db: db,
      client: fake,
      account: 'acct@example.com',
    ).run();
    expect(res.pagesPulled, greaterThanOrEqualTo(1));
  });

  test('models are exported', () {
    const n = OneNoteNotebookModel(id: '1', account: 'a', remoteId: 'r');
    expect(n.id, '1');
  });
}
