import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/delta.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

const String account = 'acct@example.com';
const String nbLocal = 'nb-local';
const String secLocal = 'sec-local';
const String secRemote = 'sec-1';

class DeltaCall {
  const DeltaCall({
    required this.method,
    required this.path,
    this.body,
    this.headers,
  });

  final String method;
  final String path;
  final String? body;
  final Map<String, String>? headers;
}

class FakeDeltaServer implements MicrosoftGraphRequestClient {
  FakeDeltaServer();

  final List<DeltaCall> calls = <DeltaCall>[];
  final List<String> contentGets = <String>[];

  // section -> list of page metadata maps (in storage order)
  final Map<String, List<Map<String, dynamic>>> pages =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, String> html = <String, String>{};

  // Scripted failures.
  int failListTimes = 0;
  int failListStatus = 429;
  int? failListRetryAfterSec;
  int failContentTimes = 0;
  int failContentStatus = 500;
  bool failContentTimeout = false;
  final Set<String> failContentForIds = <String>{};
  int failContentForIdsTimes = 1;

  /// When set, every listing response includes this as @odata.nextLink.
  String? cyclicNextLink;

  /// When set, listing responses include @odata.count.
  int? odataCount;

  int get listCalls => calls
      .where(
        (c) =>
            c.method == 'GET' &&
            c.path.contains('/sections/') &&
            c.path.contains('/pages'),
      )
      .length;

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add(
      DeltaCall(
        method: method,
        path: path,
        headers: headers,
        body: body == null ? null : jsonEncode(body),
      ),
    );

    if (method == 'GET' && path.startsWith('/me/onenote/sections/')) {
      if (failListTimes > 0) {
        failListTimes--;
        throw MicrosoftGraphException(
          failListStatus,
          'transient',
          retryAfterSec: failListRetryAfterSec,
        );
      }
      final uri = Uri.parse('https://graph.test$path');
      final sectionId = uri.pathSegments[3];
      final all = List<Map<String, dynamic>>.from(pages[sectionId] ?? const []);
      final top =
          int.tryParse(uri.queryParameters[r'$top'] ?? '') ?? all.length;
      final offset =
          int.tryParse(uri.queryParameters[r'$skipoffset'] ?? '') ?? 0;
      final filter = uri.queryParameters[r'$filter'];
      var filtered = all;
      if (filter != null && filter.contains('lastModifiedDateTime ge ')) {
        final cursor = filter.split('lastModifiedDateTime ge ').last.trim();
        final cursorMs = DateTime.tryParse(cursor)
            ?.toUtc()
            .millisecondsSinceEpoch;
        if (cursorMs != null) {
          filtered = all.where((p) {
            final ms = DateTime.tryParse(
              (p['lastModifiedDateTime'] as String?) ?? '',
            )?.toUtc().millisecondsSinceEpoch;
            return ms != null && ms >= cursorMs;
          }).toList();
        }
      }
      filtered.sort(
        (a, b) => ((a['lastModifiedDateTime'] as String?) ?? '').compareTo(
          (b['lastModifiedDateTime'] as String?) ?? '',
        ),
      );
      final slice = filtered.skip(offset).take(top).toList();
      final nextOffset = offset + slice.length;
      final hasMore = nextOffset < filtered.length;
      final resp = <String, dynamic>{'value': slice};
      if (odataCount != null) {
        resp['@odata.count'] = odataCount;
      }
      if (cyclicNextLink != null) {
        resp['@odata.nextLink'] = cyclicNextLink;
      } else if (hasMore) {
        final nextParams = Map<String, String>.from(uri.queryParameters);
        nextParams[r'$skipoffset'] = '$nextOffset';
        final nextUri = Uri(path: uri.path, queryParameters: nextParams);
        resp['@odata.nextLink'] = nextUri.toString();
      }
      return resp;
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
      DeltaCall(method: method, path: path, body: body, headers: headers),
    );
    if (method == 'GET' && path.startsWith('/me/onenote/pages/')) {
      final id = path.split('/')[4].split('?').first;
      if (failContentForIds.contains(id) && failContentForIdsTimes > 0) {
        failContentForIdsTimes--;
        throw MicrosoftGraphException(failContentStatus, 'transient');
      }
      if (failContentTimeout && failContentTimes > 0) {
        failContentTimes--;
        throw TimeoutException('timeout');
      }
      if (failContentTimes > 0) {
        failContentTimes--;
        throw MicrosoftGraphException(failContentStatus, 'transient');
      }
      contentGets.add(id);
      return html[id] ?? '<p></p>';
    }
    return '';
  }
}

Future<void> seedSection(AppDatabase db) async {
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
          remoteId: secRemote,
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
          onenoteSectionId: const Value(secRemote),
        ),
      );
}

Future<OneNotePage?> pageByRemote(AppDatabase db, String remoteId) =>
    (db.select(db.oneNotePages)..where(
          (t) => t.remoteId.equals(remoteId) & t.account.equals(account),
        ))
        .getSingleOrNull();

Future<int> cursorCount(AppDatabase db) async =>
    (await db.select(db.oneNoteSyncCursors).get()).length;

void main() {
  test(
    'incremental pull fetches only pages after cursor and is idempotent',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'Old',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
        {
          'id': 'p2',
          'title': 'Newer',
          'lastModifiedDateTime': '2025-01-02T10:00:00Z',
          '@odata.etag': 'e2',
        },
      ];
      fake.html['p1'] = '<p>old body</p>';
      fake.html['p2'] = '<p>new body</p>';

      // Fake clock/cursor proof: cursor absent -> full pull; then cursor advances.
      final module = OneNoteDeltaModule(
        db,
        fake,
        account,
        sleep: (_) async {},
        batchSize: 10,
      );

      final r1 = await module.pull(secRemote, notebookId: nbLocal);
      expect(r1.downloads, 2);
      expect(r1.writes, 2);
      expect(r1.cursorAdvanced, isTrue);

      final cursorRow =
          await (db.select(db.oneNoteSyncCursors)..where(
                (t) => t.key.equals(
                  OneNoteDeltaModule.cursorKey(account, secRemote),
                ),
              ))
              .getSingle();
      expect(cursorRow.value, contains('2025-01-02'));

      // Second run: filter may return boundary page; etag short-circuit => no
      // downloads and no writes.
      final callsBefore = fake.calls.length;
      final contentBefore = fake.contentGets.length;
      final r2 = await module.pull(secRemote, notebookId: nbLocal);
      expect(r2.downloads, 0);
      expect(r2.writes, 0);
      expect(fake.contentGets.length, contentBefore);
      expect(fake.calls.length, greaterThan(callsBefore));
      expect(fake.contentGets, ['p1', 'p2']);

      // Add a newer page after cursor window; only it is fetched.
      fake.pages[secRemote]!.add({
        'id': 'p3',
        'title': 'Newest',
        'lastModifiedDateTime': '2025-01-03T10:00:00Z',
        '@odata.etag': 'e3',
      });
      fake.html['p3'] = '<p>newest</p>';
      final contentBefore3 = fake.contentGets.length;
      final r3 = await module.pull(secRemote, notebookId: nbLocal);
      expect(r3.downloads, 1);
      expect(r3.writes, 1);
      expect(fake.contentGets.sublist(contentBefore3), ['p3']);
      final p3 = await pageByRemote(db, 'p3');
      expect(p3, isNotNull);
    },
  );

  test(
    'etag short-circuit skips body download and db write when unchanged',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'Same',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      fake.html['p1'] = '<p>body</p>';
      final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});

      await module.pull(secRemote, notebookId: nbLocal);
      final pageBefore = await pageByRemote(db, 'p1');
      final noteBefore = await (db.select(db.notes).getSingle());

      // Force cursor back so the page is returned by filter, but etag is same.
      await db
          .into(db.oneNoteSyncCursors)
          .insertOnConflictUpdate(
            OneNoteSyncCursorsCompanion.insert(
              key: OneNoteDeltaModule.cursorKey(account, secRemote),
              value: const Value('2024-12-31T00:00:00Z'),
            ),
          );
      final contentBefore = fake.contentGets.length;
      final r2 = await module.pull(secRemote, notebookId: nbLocal);
      expect(r2.downloads, 0);
      expect(r2.writes, 0);
      expect(r2.skipped, 1);
      expect(fake.contentGets.length, contentBefore);

      final pageAfter = await pageByRemote(db, 'p1');
      final noteAfter = await (db.select(db.notes).getSingle());
      expect(pageAfter!.lastSyncedUtc, pageBefore!.lastSyncedUtc);
      expect(pageAfter.remoteHtml, pageBefore.remoteHtml);
      expect(noteAfter.updatedAt, noteBefore.updatedAt);
      expect(noteAfter.body, noteBefore.body);
    },
  );

  test('unchanged legacy row with raw entities heals from cached HTML without download', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Café',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
    ];
    fake.html['p1'] = '<h1>Café</h1><p>Ol&#225; &#227; gest&#227;o</p>';
    final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});
    await module.pull(secRemote, notebookId: nbLocal);

    // Simulate a row stored before numeric entities were decoded and before
    // the leading title heading was stripped.
    const legacyBody = '# Café\n\nOl&#225; &#227; gest&#227;o';
    await (db.update(db.notes))
        .write(const NotesCompanion(body: Value(legacyBody)));
    await (db.update(db.oneNotePages)..where((t) => t.remoteId.equals('p1')))
        .write(const OneNotePagesCompanion(baseBody: Value(legacyBody)));
    Future<void> rewindCursor() => db
        .into(db.oneNoteSyncCursors)
        .insertOnConflictUpdate(
          OneNoteSyncCursorsCompanion.insert(
            key: OneNoteDeltaModule.cursorKey(account, secRemote),
            value: const Value('2024-12-31T00:00:00Z'),
          ),
        );
    await rewindCursor();

    final getsBefore = fake.contentGets.length;
    final result = await module.pull(secRemote, notebookId: nbLocal);
    expect(result.downloads, 0);
    expect(fake.contentGets.length, getsBefore);
    expect(result.skipped, 0);
    final note = await db.select(db.notes).getSingle();
    expect(note.body, 'Olá ã gestão');
    expect(note.body, isNot(contains('Café')));
    final page = await pageByRemote(db, 'p1');
    expect(page!.baseBody, 'Olá ã gestão');

    // Healed rows return to the ETag short-circuit on the next sync.
    await rewindCursor();
    final second = await module.pull(secRemote, notebookId: nbLocal);
    expect(second.downloads, 0);
    expect(second.writes, 0);
    expect(second.skipped, 1);
    expect(fake.contentGets.length, getsBefore);
  });

  test(
    'literal entity text stays intact and still uses the ETag short-circuit',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'Café',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      // Raw entity in the title heading plus a literal escaped entity in text.
      fake.html['p1'] = '<h1>Caf&#233;</h1><p>literal &amp;#227; text</p>';
      final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});
      await module.pull(secRemote, notebookId: nbLocal);
      final note = await db.select(db.notes).getSingle();
      expect(note.body, 'literal &#227; text');

      await db
          .into(db.oneNoteSyncCursors)
          .insertOnConflictUpdate(
            OneNoteSyncCursorsCompanion.insert(
              key: OneNoteDeltaModule.cursorKey(account, secRemote),
              value: const Value('2024-12-31T00:00:00Z'),
            ),
          );
      final getsBefore = fake.contentGets.length;
      final result = await module.pull(secRemote, notebookId: nbLocal);
      expect(result.downloads, 0);
      expect(result.writes, 0);
      expect(result.skipped, 1);
      expect(fake.contentGets.length, getsBefore);
      expect(
        (await db.select(db.notes).getSingle()).body,
        'literal &#227; text',
      );
    },
  );

  test('unchanged row with duplicate title heading heals without entities or download', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Café',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
    ];
    fake.html['p1'] = '<p>body</p>';
    final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});
    await module.pull(secRemote, notebookId: nbLocal);
    await (db.update(db.notes))
        .write(const NotesCompanion(body: Value('# Café\n\nbody')));
    await (db.update(db.oneNotePages)..where((t) => t.remoteId.equals('p1')))
        .write(const OneNotePagesCompanion(baseBody: Value('# Café\n\nbody')));
    Future<void> rewindCursor() => db
        .into(db.oneNoteSyncCursors)
        .insertOnConflictUpdate(
          OneNoteSyncCursorsCompanion.insert(
            key: OneNoteDeltaModule.cursorKey(account, secRemote),
            value: const Value('2024-12-31T00:00:00Z'),
          ),
        );
    await rewindCursor();
    final getsBefore = fake.contentGets.length;
    final result = await module.pull(secRemote, notebookId: nbLocal);
    expect(result.downloads, 0);
    expect(fake.contentGets.length, getsBefore);
    expect(result.skipped, 0);
    expect((await db.select(db.notes).getSingle()).body, 'body');
    expect((await pageByRemote(db, 'p1'))!.baseBody, 'body');

    await rewindCursor();
    final second = await module.pull(secRemote, notebookId: nbLocal);
    expect(second.downloads, 0);
    expect(second.writes, 0);
    expect(second.skipped, 1);
  });

  test(
    'cursor advances only after successful full pass; failure is resumable',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'One',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
        {
          'id': 'p2',
          'title': 'Two',
          'lastModifiedDateTime': '2025-01-02T10:00:00Z',
          '@odata.etag': 'e2',
        },
      ];
      fake.html['p1'] = '<p>one</p>';
      fake.html['p2'] = '<p>two</p>';
      // Fail fetching p2's content (non-retryable after attempts exhausted by
      // making status 400? No - 400 not retryable). Use 500 but maxAttempts=1.
      fake.failContentForIds.add('p2');
      fake.failContentForIdsTimes = 10; // keep failing
      fake.failContentStatus = 500;

      final module = OneNoteDeltaModule(
        db,
        fake,
        account,
        sleep: (_) async {},
        maxAttempts: 1,
      );

      await expectLater(
        () => module.pull(secRemote, notebookId: nbLocal),
        throwsA(isA<OneNoteDeltaException>()),
      );

      // p1 was applied, p2 was not; cursor NOT advanced.
      expect(await pageByRemote(db, 'p1'), isNotNull);
      expect(await pageByRemote(db, 'p2'), isNull);
      expect(await cursorCount(db), 0);

      // Resume: allow p2 now. Cursor still absent so filter not applied; p1
      // is re-listed but etag short-circuits (no download/write).
      fake.failContentForIds.clear();
      final contentBefore = fake.contentGets.length;
      final r2 = await OneNoteDeltaModule(
        db,
        fake,
        account,
        sleep: (_) async {},
        maxAttempts: 1,
      ).pull(secRemote, notebookId: nbLocal);
      expect(await pageByRemote(db, 'p2'), isNotNull);
      expect(r2.downloads, 1); // only p2
      expect(fake.contentGets.sublist(contentBefore), ['p2']);
      final cursorRow = await (db.select(db.oneNoteSyncCursors).getSingle());
      expect(cursorRow.value, contains('2025-01-02'));
    },
  );

  test(
    'batching uses \$top and follows nextLink with bounded requests',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      for (var i = 1; i <= 5; i++) {
        fake.pages.putIfAbsent(secRemote, () => []);
        fake.pages[secRemote]!.add({
          'id': 'p$i',
          'title': 'P$i',
          'lastModifiedDateTime': '2025-01-0${i}T10:00:00Z',
          '@odata.etag': 'e$i',
        });
        fake.html['p$i'] = '<p>body $i</p>';
      }

      final progress = <OneNoteDeltaProgress>[];
      final module = OneNoteDeltaModule(
        db,
        fake,
        account,
        sleep: (_) async {},
        batchSize: 2,
      );

      final r = await module.pull(
        secRemote,
        notebookId: nbLocal,
        onProgress: progress.add,
      );
      expect(r.processed, 5);
      expect(r.downloads, 5);
      // 3 listing calls: 2+2+1
      expect(fake.listCalls, 3);
      // every listing call carried $top=2
      final listPaths = fake.calls
          .where(
            (c) =>
                c.method == 'GET' &&
                c.path.contains('/sections/') &&
                c.path.contains('/pages'),
          )
          .map((c) => c.path)
          .toList();
      expect(listPaths, everyElement(contains('top=2')));
      // progress reported per batch
      expect(progress.length, 3);
      expect(progress.last.done, isTrue);
      expect(progress.last.processed, 5);
      expect(progress.last.totalKnown, 5);
    },
  );

  test(
    'retries 429/5xx/timeout then succeeds (typed errors on exhaustion)',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'One',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      fake.html['p1'] = '<p>body</p>';
      fake.failListTimes = 1;
      fake.failListStatus = 429;
      fake.failListRetryAfterSec = 0;

      final sleeps = <Duration>[];
      final module = OneNoteDeltaModule(
        db,
        fake,
        account,
        sleep: (d) async => sleeps.add(d),
        maxAttempts: 3,
        initialBackoff: const Duration(milliseconds: 10),
      );
      final r = await module.pull(secRemote, notebookId: nbLocal);
      expect(r.downloads, 1);
      expect(fake.listCalls, 2); // one failed + one success
      expect(sleeps.length, 1);

      // timeout retry
      final db2 = newTestDb();
      addTearDown(db2.close);
      await seedSection(db2);
      final fake2 = FakeDeltaServer();
      fake2.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'One',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      fake2.html['p1'] = '<p>body</p>';
      fake2.failContentTimeout = true;
      fake2.failContentTimes = 1;
      final sleeps2 = <Duration>[];
      final r2 = await OneNoteDeltaModule(
        db2,
        fake2,
        account,
        sleep: (d) async => sleeps2.add(d),
        maxAttempts: 3,
        initialBackoff: const Duration(milliseconds: 5),
      ).pull(secRemote, notebookId: nbLocal);
      expect(r2.downloads, 1);
      expect(sleeps2.length, 1);

      // exhaustion -> typed error
      final db3 = newTestDb();
      addTearDown(db3.close);
      await seedSection(db3);
      final fake3 = FakeDeltaServer();
      fake3.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'One',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      fake3.failListTimes = 10;
      fake3.failListStatus = 503;
      await expectLater(
        () => OneNoteDeltaModule(
          db3,
          fake3,
          account,
          sleep: (_) async {},
          maxAttempts: 2,
          initialBackoff: const Duration(milliseconds: 1),
        ).pull(secRemote, notebookId: nbLocal),
        throwsA(isA<OneNoteDeltaException>()),
      );
      // cursor not advanced
      expect(await cursorCount(db3), 0);
    },
  );

  test('changed page (etag/title/body) is re-downloaded and rows updated without duplicates', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Original',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
    ];
    fake.html['p1'] = '<p>original body</p>';
    final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});

    final r1 = await module.pull(secRemote, notebookId: nbLocal);
    expect(r1.downloads, 1);
    expect(r1.changed, 1);

    final note1 = await (db.select(db.notes).getSingle());
    final page1 = await pageByRemote(db, 'p1');
    expect(page1, isNotNull);
    expect(page1!.baseBody, 'original body');
    expect(note1.title, 'Original');
    expect(note1.body, 'original body');
    final synced1 = page1.lastSyncedUtc;

    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Updated',
        'lastModifiedDateTime': '2025-01-02T10:00:00Z',
        '@odata.etag': 'e2',
      },
    ];
    fake.html['p1'] = '<p>updated body</p>';

    final r2 = await module.pull(secRemote, notebookId: nbLocal);
    expect(r2.downloads, 1);
    expect(r2.changed, 1);
    expect(r2.writes, 1);

    final notes = await db.select(db.notes).get();
    final pages = await db.select(db.oneNotePages).get();
    expect(notes.length, 1, reason: 'no duplicate note row');
    expect(pages.length, 1, reason: 'no duplicate page row');

    final note2 = notes.single;
    final page2 = pages.single;
    expect(note2.title, 'Updated');
    expect(note2.body, 'updated body');
    expect(note2.remoteEtag, 'e2');
    expect(note2.updatedAt, greaterThan(note1.updatedAt));
    expect(page2.etag, 'e2');
    expect(page2.baseTitle, 'Updated');
    expect(page2.baseBody, 'updated body');
    expect(page2.remoteHtml, '<p>updated body</p>');
    expect(page2.lastSyncedUtc, isNotNull);
    expect(page2.lastSyncedUtc, greaterThan(synced1!));
    expect(page2.remoteModifiedUtc, isNot(page1.remoteModifiedUtc));
  });

  test(
    'pullAll pulls every leaf section, advances cursors, idempotent rerun',
    () async {
      final db = newTestDb();
      addTearDown(db.close);
      await seedSection(db);
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec-local-2',
              account: account,
              notebookId: nbLocal,
              remoteId: 'sec-2',
              displayName: const Value('More'),
              localFolderId: const Value('f1'),
            ),
          );
      final fake = FakeDeltaServer();
      fake.pages[secRemote] = [
        {
          'id': 'p1',
          'title': 'A',
          'lastModifiedDateTime': '2025-01-01T10:00:00Z',
          '@odata.etag': 'e1',
        },
      ];
      fake.pages['sec-2'] = [
        {
          'id': 'p2',
          'title': 'B',
          'lastModifiedDateTime': '2025-01-01T11:00:00Z',
          '@odata.etag': 'e2',
        },
        {
          'id': 'p3',
          'title': 'C',
          'lastModifiedDateTime': '2025-01-01T12:00:00Z',
          '@odata.etag': 'e3',
        },
      ];
      fake.html['p1'] = '<p>a</p>';
      fake.html['p2'] = '<p>b</p>';
      fake.html['p3'] = '<p>c</p>';

      final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});
      final r1 = await module.pullAll();
      expect(r1.processed, 3);
      expect(r1.changed, 3);
      expect(r1.downloads, 3);
      expect(r1.cursorAdvanced, isTrue);

      final cursor1 =
          await (db.select(db.oneNoteSyncCursors)..where(
                (t) => t.key.equals(
                  OneNoteDeltaModule.cursorKey(account, secRemote),
                ),
              ))
              .getSingleOrNull();
      final cursor2 =
          await (db.select(db.oneNoteSyncCursors)..where(
                (t) => t.key.equals(
                  OneNoteDeltaModule.cursorKey(account, 'sec-2'),
                ),
              ))
              .getSingleOrNull();
      expect(cursor1, isNotNull);
      expect(cursor2, isNotNull);

      final contentBefore = fake.contentGets.length;
      final r2 = await module.pullAll();
      expect(r2.downloads, 0);
      expect(r2.writes, 0);
      expect(r2.cursorAdvanced, isFalse);
      expect(fake.contentGets.length, contentBefore);

      final pages = await db.select(db.oneNotePages).get();
      expect(pages.length, 3);
    },
  );

  test('alternate-format cursor for same instant does not churn (no write, cursorAdvanced=false)', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'One',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
    ];
    fake.html['p1'] = '<p>body</p>';
    final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});

    await module.pull(secRemote, notebookId: nbLocal);

    final key = OneNoteDeltaModule.cursorKey(account, secRemote);
    await db
        .into(db.oneNoteSyncCursors)
        .insertOnConflictUpdate(
          OneNoteSyncCursorsCompanion.insert(
            key: key,
            value: const Value('2025-01-01T10:00:00Z'),
          ),
        );
    final before = await (db.select(
      db.oneNoteSyncCursors,
    )..where((t) => t.key.equals(key))).getSingle();

    final r2 = await module.pull(secRemote, notebookId: nbLocal);
    expect(r2.cursorAdvanced, isFalse);

    final after = await (db.select(
      db.oneNoteSyncCursors,
    )..where((t) => t.key.equals(key))).getSingle();
    expect(after.value, before.value);
    expect(after.value, '2025-01-01T10:00:00Z');
  });

  test('cyclic nextLink terminates with typed error', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'One',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
    ];
    fake.html['p1'] = '<p>body</p>';
    fake.cyclicNextLink =
        '/me/onenote/sections/$secRemote/pages?\$top=1&\$skipoffset=0';

    final module = OneNoteDeltaModule(
      db,
      fake,
      account,
      sleep: (_) async {},
      batchSize: 1,
      maxPages: 10,
    );

    await expectLater(
      () => module.pull(secRemote, notebookId: nbLocal),
      throwsA(
        isA<OneNoteDeltaException>().having(
          (e) => e.message,
          'message',
          contains('cyclic nextLink'),
        ),
      ),
    );
    expect(await cursorCount(db), 0);
  });

  test('clock skew: page before cursor but with new etag is picked up; unchanged skipped', () async {
    final db = newTestDb();
    addTearDown(db.close);
    await seedSection(db);
    final fake = FakeDeltaServer();
    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Old',
        'lastModifiedDateTime': '2025-01-01T10:00:00Z',
        '@odata.etag': 'e1',
      },
      {
        'id': 'p2',
        'title': 'Stable',
        'lastModifiedDateTime': '2025-01-01T10:00:30Z',
        '@odata.etag': 'e2',
      },
    ];
    fake.html['p1'] = '<p>old</p>';
    fake.html['p2'] = '<p>stable</p>';
    final module = OneNoteDeltaModule(db, fake, account, sleep: (_) async {});

    await module.pull(secRemote, notebookId: nbLocal);
    final contentBefore = fake.contentGets.length;

    fake.pages[secRemote] = [
      {
        'id': 'p1',
        'title': 'Old-fixed',
        'lastModifiedDateTime': '2025-01-01T10:00:10Z',
        '@odata.etag': 'e1b',
      },
      {
        'id': 'p2',
        'title': 'Stable',
        'lastModifiedDateTime': '2025-01-01T10:00:30Z',
        '@odata.etag': 'e2',
      },
    ];
    fake.html['p1'] = '<p>old fixed</p>';

    final r2 = await module.pull(secRemote, notebookId: nbLocal);
    expect(fake.contentGets.sublist(contentBefore), ['p1']);
    expect(r2.downloads, 1);
    expect(r2.changed, 1);
    expect(r2.skipped, 1);

    final p1 = await pageByRemote(db, 'p1');
    final notes = await db.select(db.notes).get();
    final p1Note = notes.where((n) => n.remoteId == 'p1').single;
    expect(p1Note.title, 'Old-fixed');
    expect(p1Note.body, 'old fixed');
    expect(p1!.etag, 'e1b');

    final cursorRow =
        await (db.select(db.oneNoteSyncCursors)..where(
              (t) => t.key.equals(
                OneNoteDeltaModule.cursorKey(account, secRemote),
              ),
            ))
            .getSingle();
    expect(cursorRow.value, contains('2025-01-01T10:00:30'));
    expect(r2.cursorAdvanced, isFalse);
  });
}
