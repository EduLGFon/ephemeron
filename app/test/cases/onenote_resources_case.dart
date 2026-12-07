import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/resources.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

const String resAccount = 'acct@example.com';
const String resPageId = 'page-1';

class FakeResourceCall {
  const FakeResourceCall({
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

class FakeResourceServer implements MicrosoftGraphRequestClient {
  FakeResourceServer() {
    pageHtml[resPageId] =
        '<html><head><title>P</title></head><body>'
        '<p>Page text survives</p>'
        '<img src="/me/onenote/resources/img-1/content" data-src-type="image/png" />'
        '<object data="/me/onenote/resources/file-1/content" data-attachment="doc.pdf" type="application/pdf" />'
        '</body></html>';
    resourceBytes['img-1'] = 'IMAGEBYTES';
    resourceBytes['file-1'] = 'FILEBYTES';
  }

  final Map<String, String> pageHtml = <String, String>{};
  final Map<String, String> resourceBytes = <String, String>{};
  final Map<String, int> resourceStatus = <String, int>{};
  final List<FakeResourceCall> calls = <FakeResourceCall>[];
  final List<String> resourceGets = <String>[];
  int postCount = 0;
  String nextRemoteId = 'remote-uploaded';

  int get resourceGetCount => resourceGets.length;

  static String _base(String path) => path.split('?').first;

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add(
      FakeResourceCall(
        method: method,
        path: path,
        body: body == null ? null : jsonEncode(body),
        contentType: 'application/json',
        headers: headers,
      ),
    );
    final base = _base(path);
    if (method == 'POST' && base == '/me/onenote/pages/$resPageId/resources') {
      postCount++;
      return <String, dynamic>{
        'id': nextRemoteId,
        'contentUrl': '/me/onenote/resources/$nextRemoteId/content',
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
    calls.add(
      FakeResourceCall(
        method: method,
        path: path,
        body: body,
        contentType: contentType,
        headers: headers,
      ),
    );
    final base = _base(path);
    if (method == 'GET' && base == '/me/onenote/pages/$resPageId/content') {
      return pageHtml[resPageId] ?? '';
    }
    if (method == 'GET' &&
        base.startsWith('/me/onenote/resources/') &&
        base.endsWith('/content')) {
      final id = base.split('/')[4];
      resourceGets.add(id);
      final status = resourceStatus[id];
      if (status != null && status >= 400) {
        throw MicrosoftGraphException(status, 'not found');
      }
      final bytes = resourceBytes[id];
      if (bytes == null) {
        throw MicrosoftGraphException(404, 'ErrorItemNotFound');
      }
      return bytes;
    }
    if (method == 'POST' && base == '/me/onenote/pages/$resPageId/resources') {
      postCount++;
      return jsonEncode(<String, dynamic>{
        'id': nextRemoteId,
        'contentUrl': '/me/onenote/resources/$nextRemoteId/content',
      });
    }
    return '';
  }
}

Future<List<OneNoteResource>> resourcesFor(AppDatabase db) =>
    db.select(db.oneNoteResources).get();

Future<OneNoteResource?> resourceByRemote(AppDatabase db, String remoteId) =>
    (db.select(
      db.oneNoteResources,
    )..where((t) => t.remoteId.equals(remoteId))).getSingleOrNull();

void main() {
  late AppDatabase db;
  late Directory dir;

  setUp(() async {
    db = newTestDb();
    dir = await Directory.systemTemp.createTemp('onenote-res-test');
  });

  tearDown(() async {
    await db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('pull downloads image and attachment resources', () async {
    final fake = FakeResourceServer();
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    final pulled = await module.pullForPage(resPageId);
    expect(pulled, 2);

    final rows = await resourcesFor(db);
    expect(rows, hasLength(2));
    final img = rows.firstWhere((r) => r.remoteId == 'img-1');
    expect(img.contentType, 'image/png');
    expect(img.size, 'IMAGEBYTES'.length);
    expect(img.attachmentId, isNotNull);
    final att = await (db.select(
      db.attachments,
    )..where((t) => t.id.equals(img.attachmentId!))).getSingle();
    expect(File(att.path).existsSync(), isTrue);
    expect(await File(att.path).readAsBytes(), 'IMAGEBYTES'.codeUnits);
    expect(att.path, startsWith(dir.path));
  });

  test('repeated pull does not re-download unchanged resources', () async {
    final fake = FakeResourceServer();
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    await module.pullForPage(resPageId);
    final before = fake.resourceGetCount;
    expect(before, 2);

    await module.pullForPage(resPageId);
    expect(fake.resourceGetCount, before);
  });

  test('missing binary does not lose page text or crash', () async {
    final fake = FakeResourceServer()
      ..resourceStatus['img-1'] = 404
      ..resourceBytes.remove('img-1');
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    await module.pullForPage(resPageId);

    final page = await (db.select(
      db.oneNotePages,
    )..where((t) => t.remoteId.equals(resPageId))).getSingleOrNull();
    expect(page, isNotNull);
    expect(page!.remoteHtml, contains('Page text survives'));

    final img = await resourceByRemote(db, 'img-1');
    expect(img, isNotNull);
    expect(img!.attachmentId, isNull);
  });

  test('size cap rejection throws typed failure', () async {
    final fake = FakeResourceServer()
      ..resourceBytes['img-1'] =
          'X' * (OneNoteResourcesModule.maxResourceBytes + 1);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    expect(
      () => module.pullForPage(resPageId),
      throwsA(isA<OneNoteResourceSizeExceededException>()),
    );
  });

  test('ink resource is preserved and not downloaded', () async {
    final fake = FakeResourceServer()
      ..pageHtml[resPageId] =
          '<html><body><p>Text</p>'
          '```onenote-ink\n<ink><img src="/me/onenote/resources/ink-1/content" /></ink>\n```'
          '</body></html>';
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    await module.pullForPage(resPageId);
    expect(fake.resourceGets, isNot(contains('ink-1')));

    final page = await (db.select(
      db.oneNotePages,
    )..where((t) => t.remoteId.equals(resPageId))).getSingleOrNull();
    expect(page!.remoteHtml, contains('onenote-ink'));
    expect(page.remoteHtml, contains('ink-1'));
  });

  test('push uploads local attachment and records remote id', () async {
    final fake = FakeResourceServer();
    // Seed a page row with a linked attachment reference.
    final page = await _ensurePageRow(db, resPageId);
    final attFile = File('${dir.path}/att-1.bin');
    await attFile.writeAsBytes('LOCALBYTES'.codeUnits);
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-1',
            ownerType: 'note',
            ownerId: page.id,
            path: attFile.path,
            mime: const Value('text/plain'),
            size: const Value('LOCALBYTES'.length),
            createdAt: 1,
          ),
        );
    await (db.update(
      db.oneNotePages,
    )..where((t) => t.id.equals(page.id))).write(
      OneNotePagesCompanion(remoteHtml: const Value('See attachment://att-1')),
    );

    final module = OneNoteResourcesModule(db, fake, resAccount, dir);
    final pushed = await module.pushForPage(resPageId);
    expect(pushed, 1);
    expect(fake.postCount, 1);

    final row = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.attachmentId.equals('att-1'))).getSingleOrNull();
    expect(row, isNotNull);
    expect(row!.remoteId, 'remote-uploaded');
  });

  test('rewriteLinks replaces attachment links with remote urls', () async {
    final fake = FakeResourceServer();
    final page = await _ensurePageRow(db, resPageId);
    final attFile = File('${dir.path}/att-2.bin');
    await attFile.writeAsBytes('X'.codeUnits);
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            id: 'att-2',
            ownerType: 'note',
            ownerId: page.id,
            path: attFile.path,
            mime: const Value('text/plain'),
            size: const Value(1),
            createdAt: 1,
          ),
        );
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-2',
            attachmentId: const Value('att-2'),
            pageId: page.id,
            remoteId: const Value('remote-2'),
            contentType: const Value('text/plain'),
            size: const Value(1),
            remoteUrl: const Value('/me/onenote/resources/remote-2/content'),
          ),
        );
    await (db.update(
      db.oneNotePages,
    )..where((t) => t.id.equals(page.id))).write(
      OneNotePagesCompanion(
        remoteHtml: const Value('Link attachment://att-2 here'),
      ),
    );

    final module = OneNoteResourcesModule(db, fake, resAccount, dir);
    final rewritten = await module.rewriteLinks(resPageId);
    expect(rewritten, contains('/me/onenote/resources/remote-2/content'));
    expect(rewritten, isNot(contains('attachment://att-2')));

    final updated = await (db.select(
      db.oneNotePages,
    )..where((t) => t.id.equals(page.id))).getSingle();
    expect(
      updated.remoteHtml,
      contains('/me/onenote/resources/remote-2/content'),
    );
  });
}

Future<OneNotePage> _ensurePageRow(AppDatabase db, String remoteId) async {
  final existing = await (db.select(
    db.oneNotePages,
  )..where((t) => t.remoteId.equals(remoteId))).getSingleOrNull();
  if (existing != null) return existing;
  final id = newId();
  await db
      .into(db.oneNotePages)
      .insert(
        OneNotePagesCompanion.insert(
          id: id,
          account: resAccount,
          notebookId: '',
          sectionId: '',
          remoteId: remoteId,
          noteId: const Value(null),
        ),
      );
  return (db.select(
    db.oneNotePages,
  )..where((t) => t.id.equals(id))).getSingle();
}
