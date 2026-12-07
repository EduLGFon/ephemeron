import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/merge.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

const String account = 'acct@example.com';

class MergeCall {
  MergeCall(this.method, this.path, {this.body, this.headers});
  final String method;
  final String path;
  final String? body;
  final Map<String, String>? headers;
}

class FakeMergeGraph implements MicrosoftGraphRequestClient {
  String remoteTitle = 'Remote';
  String remoteBodyHtml = '<p>Remote body</p>';
  String remoteEtag = 'etag-1';
  bool failPatchWith412Once = false;
  bool failPatchAlways412 = false;
  int patchCount = 0;
  final List<MergeCall> calls = [];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add(
      MergeCall(
        method,
        path,
        body: body == null ? null : jsonEncode(body),
        headers: headers,
      ),
    );
    if (method == 'GET' && path.startsWith('/me/onenote/pages/')) {
      return <String, dynamic>{
        'id': path.split('/').last,
        'title': remoteTitle,
        '@odata.etag': remoteEtag,
      };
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
    calls.add(MergeCall(method, path, body: body, headers: headers));
    if (method == 'GET' && path.endsWith('/content')) {
      return remoteBodyHtml;
    }
    if (method == 'PATCH' && path.endsWith('/content')) {
      patchCount++;
      if (failPatchAlways412) {
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      if (failPatchWith412Once && patchCount == 1) {
        failPatchWith412Once = false; // only first time
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return jsonEncode(<String, dynamic>{
        '@odata.etag': 'etag-pushed-$patchCount',
      });
    }
    if (method == 'POST') {
      return jsonEncode(<String, dynamic>{
        'id': 'created',
        '@odata.etag': 'etag-created',
      });
    }
    return '';
  }
}

Future<void> seedNote(
  AppDatabase db, {
  required String noteId,
  required String remoteId,
  required String title,
  required String body,
  required bool dirty,
  String? etag,
  String? baseTitle,
  String? baseBody,
}) async {
  await db
      .into(db.notes)
      .insert(
        NotesCompanion.insert(
          id: noteId,
          title: Value(title),
          body: Value(body),
          createdAt: 1,
          updatedAt: 1,
          dirty: Value(dirty),
          remoteId: Value(remoteId),
          remoteEtag: Value(etag),
          microsoftAccount: const Value(account),
        ),
      );
  await db
      .into(db.oneNotePages)
      .insert(
        OneNotePagesCompanion.insert(
          id: 'page-$remoteId',
          noteId: Value(noteId),
          account: account,
          notebookId: 'nb1',
          sectionId: 'sec1',
          remoteId: remoteId,
          etag: Value(etag),
          baseTitle: Value(baseTitle),
          baseBody: Value(baseBody),
        ),
      );
}

Future<Note> note(AppDatabase db, String id) =>
    (db.select(db.notes)..where((t) => t.id.equals(id))).getSingle();

Future<List<Note>> allNotes(AppDatabase db) => db.select(db.notes).get();

void main() {
  group('OneNoteThreeWayMerge (pure)', () {
    const m = OneNoteThreeWayMerge();

    test('remote wins when local unchanged', () {
      final o = m.merge(
        const OneNoteMergeInput(
          baseTitle: 'T',
          baseBody: 'B',
          localTitle: 'T',
          localBody: 'B',
          remoteTitle: 'T2',
          remoteBody: 'B2',
          localDirty: false,
        ),
      );
      expect(o.takeRemote, isTrue);
      expect(o.takeLocal, isFalse);
      expect(o.conflict, isFalse);
      expect(o.mergedTitle, 'T2');
      expect(o.mergedBody, 'B2');
    });

    test('local wins when remote unchanged', () {
      final o = m.merge(
        const OneNoteMergeInput(
          baseTitle: 'T',
          baseBody: 'B',
          localTitle: 'T local',
          localBody: 'B local',
          remoteTitle: 'T',
          remoteBody: 'B',
          localDirty: true,
        ),
      );
      expect(o.takeLocal, isTrue);
      expect(o.takeRemote, isFalse);
      expect(o.conflict, isFalse);
      expect(o.mergedTitle, 'T local');
    });

    test('both changed same -> converges no conflict', () {
      final o = m.merge(
        const OneNoteMergeInput(
          baseTitle: 'T',
          baseBody: 'B',
          localTitle: 'Same',
          localBody: 'SameB',
          remoteTitle: 'Same',
          remoteBody: 'SameB',
          localDirty: true,
        ),
      );
      expect(o.conflict, isFalse);
      expect(o.mergedTitle, 'Same');
    });

    test('both changed different -> conflict keeps local', () {
      final o = m.merge(
        const OneNoteMergeInput(
          baseTitle: 'T',
          baseBody: 'B',
          localTitle: 'Local',
          localBody: 'LocalB',
          remoteTitle: 'Remote',
          remoteBody: 'RemoteB',
          localDirty: true,
        ),
      );
      expect(o.conflict, isTrue);
      expect(o.takeLocal, isTrue);
      expect(o.takeRemote, isFalse);
      expect(o.mergedTitle, 'Local');
      expect(o.mergedBody, 'LocalB');
    });

    test('no base dirty different -> conflict (no silent overwrite)', () {
      final o = m.merge(
        const OneNoteMergeInput(
          baseTitle: null,
          baseBody: null,
          localTitle: 'Local',
          localBody: 'LocalB',
          remoteTitle: 'Remote',
          remoteBody: 'RemoteB',
          localDirty: true,
        ),
      );
      expect(o.conflict, isTrue);
      expect(o.mergedTitle, 'Local');
    });
  });

  group('OneNoteMergeModule', () {
    test('one-sided remote edit merges cleanly (local unchanged)', () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Base',
        body: 'Base body',
        dirty: false,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Remote new'
        ..remoteBodyHtml = '<p>Remote new body</p>'
        ..remoteEtag = 'e2';
      final mod = OneNoteMergeModule(db, fake, account);

      final r = await mod.mergeRemoteIntoLocal(
        noteId: 'n1',
        remotePageId: 'p1',
      );
      expect(r.outcome.takeRemote, isTrue);
      expect(r.outcome.conflict, isFalse);
      final n = await note(db, 'n1');
      expect(n.title, 'Remote new');
      expect(n.body, 'Remote new body');
      expect(n.dirty, isFalse);
      expect((await allNotes(db)).length, 1);
    });

    test('one-sided local edit preserved (remote unchanged)', () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Local edit',
        body: 'Local body',
        dirty: true,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Base'
        ..remoteBodyHtml = '<p>Base body</p>'
        ..remoteEtag = 'e1';
      final mod = OneNoteMergeModule(db, fake, account);

      final r = await mod.mergeRemoteIntoLocal(
        noteId: 'n1',
        remotePageId: 'p1',
      );
      expect(r.outcome.takeLocal, isTrue);
      expect(r.outcome.conflict, isFalse);
      final n = await note(db, 'n1');
      expect(n.title, 'Local edit');
      expect(n.body, 'Local body');
      expect(n.dirty, isTrue); // preserved
      expect((await allNotes(db)).length, 1);
    });

    test(
      'two-sided conflict keeps both and creates deterministic conflict copy',
      () async {
        final db = newTestDb();
        addTearDown(db.close);
        await seedNote(
          db,
          noteId: 'n1',
          remoteId: 'p1',
          title: 'Local edit',
          body: 'Local body',
          dirty: true,
          etag: 'e1',
          baseTitle: 'Base',
          baseBody: 'Base body',
        );
        final fake = FakeMergeGraph()
          ..remoteTitle = 'Remote edit'
          ..remoteBodyHtml = '<p>Remote body</p>'
          ..remoteEtag = 'e2';
        final mod = OneNoteMergeModule(db, fake, account);

        final r = await mod.mergeRemoteIntoLocal(
          noteId: 'n1',
          remotePageId: 'p1',
        );
        expect(r.outcome.conflict, isTrue);
        expect(r.wroteConflictCopy, isTrue);
        expect(r.conflictCopyNoteId, isNotNull);

        final n = await note(db, 'n1');
        // local preserved
        expect(n.title, 'Local edit');
        expect(n.body, 'Local body');
        expect(n.dirty, isTrue);

        final notes = await allNotes(db);
        expect(notes.length, 2);
        final copy = notes.firstWhere((x) => x.id != 'n1');
        expect(copy.id, r.conflictCopyNoteId);
        expect(copy.title, contains('conflict'));
        expect(copy.body, 'Remote body');
        expect(copy.remoteId, isNull); // local-only copy
        expect(copy.dirty, isFalse);
        expect(copy.microsoftAccount, account);
      },
    );

    test('repeated sync with identical state converges (no duplicate conflict copies)', () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Local edit',
        body: 'Local body',
        dirty: true,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Remote edit'
        ..remoteBodyHtml = '<p>Remote body</p>'
        ..remoteEtag = 'e2';
      final mod = OneNoteMergeModule(db, fake, account);

      final r1 = await mod.mergeRemoteIntoLocal(
        noteId: 'n1',
        remotePageId: 'p1',
      );
      final r2 = await mod.mergeRemoteIntoLocal(
        noteId: 'n1',
        remotePageId: 'p1',
      );
      final r3 = await mod.mergeRemoteIntoLocal(
        noteId: 'n1',
        remotePageId: 'p1',
      );

      expect(r1.wroteConflictCopy, isTrue);
      expect(r2.wroteConflictCopy, isFalse);
      expect(r3.wroteConflictCopy, isFalse);

      final notes = await allNotes(db);
      expect(notes.length, 2, reason: 'no duplicate conflict copies');
      final n = await note(db, 'n1');
      expect(n.title, 'Local edit');
      expect(n.body, 'Local body');
      expect(n.dirty, isTrue);
    });

    test('dirty/unsynced local state preserved across merges', () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Local unsynced',
        body: 'Local unsynced body',
        dirty: true,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Remote changed'
        ..remoteBodyHtml = '<p>Remote changed body</p>'
        ..remoteEtag = 'e2';
      final mod = OneNoteMergeModule(db, fake, account);

      await mod.mergeRemoteIntoLocal(noteId: 'n1', remotePageId: 'p1');
      // simulate another sync pass
      await mod.mergeRemoteIntoLocal(noteId: 'n1', remotePageId: 'p1');

      final n = await note(db, 'n1');
      expect(n.dirty, isTrue);
      expect(n.title, 'Local unsynced');
      expect(n.body, 'Local unsynced body');
    });

    test('412 on push triggers refetch+merge+retry and converges', () async {
      final db = newTestDb();
      addTearDown(db.close);
      // Local has a one-sided edit; remote unchanged -> should converge to push.
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Local edit',
        body: 'Local body',
        dirty: true,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Base'
        ..remoteBodyHtml = '<p>Base body</p>'
        ..remoteEtag =
            'e2' // etag moved
        ..failPatchWith412Once = true;
      final mod = OneNoteMergeModule(db, fake, account);

      final etag = await mod.pushMerged(noteId: 'n1', remotePageId: 'p1');
      expect(etag, isNotNull);
      // first patch 412, merge refetch happens, second patch succeeds
      expect(fake.patchCount, 2);
      final n = await note(db, 'n1');
      expect(n.dirty, isFalse);
      expect(n.title, 'Local edit'); // local edit preserved/pushed
      expect(n.body, 'Local body');
    });

    test('412 on push with real conflict converges keeping both', () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedNote(
        db,
        noteId: 'n1',
        remoteId: 'p1',
        title: 'Local edit',
        body: 'Local body',
        dirty: true,
        etag: 'e1',
        baseTitle: 'Base',
        baseBody: 'Base body',
      );
      final fake = FakeMergeGraph()
        ..remoteTitle = 'Remote edit'
        ..remoteBodyHtml = '<p>Remote body</p>'
        ..remoteEtag = 'e2'
        ..failPatchWith412Once = true;
      final mod = OneNoteMergeModule(db, fake, account);

      final etag = await mod.pushMerged(noteId: 'n1', remotePageId: 'p1');
      // after merge on 412: conflict -> local kept dirty, conflict copy created,
      // then retry patch pushes local version.
      expect(fake.patchCount, greaterThanOrEqualTo(2));
      final notes = await allNotes(db);
      expect(notes.length, 2);
      final n = await note(db, 'n1');
      expect(n.title, 'Local edit');
      expect(n.body, 'Local body');
      expect(n.dirty, isFalse); // pushed after merge
      final copy = notes.firstWhere((x) => x.id != 'n1');
      expect(copy.body, 'Remote body');
      expect(copy.remoteId, isNull);
      expect(etag, isNotNull);
    });

    test('deterministic conflict copy id is stable', () {
      final a = OneNoteThreeWayMerge.conflictCopyId(
        account: 'a',
        remoteId: 'p',
        remoteTitle: 'T',
        remoteBody: 'B',
        remoteEtag: 'e1',
      );
      final b = OneNoteThreeWayMerge.conflictCopyId(
        account: 'a',
        remoteId: 'p',
        remoteTitle: 'T',
        remoteBody: 'B',
        remoteEtag: 'e1',
      );
      final c = OneNoteThreeWayMerge.conflictCopyId(
        account: 'a',
        remoteId: 'p',
        remoteTitle: 'T',
        remoteBody: 'B',
        remoteEtag: 'e2',
      );
      expect(a, b);
      expect(a, isNot(c));
      expect(a.startsWith('on-conflict-'), isTrue);
    });
  });
}
