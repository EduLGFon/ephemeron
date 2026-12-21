import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/reconcile.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_graph_server.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

const String account = 'acct@example.com';
void _stubSectionGroups(FakeGraphServer client) {
  client.on(
    'GET',
    '/me/onenote/notebooks/nb1/sectionGroups',
    (req) => <String, Object?>{'value': <Object>[]},
  );
}

Future<void> _seedNote(
  AppDatabase db, {
  required String id,
  required String remoteId,
  String sectionId = 'sec-remote',
  bool dirty = false,
  int? deletedAt,
  int updatedAt = 1000,
}) async {
  final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
  await db
      .into(db.notes)
      .insert(
        NotesCompanion.insert(
          id: id,
          title: Value(id),
          body: Value('body'),
          createdAt: now,
          updatedAt: updatedAt,
          microsoftAccount: Value(account),
          remoteId: Value(remoteId),
          onenoteSectionId: Value(sectionId),
          dirty: Value(dirty),
          deletedAt: Value(deletedAt),
        ),
      );
}

void main() {
  group('OneNote reconcile', () {
    test('remote page deletion soft-deletes clean local note', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-gone', remoteId: 'page-gone');
      await _seedNote(db, id: 'n-keep', remoteId: 'page-remote');

      final module = OneNoteReconcileModule(db, client, account);
      final deleted = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(deleted, greaterThanOrEqualTo(1));

      final gone = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-gone'))).getSingle();
      expect(gone.deletedAt, isNotNull);
      final keep = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-keep'))).getSingle();
      expect(keep.deletedAt, isNull);
    });

    test('dirty note is kept and surfaced on remote deletion', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-dirty', remoteId: 'page-gone', dirty: true);

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-dirty'))).getSingle();
      expect(row.deletedAt, isNull);
      expect(row.dirty, isTrue);
      expect(module.conflicts, contains('n-dirty'));
    });

    test('pushes local tombstones idempotently', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await _seedNote(db, id: 'n-del', remoteId: 'page-remote', deletedAt: now);

      final module = OneNoteReconcileModule(db, client, account);
      final first = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(first, greaterThanOrEqualTo(1));
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-del'))).getSingle();
      expect(row.remoteId, isNull);
      expect(client.calls, contains('DELETE /me/onenote/pages/page-remote'));

      final second = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(second, 0);
    });

    test('tombstone push treats 410 as already gone', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      client.scriptStatus(
        'DELETE',
        '/me/onenote/pages/page-remote',
        410,
        times: 1,
      );
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await _seedNote(
        db,
        id: 'n-del-410',
        remoteId: 'page-remote',
        deletedAt: now,
      );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-del-410'))).getSingle();
      expect(row.remoteId, isNull);

      final deleteCallsBefore = client.calls
          .where((c) => c == 'DELETE /me/onenote/pages/page-remote')
          .length;
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final deleteCallsAfter = client.calls
          .where((c) => c == 'DELETE /me/onenote/pages/page-remote')
          .length;
      expect(deleteCallsAfter, deleteCallsBefore);
    });

    test('non-authoritative run performs no remote deletions', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-gone2', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.incremental);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-gone2'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test(
      'empty notebook listing with authoritative=false deletes nothing',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        client.on(
          'GET',
          '/me/onenote/notebooks',
          (req) => <String, Object?>{'value': <Object>[]},
        );

        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-old',
                account: account,
                remoteId: 'nb-old',
                displayName: const Value('Old'),
                lastSyncedUtc: Value(now),
              ),
            );
        await _seedNote(
          db,
          id: 'n-empty',
          remoteId: 'page-x',
          sectionId: 'sec-remote',
        );
        final noteBefore = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-empty'))).getSingle();
        expect(noteBefore.deletedAt, isNull);

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcile(scope: ReconciliationScope.incremental);

        final nb = await (db.select(
          db.oneNoteNotebooks,
        )..where((t) => t.remoteId.equals('nb-old'))).getSingleOrNull();
        expect(nb, isNotNull);
        final note = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-empty'))).getSingle();
        expect(note.deletedAt, isNull);
      },
    );

    test(
      'empty retained set with authoritative=false deletes nothing',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        await _seedNote(db, id: 'n-retained', remoteId: 'page-gone');

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcilePages(
          'sec-remote',
          remoteIds: <String>{},
          authoritative: false,
        );
        final row = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-retained'))).getSingle();
        expect(row.deletedAt, isNull);
      },
    );

    test('first-page-only listing follows nextLink without deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      client.on(
        'GET',
        '/me/onenote/sections/sec-remote/pages',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'page-1', 'title': 'One'},
          ],
          '@odata.nextLink': '/me/onenote/sections/sec-remote/pages?page=2',
        },
      );
      client.on(
        'GET',
        '/me/onenote/sections/sec-remote/pages?page=2',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'page-2', 'title': 'Two'},
          ],
        },
      );

      await _seedNote(db, id: 'n-page2', remoteId: 'page-2');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-page2'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('500 on section listing aborts with zero deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local',
              account: account,
              remoteId: 'nb1',
              displayName: const Value('Ephemeron'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local',
              account: account,
              remoteId: 'sec-remote',
              notebookId: 'nb-local',
              displayName: const Value('Imported'),
              lastSyncedUtc: Value(now),
            ),
          );
      client.scriptStatus(
        'GET',
        '/me/onenote/notebooks/nb1/sections',
        500,
        times: 1,
      );
      await _seedNote(db, id: 'n-abort', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await expectLater(
        module.reconcile(scope: ReconciliationScope.authoritative),
        throwsA(isA<MicrosoftGraphException>()),
      );
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-abort'))).getSingle();
      expect(row.deletedAt, isNull);
      final nb = await (db.select(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals('nb-local'))).getSingleOrNull();
      expect(nb, isNotNull);
      final sec = await (db.select(
        db.oneNoteSections,
      )..where((t) => t.id.equals('sec-local'))).getSingleOrNull();
      expect(sec, isNotNull);
    });

    test('section nested in section group is retained', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'nb1', 'displayName': 'Ephemeron'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sections',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sectionGroups',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'grp1', 'displayName': 'Group'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp1/sections',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'sec-nested', 'displayName': 'Nested'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp1/sectionGroups',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.on(
        'GET',
        '/me/onenote/sections/sec-nested/pages',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'page-nested', 'title': 'Nested page'},
          ],
        },
      );

      await _seedNote(
        db,
        id: 'n-nested',
        remoteId: 'page-nested',
        sectionId: 'sec-nested',
      );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-nested'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('second clean run performs no writes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-stable', remoteId: 'page-remote');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final before = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-stable'))).getSingle();
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final after = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-stable'))).getSingle();
      expect(after.updatedAt, before.updatedAt);
      expect(after.deletedAt, isNull);
    });

    test('default reconcile() is non-authoritative and deletes nothing on empty listing', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      await _seedNote(db, id: 'n-default', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      final deleted = await module.reconcile();
      expect(deleted, 0);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-default'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('tombstone push treats 404 as already gone', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      client.scriptStatus(
        'DELETE',
        '/me/onenote/pages/page-remote',
        404,
        times: 1,
      );
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await _seedNote(
        db,
        id: 'n-del-404',
        remoteId: 'page-remote',
        deletedAt: now,
      );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-del-404'))).getSingle();
      expect(row.remoteId, isNull);

      final deleteCallsBefore = client.calls
          .where((c) => c == 'DELETE /me/onenote/pages/page-remote')
          .length;
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final deleteCallsAfter = client.calls
          .where((c) => c == 'DELETE /me/onenote/pages/page-remote')
          .length;
      expect(deleteCallsAfter, deleteCallsBefore);
    });

    test('two-phase: later listing failure after earlier notebook collected commits zero deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;

      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-1',
              account: account,
              remoteId: 'nb1',
              displayName: const Value('NB1'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-2',
              account: account,
              remoteId: 'nb2',
              displayName: const Value('NB2'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-1',
              account: account,
              remoteId: 'sec-nb1',
              notebookId: 'nb-local-1',
              displayName: const Value('Sec1'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-2',
              account: account,
              remoteId: 'sec-nb2',
              notebookId: 'nb-local-2',
              displayName: const Value('Sec2'),
              lastSyncedUtc: Value(now),
            ),
          );
      await _seedNote(
        db,
        id: 'n-nb1',
        remoteId: 'page-gone-1',
        sectionId: 'sec-nb1',
      );
      await _seedNote(
        db,
        id: 'n-nb2',
        remoteId: 'page-gone-2',
        sectionId: 'sec-nb2',
      );

      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'nb1', 'displayName': 'NB1'},
            <String, Object?>{'id': 'nb2', 'displayName': 'NB2'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sections',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'sec-nb1', 'displayName': 'Sec1'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sectionGroups',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.on(
        'GET',
        '/me/onenote/sections/sec-nb1/pages',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.scriptStatus(
        'GET',
        '/me/onenote/notebooks/nb2/sections',
        500,
        times: 1,
      );

      final module = OneNoteReconcileModule(db, client, account);
      await expectLater(
        module.reconcile(scope: ReconciliationScope.authoritative),
        throwsA(isA<MicrosoftGraphException>()),
      );

      final n1 = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-nb1'))).getSingle();
      final n2 = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-nb2'))).getSingle();
      expect(n1.deletedAt, isNull);
      expect(n2.deletedAt, isNull);
      final nb1 = await (db.select(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals('nb-local-1'))).getSingleOrNull();
      final sec1 = await (db.select(
        db.oneNoteSections,
      )..where((t) => t.id.equals('sec-local-1'))).getSingleOrNull();
      expect(nb1, isNotNull);
      expect(sec1, isNotNull);
    });

    test(
      'section nested 9+ levels deep is retained (no depth truncation)',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        client.on(
          'GET',
          '/me/onenote/notebooks',
          (req) => <String, Object?>{
            'value': <Object>[
              <String, Object?>{'id': 'nb1', 'displayName': 'Ephemeron'},
            ],
          },
        );
        client.on(
          'GET',
          '/me/onenote/notebooks/nb1/sections',
          (req) => <String, Object?>{'value': <Object>[]},
        );
        client.on(
          'GET',
          '/me/onenote/notebooks/nb1/sectionGroups',
          (req) => <String, Object?>{
            'value': <Object>[
              <String, Object?>{'id': 'grp1', 'displayName': 'G1'},
            ],
          },
        );

        for (var depth = 1; depth <= 10; depth++) {
          final id = 'grp$depth';
          final next = 'grp${depth + 1}';
          final hasNext = depth < 10;
          client.on(
            'GET',
            '/me/onenote/sectionGroups/$id/sectionGroups',
            (req) => <String, Object?>{
              'value': hasNext
                  ? <Object>[
                      <String, Object?>{'id': next, 'displayName': next},
                    ]
                  : <Object>[],
            },
          );
          client.on(
            'GET',
            '/me/onenote/sectionGroups/$id/sections',
            (req) => <String, Object?>{
              'value': depth == 10
                  ? <Object>[
                      <String, Object?>{
                        'id': 'sec-deep',
                        'displayName': 'Deep',
                      },
                    ]
                  : <Object>[],
            },
          );
        }
        client.on(
          'GET',
          '/me/onenote/sections/sec-deep/pages',
          (req) => <String, Object?>{
            'value': <Object>[
              <String, Object?>{'id': 'page-deep', 'title': 'Deep page'},
            ],
          },
        );

        await _seedNote(
          db,
          id: 'n-deep',
          remoteId: 'page-deep',
          sectionId: 'sec-deep',
        );

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcile(scope: ReconciliationScope.authoritative);
        final row = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-deep'))).getSingle();
        expect(row.deletedAt, isNull);
      },
    );

    test('pull-side remote deletion does not trigger redundant tombstone DELETE on next run', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-pull-gone', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      final first = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(first, greaterThanOrEqualTo(1));
      final afterFirst = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-pull-gone'))).getSingle();
      expect(afterFirst.deletedAt, isNotNull);
      expect(afterFirst.remoteId, isNull);

      final deleteCallsBefore = client.calls
          .where((c) => c.startsWith('DELETE /me/onenote/pages/'))
          .length;
      final second = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      final deleteCallsAfter = client.calls
          .where((c) => c.startsWith('DELETE /me/onenote/pages/'))
          .length;
      expect(second, 0);
      expect(deleteCallsAfter, deleteCallsBefore);
    });

    test(
      'options default is incremental (no deletes on empty listing)',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        client.on(
          'GET',
          '/me/onenote/notebooks',
          (req) => <String, Object?>{'value': <Object>[]},
        );
        await _seedNote(db, id: 'n-opt-default', remoteId: 'page-gone');

        final module = OneNoteReconcileModule(db, client, account);
        const opts = OneNoteReconciliationOptions();
        expect(opts.authoritative, isFalse);
        final deleted = await module.reconcile(optionsOrScope: opts);
        expect(deleted, 0);
        final row = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-opt-default'))).getSingle();
        expect(row.deletedAt, isNull);
      },
    );

    test('granular null/empty retained sets delete nothing', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-nullset', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcileRemote();
      await module.reconcileRemote(
        notebookIds: null,
        sectionIds: null,
        pageIds: null,
      );
      await module.reconcileDeletedNotebooks(remoteIds: null);
      await module.reconcileDeletedNotebooks(remoteIds: <String>{});
      await module.reconcileDeletedSections(remoteIds: null);
      await module.reconcileDeletedSections(remoteIds: <String>{});
      await module.reconcileDeletedPages('sec-remote', remoteIds: null);
      await module.reconcileDeletedPages('sec-remote', remoteIds: <String>{});

      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-nullset'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('cyclic section groups terminate with no deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'nb1', 'displayName': 'Ephemeron'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sections',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.on(
        'GET',
        '/me/onenote/notebooks/nb1/sectionGroups',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'grp-a', 'displayName': 'A'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp-a/sections',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'sec-cycle', 'displayName': 'Cycle'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp-a/sectionGroups',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'grp-b', 'displayName': 'B'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp-b/sections',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      client.on(
        'GET',
        '/me/onenote/sectionGroups/grp-b/sectionGroups',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'grp-a', 'displayName': 'A'},
          ],
        },
      );
      client.on(
        'GET',
        '/me/onenote/sections/sec-cycle/pages',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'page-cycle', 'title': 'P'},
          ],
        },
      );
      await _seedNote(
        db,
        id: 'n-cycle',
        remoteId: 'page-cycle',
        sectionId: 'sec-cycle',
      );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-cycle'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('5xx on tombstone push retains remoteId for retry', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      client.scriptStatus(
        'DELETE',
        '/me/onenote/pages/page-remote',
        500,
        times: 1,
      );
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await _seedNote(
        db,
        id: 'n-push-500',
        remoteId: 'page-remote',
        deletedAt: now,
      );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-push-500'))).getSingle();
      expect(row.remoteId, 'page-remote');
      expect(row.deletedAt, isNotNull);
    });

    test('malformed listing body throws and causes zero deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{'oops': <Object>[]},
      );
      await _seedNote(db, id: 'n-malformed', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await expectLater(
        module.reconcile(scope: ReconciliationScope.authoritative),
        throwsA(isA<MicrosoftGraphException>()),
      );
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-malformed'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test(
      'orphan note deleted only on authoritative complete listing',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        client.on(
          'GET',
          '/me/onenote/notebooks',
          (req) => <String, Object?>{
            'value': <Object>[
              <String, Object?>{'id': 'nb1', 'displayName': 'Ephemeron'},
            ],
          },
        );
        client.on(
          'GET',
          '/me/onenote/notebooks/nb1/sections',
          (req) => <String, Object?>{'value': <Object>[]},
        );
        client.on(
          'GET',
          '/me/onenote/notebooks/nb1/sectionGroups',
          (req) => <String, Object?>{'value': <Object>[]},
        );
        await _seedNote(
          db,
          id: 'n-orphan',
          remoteId: 'page-orphan',
          sectionId: 'sec-missing',
        );

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcile(scope: ReconciliationScope.incremental);
        final afterInc = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-orphan'))).getSingle();
        expect(afterInc.deletedAt, isNull);

        await module.reconcile(scope: ReconciliationScope.authoritative);
        final afterAuth = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-orphan'))).getSingle();
        expect(afterAuth.deletedAt, isNotNull);
      },
    );

    test('page-2 mid-pass failure causes zero deletes', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      client.on(
        'GET',
        '/me/onenote/sections/sec-remote/pages',
        (req) => <String, Object?>{
          'value': <Object>[
            <String, Object?>{'id': 'page-1', 'title': 'One'},
          ],
          '@odata.nextLink': '/me/onenote/sections/sec-remote/pages?page=2',
        },
      );
      client.scriptStatus(
        'GET',
        '/me/onenote/sections/sec-remote/pages?page=2',
        500,
        times: 1,
      );
      await _seedNote(db, id: 'n-mid', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await expectLater(
        module.reconcile(scope: ReconciliationScope.authoritative),
        throwsA(isA<MicrosoftGraphException>()),
      );
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-mid'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('mixed local tombstone + remote delete', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await _seedNote(
        db,
        id: 'n-local-del',
        remoteId: 'page-remote',
        deletedAt: now,
      );
      await _seedNote(db, id: 'n-remote-del', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      final count = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(count, greaterThanOrEqualTo(2));

      final localDel = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-local-del'))).getSingle();
      expect(localDel.remoteId, isNull);
      expect(localDel.deletedAt, isNotNull);

      final remoteDel = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-remote-del'))).getSingle();
      expect(remoteDel.deletedAt, isNotNull);
      expect(remoteDel.remoteId, isNull);
    });
    test('reconcileRemote authoritative true with null sets does not widen to full scan', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-noscan', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      final deleted = await module.reconcileRemote(authoritative: true);
      expect(deleted, 0);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-noscan'))).getSingle();
      expect(row.deletedAt, isNull);
      expect(
        client.calls.where((c) => c.contains('/me/onenote/notebooks')).isEmpty,
        isTrue,
      );
    });

    test('reconcileRemote full true + authoritative true may scan', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      await _seedNote(db, id: 'n-scan', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcileRemote(authoritative: true, full: true);
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-scan'))).getSingle();
      expect(row.deletedAt, isNotNull);
      expect(
        client.calls.where((c) => c == 'GET /me/onenote/notebooks').isNotEmpty,
        isTrue,
      );
    });

    test(
      'unknown notebook scope does not delete sections in other notebooks',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-a',
                account: account,
                remoteId: 'nb-a',
                displayName: const Value('A'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-a',
                account: account,
                remoteId: 'sec-a',
                notebookId: 'nb-local-a',
                displayName: const Value('SecA'),
                lastSyncedUtc: Value(now),
              ),
            );
        await _seedNote(db, id: 'n-a', remoteId: 'page-a', sectionId: 'sec-a');

        final module = OneNoteReconcileModule(db, client, account);
        final deleted = await module.reconcileDeletedSections(
          notebookId: 'nb-unknown',
          remoteIds: <String>{'sec-other'},
          authoritative: true,
        );
        expect(deleted, 0);
        final sec = await (db.select(
          db.oneNoteSections,
        )..where((t) => t.id.equals('sec-local-a'))).getSingleOrNull();
        expect(sec, isNotNull);
        final note = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-a'))).getSingle();
        expect(note.deletedAt, isNull);
      },
    );

    test(
      'scoped notebook section reconcile leaves other notebook untouched',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-a',
                account: account,
                remoteId: 'nb-a',
                displayName: const Value('A'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-b',
                account: account,
                remoteId: 'nb-b',
                displayName: const Value('B'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-a',
                account: account,
                remoteId: 'sec-a',
                notebookId: 'nb-local-a',
                displayName: const Value('SecA'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-b',
                account: account,
                remoteId: 'sec-b',
                notebookId: 'nb-local-b',
                displayName: const Value('SecB'),
                lastSyncedUtc: Value(now),
              ),
            );
        await _seedNote(db, id: 'n-a', remoteId: 'page-a', sectionId: 'sec-a');
        await _seedNote(db, id: 'n-b', remoteId: 'page-b', sectionId: 'sec-b');

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcileDeletedSections(
          notebookId: 'nb-a',
          remoteIds: <String>{'sec-a'},
          authoritative: true,
        );

        final secA = await (db.select(
          db.oneNoteSections,
        )..where((t) => t.id.equals('sec-local-a'))).getSingleOrNull();
        final secB = await (db.select(
          db.oneNoteSections,
        )..where((t) => t.id.equals('sec-local-b'))).getSingleOrNull();
        final noteB = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-b'))).getSingle();
        expect(secA, isNotNull);
        expect(secB, isNotNull);
        expect(noteB.deletedAt, isNull);
      },
    );

    test('isIncremental true vetoes authoritative scope', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      client.on(
        'GET',
        '/me/onenote/notebooks',
        (req) => <String, Object?>{'value': <Object>[]},
      );
      await _seedNote(db, id: 'n-inc-veto', remoteId: 'page-gone');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(
        scope: ReconciliationScope.authoritative,
        isIncremental: true,
      );
      final row = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-inc-veto'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test('scoped notebookIds do not delete unrelated notebook', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-a',
              account: account,
              remoteId: 'nb-a',
              displayName: const Value('A'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-b',
              account: account,
              remoteId: 'nb-b',
              displayName: const Value('B'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-b',
              account: account,
              remoteId: 'sec-b',
              notebookId: 'nb-local-b',
              displayName: const Value('SecB'),
              lastSyncedUtc: Value(now),
            ),
          );
      await _seedNote(db, id: 'n-b', remoteId: 'page-b', sectionId: 'sec-b');

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcileRemote(
        authoritative: true,
        notebookId: 'nb-a',
        notebookIds: <String>{'nb-a'},
      );

      final nbB = await (db.select(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals('nb-local-b'))).getSingleOrNull();
      final noteB = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-b'))).getSingle();
      expect(nbB, isNotNull);
      expect(noteB.deletedAt, isNull);
      expect(noteB.remoteId, 'page-b');
    });

    test('scoped pageIds do not delete notes in unrelated notebook', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-a',
              account: account,
              remoteId: 'nb-a',
              displayName: const Value('A'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-b',
              account: account,
              remoteId: 'nb-b',
              displayName: const Value('B'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-a',
              account: account,
              remoteId: 'sec-a',
              notebookId: 'nb-local-a',
              displayName: const Value('SecA'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-b',
              account: account,
              remoteId: 'sec-b',
              notebookId: 'nb-local-b',
              displayName: const Value('SecB'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n-a',
              title: const Value('A'),
              body: const Value('a'),
              createdAt: now,
              updatedAt: now,
              microsoftAccount: Value(account),
              remoteId: const Value('page-a'),
              onenoteSectionId: const Value('sec-a'),
              onenoteNotebookId: const Value('nb-a'),
              dirty: const Value(false),
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n-b',
              title: const Value('B'),
              body: const Value('b'),
              createdAt: now,
              updatedAt: now,
              microsoftAccount: Value(account),
              remoteId: const Value('page-b'),
              onenoteSectionId: const Value('sec-b'),
              onenoteNotebookId: const Value('nb-b'),
              dirty: const Value(false),
            ),
          );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcileRemote(
        authoritative: true,
        notebookId: 'nb-a',
        pageIds: <String>{'page-a'},
      );

      final noteB = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-b'))).getSingle();
      expect(noteB.deletedAt, isNull);
      expect(noteB.remoteId, 'page-b');
    });

    test(
      'scoped call deletes missing in-scope item but not other notebook',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-a',
                account: account,
                remoteId: 'nb-a',
                displayName: const Value('A'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-b',
                account: account,
                remoteId: 'nb-b',
                displayName: const Value('B'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-a',
                account: account,
                remoteId: 'sec-a',
                notebookId: 'nb-local-a',
                displayName: const Value('SecA'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-b',
                account: account,
                remoteId: 'sec-b',
                notebookId: 'nb-local-b',
                displayName: const Value('SecB'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                id: 'n-a-missing',
                title: const Value('A'),
                body: const Value('a'),
                createdAt: now,
                updatedAt: now,
                microsoftAccount: Value(account),
                remoteId: const Value('page-a-missing'),
                onenoteSectionId: const Value('sec-a'),
                onenoteNotebookId: const Value('nb-a'),
                dirty: const Value(false),
              ),
            );
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                id: 'n-b',
                title: const Value('B'),
                body: const Value('b'),
                createdAt: now,
                updatedAt: now,
                microsoftAccount: Value(account),
                remoteId: const Value('page-b'),
                onenoteSectionId: const Value('sec-b'),
                onenoteNotebookId: const Value('nb-b'),
                dirty: const Value(false),
              ),
            );

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcileRemote(
          authoritative: true,
          notebookId: 'nb-a',
          pageIds: <String>{'page-a-keep'},
        );

        final noteA = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-a-missing'))).getSingle();
        final noteB = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-b'))).getSingle();
        expect(noteA.deletedAt, isNotNull);
        expect(noteB.deletedAt, isNull);
        expect(noteB.remoteId, 'page-b');
      },
    );

    test(
      'sectionId intersection prevents cross-section page deletes',
      () async {
        final db = _db();
        addTearDown(db.close);
        final client = FakeGraphServer();
        final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
        await db
            .into(db.oneNoteNotebooks)
            .insert(
              OneNoteNotebooksCompanion.insert(
                id: 'nb-local-a',
                account: account,
                remoteId: 'nb-a',
                displayName: const Value('A'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-a1',
                account: account,
                remoteId: 'sec-a1',
                notebookId: 'nb-local-a',
                displayName: const Value('SecA1'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: 'sec-local-a2',
                account: account,
                remoteId: 'sec-a2',
                notebookId: 'nb-local-a',
                displayName: const Value('SecA2'),
                lastSyncedUtc: Value(now),
              ),
            );
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                id: 'n-a1',
                title: const Value('A1'),
                body: const Value('a1'),
                createdAt: now,
                updatedAt: now,
                microsoftAccount: Value(account),
                remoteId: const Value('page-a1'),
                onenoteSectionId: const Value('sec-a1'),
                onenoteNotebookId: const Value('nb-a'),
                dirty: const Value(false),
              ),
            );
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                id: 'n-a2',
                title: const Value('A2'),
                body: const Value('a2'),
                createdAt: now,
                updatedAt: now,
                microsoftAccount: Value(account),
                remoteId: const Value('page-a2'),
                onenoteSectionId: const Value('sec-a2'),
                onenoteNotebookId: const Value('nb-a'),
                dirty: const Value(false),
              ),
            );

        final module = OneNoteReconcileModule(db, client, account);
        await module.reconcileRemote(
          authoritative: true,
          notebookId: 'nb-a',
          sectionId: 'sec-a1',
          pageIds: <String>{'page-a1'},
        );

        final noteA1 = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-a1'))).getSingle();
        final noteA2 = await (db.select(
          db.notes,
        )..where((t) => t.id.equals('n-a2'))).getSingle();
        expect(noteA1.deletedAt, isNull);
        expect(noteA2.deletedAt, isNull);
        expect(noteA2.remoteId, 'page-a2');
      },
    );
    test('idempotent: second run with no changes deletes nothing', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      final module = OneNoteReconcileModule(db, client, account);
      final first = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      final second = await module.reconcile(
        scope: ReconciliationScope.authoritative,
      );
      expect(second, 0);
      expect(first, isNotNull);
    });

    test('folder owned by another account with same onenoteNotebookId is not soft-deleted', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      const otherAccount = 'other@example.com';

      // Local notebook for current account that is absent from remote -> triggers cleanup.
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-mine',
              account: account,
              remoteId: 'nb-shared',
              displayName: const Value('Mine'),
              lastSyncedUtc: Value(now),
            ),
          );
      // Folder owned by another account on the same notebook remote id.
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'folder-other',
              name: 'Other folder',
              createdAt: now,
              updatedAt: now,
              microsoftAccount: const Value(otherAccount),
              onenoteNotebookId: const Value('nb-shared'),
            ),
          );
      // Control: folder owned by this account on same notebook should be cleaned up.
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'folder-mine',
              name: 'My folder',
              createdAt: now,
              updatedAt: now,
              microsoftAccount: const Value(account),
              onenoteNotebookId: const Value('nb-shared'),
            ),
          );

      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.authoritative);

      final other = await (db.select(
        db.folders,
      )..where((t) => t.id.equals('folder-other'))).getSingle();
      final mine = await (db.select(
        db.folders,
      )..where((t) => t.id.equals('folder-mine'))).getSingle();
      expect(other.deletedAt, isNull);
      expect(other.microsoftAccount, otherAccount);
      expect(mine.deletedAt, isNotNull);
    });
    test('soft-deleted section group pushes DELETE sectionGroups', () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeGraphServer();
      _stubSectionGroups(client);
      final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb-local-grp',
              account: account,
              remoteId: 'nb1',
              displayName: const Value('NB'),
              lastSyncedUtc: Value(now),
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'f-grp',
              name: 'Group',
              createdAt: now,
              updatedAt: now,
              deletedAt: Value(now),
              microsoftAccount: Value(account),
              onenoteNotebookId: const Value('nb1'),
              remoteId: const Value('grp-1'),
              onenoteSectionId: const Value('grp-1'),
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-grp',
              account: account,
              notebookId: 'nb-local-grp',
              remoteId: 'grp-1',
              displayName: const Value('Group'),
              isSectionGroup: const Value(true),
              localFolderId: const Value('f-grp'),
              lastSyncedUtc: Value(now),
            ),
          );
      final module = OneNoteReconcileModule(db, client, account);
      await module.reconcile(scope: ReconciliationScope.incremental);
      expect(client.calls, contains('DELETE /me/onenote/sectionGroups/grp-1'));
      expect(
        client.calls,
        isNot(contains('DELETE /me/onenote/sections/grp-1')),
      );
    });
  });

  test('soft-deleted mapped section pushes DELETE sections', () async {
    final db = _db();
    addTearDown(db.close);
    final client = FakeGraphServer();
    _stubSectionGroups(client);
    final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    await db
        .into(db.oneNoteNotebooks)
        .insert(
          OneNoteNotebooksCompanion.insert(
            id: 'nb-local-sec',
            account: account,
            remoteId: 'nb1',
            displayName: const Value('NB'),
            lastSyncedUtc: Value(now),
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'f-sec',
            name: 'Section',
            createdAt: now,
            updatedAt: now,
            deletedAt: Value(now),
            microsoftAccount: Value(account),
            onenoteNotebookId: const Value('nb1'),
            remoteId: const Value('sec-1'),
            onenoteSectionId: const Value('sec-1'),
          ),
        );
    await db
        .into(db.oneNoteSections)
        .insert(
          OneNoteSectionsCompanion.insert(
            id: 'sec-map',
            account: account,
            notebookId: 'nb-local-sec',
            remoteId: 'sec-1',
            displayName: const Value('Section'),
            isSectionGroup: const Value(false),
            localFolderId: const Value('f-sec'),
            lastSyncedUtc: Value(now),
          ),
        );
    final module = OneNoteReconcileModule(db, client, account);
    await module.reconcile(scope: ReconciliationScope.incremental);
    expect(client.calls, contains('DELETE /me/onenote/sections/sec-1'));
    expect(
      client.calls,
      isNot(contains('DELETE /me/onenote/sectionGroups/sec-1')),
    );
  });
}
