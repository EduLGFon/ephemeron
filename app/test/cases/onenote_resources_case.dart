import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/resources.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

const String resAccount = 'acct@example.com';
const String resPageId = 'page-1';

class RecordedMultipart {
  const RecordedMultipart({
    required this.method,
    required this.path,
    required this.parts,
  });

  final String method;
  final String path;
  final List<MultipartPart> parts;
}

/// Simulates a write failure after the first attachment has been installed.
class FailOnSecondAttachmentModule extends OneNoteResourcesModule {
  FailOnSecondAttachmentModule(
    super.db,
    super.client,
    super.account,
    super.dir,
  );

  int _ids = 0;

  @override
  String newIdValue() {
    _ids++;
    if (_ids == 2) throw StateError('simulated second attachment failure');
    return super.newIdValue();
  }
}

class FakeResourceServer implements MicrosoftGraphRequestClient {
  FakeResourceServer() {
    pageHtml[resPageId] =
        '<html><head><title>P</title></head><body>'
        '<p>Page text survives</p>'
        '<img src="/me/onenote/resources/img-1/content" data-src-type="image/png" />'
        '<object data="/me/onenote/resources/file-1/content" data-attachment="doc.pdf" type="application/pdf" />'
        '</body></html>';
    resourceBytes['img-1'] = Uint8List.fromList(utf8.encode('IMAGEBYTES'));
    resourceBytes['file-1'] = Uint8List.fromList(utf8.encode('FILEBYTES'));
  }

  final Map<String, String> pageHtml = <String, String>{};
  final Map<String, Uint8List> resourceBytes = <String, Uint8List>{};
  final Map<String, int> resourceStatus = <String, int>{};
  final Map<String, int> metadataStatus = <String, int>{};
  final Map<String, String> resourceEtags = <String, String>{};
  final List<String> resourceGets = <String>[];
  final List<String> metadataGets = <String>[];
  final List<String> contentGets = <String>[];
  final List<Map<String, String>?> contentHeaders = <Map<String, String>?>[];
  final List<RecordedMultipart> uploads = <RecordedMultipart>[];
  String nextRemoteId = 'remote-uploaded';
  int multipartStatus = 0;
  bool honorIfNoneMatch = true;
  Map<String, dynamic>? uploadResponse;

  int get resourceGetCount => resourceGets.length;
  int get postCount => uploads.length;

  static String _base(String path) => path.split('?').first;

  static String _resourceId(String path) => path.split('/')[4];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    final base = _base(path);
    if (method == 'GET' &&
        base.startsWith('/me/onenote/resources/') &&
        !base.endsWith('/content')) {
      final id = _resourceId(base);
      metadataGets.add(id);
      final status = metadataStatus[id];
      if (status != null && status >= 400) {
        throw MicrosoftGraphException(status, 'metadata failure');
      }
      final etag = resourceEtags[id];
      return etag == null
          ? <String, dynamic>{}
          : <String, dynamic>{'@odata.etag': etag};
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
    final base = _base(path);
    if (method == 'GET' &&
        base.startsWith('/me/onenote/pages/') &&
        base.endsWith('/content')) {
      final id = base.split('/')[4];
      contentGets.add(id);
      return pageHtml[id] ?? '';
    }
    return '';
  }

  Future<Uint8List> requestBytes(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    final base = _base(path);
    if (method != 'GET' ||
        !base.startsWith('/me/onenote/resources/') ||
        !base.endsWith('/content')) {
      throw MicrosoftGraphException(0, 'unexpected binary request');
    }
    final id = _resourceId(base);
    resourceGets.add(id);
    contentHeaders.add(
      headers == null ? null : Map<String, String>.from(headers),
    );
    if (honorIfNoneMatch) {
      final etag = resourceEtags[id];
      if (etag != null && headers?['If-None-Match'] == etag) {
        throw MicrosoftGraphException(304, 'Not Modified');
      }
    }
    final status = resourceStatus[id];
    if (status != null && status >= 400) {
      throw MicrosoftGraphException(status, 'binary failure');
    }
    final bytes = resourceBytes[id];
    if (bytes == null) {
      throw MicrosoftGraphException(404, 'ErrorItemNotFound');
    }
    return bytes;
  }

  Future<Map<String, dynamic>> requestMultipart(
    String method,
    String path, {
    required List<MultipartPart> parts,
    Map<String, String>? headers,
  }) async {
    uploads.add(
      RecordedMultipart(
        method: method,
        path: path,
        parts: List<MultipartPart>.from(parts),
      ),
    );
    if (multipartStatus >= 400) {
      throw MicrosoftGraphException(multipartStatus, 'upload failure');
    }
    if (uploadResponse != null) return uploadResponse!;
    final resourceParts = parts
        .where((part) => part.name != 'Presentation')
        .toList();
    final items = <Map<String, dynamic>>[];
    for (var i = 0; i < resourceParts.length; i++) {
      final id = i == 0 ? nextRemoteId : '$nextRemoteId-$i';
      items.add(<String, dynamic>{
        'id': id,
        'name': resourceParts[i].filename,
        'contentUrl': '/me/onenote/resources/$id/content',
        '@odata.etag': 'upload-etag',
      });
    }
    return <String, dynamic>{'value': items};
  }
}

Future<List<OneNoteResource>> resourcesFor(AppDatabase db) =>
    db.select(db.oneNoteResources).get();

Future<OneNoteResource?> resourceByRemote(AppDatabase db, String remoteId) =>
    (db.select(
      db.oneNoteResources,
    )..where((t) => t.remoteId.equals(remoteId))).getSingleOrNull();

Future<Attachment?> attachmentById(AppDatabase db, String id) => (db.select(
  db.attachments,
)..where((t) => t.id.equals(id))).getSingleOrNull();

Future<OneNotePage> seedPage(
  AppDatabase db, {
  String remoteId = resPageId,
  String? noteId,
  String? html,
}) async {
  final id = newId();
  await db
      .into(db.oneNotePages)
      .insert(
        OneNotePagesCompanion.insert(
          id: id,
          account: resAccount,
          notebookId: 'nb-1',
          sectionId: 'sec-1',
          remoteId: remoteId,
          noteId: Value(noteId),
          remoteHtml: Value(html),
        ),
      );
  return (db.select(
    db.oneNotePages,
  )..where((t) => t.id.equals(id))).getSingle();
}

Future<Attachment> seedAttachment(
  AppDatabase db,
  Directory dir,
  String id,
  Uint8List bytes, {
  String mime = 'application/octet-stream',
}) async {
  final file = File('${dir.path}/$id.bin');
  await file.writeAsBytes(bytes);
  await db
      .into(db.attachments)
      .insert(
        AttachmentsCompanion.insert(
          id: id,
          ownerType: 'note',
          ownerId: 'n-1',
          path: file.path,
          mime: Value(mime),
          size: Value(bytes.length),
          hash: const Value(null),
          createdAt: 1,
        ),
      );
  return (db.select(db.attachments)..where((t) => t.id.equals(id))).getSingle();
}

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

  test('pull stores exact non-UTF8 bytes, size and content digest', () async {
    final png = Uint8List.fromList(<int>[
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, // PNG signature
      0xff, 0xff, 0xfe, 0x80, 0x00, 0xff, // non-UTF8 payload
    ]);
    final fake = FakeResourceServer()..resourceBytes['img-1'] = png;
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    expect(await module.pullForPage(resPageId), 2);
    final row = await resourceByRemote(db, 'img-1');
    expect(row, isNotNull);
    expect(row!.size, png.length);
    expect(fake.resourceGets.where((id) => id == 'img-1'), hasLength(1));

    final attachment = await attachmentById(db, row.attachmentId!);
    expect(attachment, isNotNull);
    expect(attachment!.size, png.length);
    expect(attachment.hash, fnv1a64Hex(png));
    expect(await File(attachment.path).readAsBytes(), png);
    expect(attachment.path, startsWith(dir.path));
  });

  test('missing binary keeps page text and records no attachment', () async {
    final fake = FakeResourceServer()
      ..resourceStatus['img-1'] = 404
      ..resourceBytes.remove('img-1');
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    await module.pullForPage(resPageId);
    final page = await (db.select(
      db.oneNotePages,
    )..where((t) => t.remoteId.equals(resPageId))).getSingle();
    expect(page.remoteHtml, contains('Page text survives'));
    final img = await resourceByRemote(db, 'img-1');
    expect(img, isNotNull);
    expect(img!.attachmentId, isNull);
    expect(img.size, isNull);
  });

  test('auth, forbidden, throttling and server failures propagate', () async {
    for (final status in <int>[401, 403, 429, 500]) {
      final fake = FakeResourceServer()..resourceStatus['img-1'] = status;
      await seedPage(db, remoteId: 'page-$status');
      fake.pageHtml['page-$status'] = fake.pageHtml[resPageId]!;
      final module = OneNoteResourcesModule(db, fake, resAccount, dir);

      await expectLater(
        module.pullForPage('page-$status'),
        throwsA(
          isA<MicrosoftGraphException>().having(
            (error) => error.status,
            'status',
            status,
          ),
        ),
      );
      expect(fake.resourceGets, contains('img-1'));
      expect(await resourceByRemote(db, 'img-1'), isNull);
      expect(await db.select(db.attachments).get(), isEmpty);
    }
  });

  test('metadata failures propagate', () async {
    final fake = FakeResourceServer()..metadataStatus['img-1'] = 429;
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);
    await expectLater(
      module.pullForPage(resPageId),
      throwsA(
        isA<MicrosoftGraphException>().having(
          (error) => error.status,
          'status',
          429,
        ),
      ),
    );
    expect(fake.resourceGets, isEmpty);
  });

  test('pull caps reject before any row or file is written', () async {
    final huge = FakeResourceServer()
      ..resourceBytes['img-1'] = Uint8List(
        OneNoteResourcesModule.maxResourceBytes + 1,
      );
    await seedPage(db);
    await expectLater(
      OneNoteResourcesModule(db, huge, resAccount, dir).pullForPage(resPageId),
      throwsA(isA<OneNoteResourceSizeExceededException>()),
    );
    expect(await resourcesFor(db), isEmpty);
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(dir.listSync(), isEmpty);

    final fake = FakeResourceServer()
      ..resourceBytes['img-1'] = Uint8List.fromList(List<int>.filled(64, 0xff));
    final page = await seedPage(db, remoteId: 'page-cap');
    fake.pageHtml['page-cap'] = fake.pageHtml[resPageId]!;
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-existing',
            pageId: page.id,
            remoteId: const Value('other'),
            size: Value(OneNoteResourcesModule.maxPageResourceBytes - 16),
          ),
        );
    await expectLater(
      OneNoteResourcesModule(db, fake, resAccount, dir).pullForPage('page-cap'),
      throwsA(isA<OneNoteResourcePageCapExceededException>()),
    );
    expect(await resourceByRemote(db, 'img-1'), isNull);
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('etag short-circuits download and refreshes on change', () async {
    final fake = FakeResourceServer()
      ..resourceEtags['img-1'] = 'v1'
      ..resourceEtags['file-1'] = 'v1';
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    expect(await module.pullForPage(resPageId), 2);
    expect((await resourceByRemote(db, 'img-1'))!.etag, 'v1');
    final before = fake.resourceGetCount;

    expect(await module.pullForPage(resPageId), 0);
    expect(fake.resourceGetCount, before);

    final updated = Uint8List.fromList(<int>[0xff, 0xd8, 0xff, 0x00]);
    fake
      ..resourceEtags['img-1'] = 'v2'
      ..resourceBytes['img-1'] = updated;
    expect(await module.pullForPage(resPageId), 1);
    expect(fake.resourceGetCount, before + 1);
    final row = (await resourceByRemote(db, 'img-1'))!;
    expect(row.etag, 'v2');
    expect(row.size, updated.length);
    final attachment = (await attachmentById(db, row.attachmentId!))!;
    expect(await File(attachment.path).readAsBytes(), updated);
    expect(attachment.hash, fnv1a64Hex(updated));
  });

  test(
    'content downloads never send If-None-Match (304-honoring fake)',
    () async {
      final fake = FakeResourceServer()
        ..resourceEtags['img-1'] = 'v1'
        ..resourceEtags['file-1'] = 'v1';
      await seedPage(db);
      final module = OneNoteResourcesModule(db, fake, resAccount, dir);

      expect(await module.pullForPage(resPageId), 2);
      expect(fake.resourceGets, hasLength(2));
      expect(fake.contentHeaders, hasLength(2));
      expect(
        fake.contentHeaders.every(
          (headers) => headers == null || !headers.containsKey('If-None-Match'),
        ),
        isTrue,
      );
      expect((await resourceByRemote(db, 'img-1'))!.etag, 'v1');
      expect((await resourceByRemote(db, 'file-1'))!.etag, 'v1');

      final changed = Uint8List.fromList(<int>[0xff, 0xd8, 0xff]);
      fake
        ..resourceEtags['img-1'] = 'v2'
        ..resourceBytes['img-1'] = changed;
      expect(await module.pullForPage(resPageId), 1);
      expect(
        fake.contentHeaders
            .skip(2)
            .every(
              (headers) =>
                  headers == null || !headers.containsKey('If-None-Match'),
            ),
        isTrue,
      );
      final row = (await resourceByRemote(db, 'img-1'))!;
      expect(row.etag, 'v2');
      final attachment = (await attachmentById(db, row.attachmentId!))!;
      expect(await File(attachment.path).readAsBytes(), changed);
    },
  );

  test('failed pull restores old attachment after a replacement', () async {
    await seedPage(db);
    await OneNoteResourcesModule(
      db,
      FakeResourceServer(),
      resAccount,
      dir,
    ).pullForPage(resPageId);
    final oldRow = (await resourceByRemote(db, 'img-1'))!;
    final oldId = oldRow.attachmentId!;
    final oldPath = (await attachmentById(db, oldId))!.path;
    final oldBytes = await File(oldPath).readAsBytes();

    final fake = FakeResourceServer()
      ..resourceEtags['img-1'] = 'v2'
      ..resourceBytes['img-1'] = Uint8List.fromList(<int>[9, 8, 7]);
    await expectLater(
      FailOnSecondAttachmentModule(
        db,
        fake,
        resAccount,
        dir,
      ).pullForPage(resPageId),
      throwsA(isA<StateError>()),
    );

    final row = (await resourceByRemote(db, 'img-1'))!;
    expect(row.attachmentId, oldId);
    expect(row.etag, oldRow.etag);
    expect(row.size, oldRow.size);
    expect(await attachmentById(db, oldId), isNotNull);
    expect(File(oldPath).existsSync(), isTrue);
    expect(await File(oldPath).readAsBytes(), oldBytes);
    expect(await resourceByRemote(db, 'file-1'), isNotNull);
    expect(await db.select(db.attachments).get(), hasLength(2));
    expect(dir.listSync(), hasLength(2));
  });

  test('failed pull removes missing-resource marker rows', () async {
    final fake = FakeResourceServer()
      ..resourceStatus['img-1'] = 404
      ..resourceBytes.remove('img-1');
    await seedPage(db);
    final blocker = File('${dir.path}/blocked');
    await blocker.writeAsString('not a directory');

    await expectLater(
      OneNoteResourcesModule(
        db,
        fake,
        resAccount,
        blocker.path,
      ).pullForPage(resPageId),
      throwsA(isA<FileSystemException>()),
    );
    expect(await resourcesFor(db), isEmpty);
    expect(await db.select(db.attachments).get(), isEmpty);
  });

  test('re-download removes orphaned old attachment row and file', () async {
    final fake = FakeResourceServer()
      ..pageHtml[resPageId] = '<html><body><img src="/me/onenote/resources/img-1/content" /></body></html>'
      ..resourceEtags['img-1'] = 'old';
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    await module.pullForPage(resPageId);
    final oldRow = (await resourceByRemote(db, 'img-1'))!;
    final oldId = oldRow.attachmentId!;
    final oldAttachment = (await attachmentById(db, oldId))!;
    final oldPath = oldAttachment.path;
    expect(File(oldPath).existsSync(), isTrue);

    final bytes = Uint8List.fromList(<int>[0x00, 0xff, 0x89, 0x50]);
    fake
      ..resourceEtags['img-1'] = 'new'
      ..resourceBytes['img-1'] = bytes;
    await module.pullForPage(resPageId);

    expect(await attachmentById(db, oldId), isNull);
    expect(File(oldPath).existsSync(), isFalse);
    final newRow = (await resourceByRemote(db, 'img-1'))!;
    expect(newRow.attachmentId, isNot(oldId));
    expect(
      await File((await attachmentById(db, newRow.attachmentId!))!.path)
          .readAsBytes(),
      bytes,
    );
  });

  test(
    'push uploads real bytes as multipart and keeps note body unchanged',
    () async {
      final binary = Uint8List.fromList(<int>[0x89, 0x50, 0xff, 0xfe, 0x00]);
      final fake = FakeResourceServer();
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n-1',
              title: const Value('T'),
              body: const Value('Markdown ![img](attachment://att-1) stays'),
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      final page = await seedPage(
        db,
        noteId: 'n-1',
        html:
            '<p>keep</p><object data="attachment://att-1" '
            'data-attachment="doc.pdf" type="image/png" />',
      );
      await seedAttachment(db, dir, 'att-1', binary, mime: 'image/png');

      final pushed = await OneNoteResourcesModule(
        db,
        fake,
        resAccount,
        dir,
      ).pushForPage(resPageId);
      expect(pushed, 1);
      expect(fake.uploads, hasLength(1));
      final upload = fake.uploads.single;
      expect(upload.method, 'POST');
      expect(upload.path, '/me/onenote/pages/$resPageId/resources');
      expect(upload.parts, hasLength(2));
      expect(upload.parts.first.name, 'Presentation');
      expect(utf8.decode(upload.parts.first.bytes), contains('keep'));

      final part = upload.parts[1];
      expect(part.name, 'att-1');
      expect(part.filename, 'doc.pdf');
      expect(part.contentType, 'image/png');
      expect(part.bytes, binary);

      final row = await (db.select(
        db.oneNoteResources,
      )..where((t) => t.attachmentId.equals('att-1'))).getSingleOrNull();
      expect(row, isNotNull);
      expect(row!.remoteId, 'remote-uploaded');
      expect(row.size, binary.length);

      final note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals('n-1'))).getSingle();
      expect(note.body, 'Markdown ![img](attachment://att-1) stays');
      final stored = await (db.select(
        db.oneNotePages,
      )..where((t) => t.id.equals(page.id))).getSingle();
      expect(stored.remoteHtml, contains('attachment://att-1'));
    },
  );

  test('push caps reject before upload or any row is written', () async {
    final fake = FakeResourceServer();
    await seedPage(
      db,
      html: '<object data="attachment://att-big" data-attachment="big.bin" />',
    );
    await seedAttachment(
      db,
      dir,
      'att-big',
      Uint8List(OneNoteResourcesModule.maxResourceBytes + 1),
    );
    await expectLater(
      OneNoteResourcesModule(db, fake, resAccount, dir).pushForPage(resPageId),
      throwsA(isA<OneNoteResourceSizeExceededException>()),
    );
    expect(fake.uploads, isEmpty);
    expect(await resourcesFor(db), isEmpty);

    final pageCap = FakeResourceServer();
    final page = await seedPage(
      db,
      remoteId: 'page-push-cap',
      html: '<object data="attachment://att-small" data-attachment="s.bin" />',
    );
    await seedAttachment(
      db,
      dir,
      'att-small',
      Uint8List.fromList(<int>[1, 2, 3]),
    );
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-large',
            pageId: page.id,
            remoteId: const Value('large'),
            size: Value(OneNoteResourcesModule.maxPageResourceBytes),
          ),
        );
    await expectLater(
      OneNoteResourcesModule(
        db,
        pageCap,
        resAccount,
        dir,
      ).pushForPage('page-push-cap'),
      throwsA(isA<OneNoteResourcePageCapExceededException>()),
    );
    expect(pageCap.uploads, isEmpty);
    expect(await resourceByRemote(db, 'large'), isNotNull);
    expect(
      await (db.select(
        db.oneNoteResources,
      )..where((t) => t.attachmentId.equals('att-small'))).get(),
      isEmpty,
    );
  });

  test('push cap counts existing and skipped resource bytes once', () async {
    final fake = FakeResourceServer();
    final page = await seedPage(
      db,
      html:
          '<object data="attachment://att-present" '
          'data-attachment="p.bin" />'
          '<object data="attachment://att-skip" '
          'data-attachment="s.bin" />',
    );
    await seedAttachment(db, dir, 'att-present', Uint8List(10));
    await seedAttachment(db, dir, 'att-skip', Uint8List(10));
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-present',
            pageId: page.id,
            attachmentId: const Value('att-present'),
            size: const Value(10),
          ),
        );
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-skip',
            pageId: page.id,
            attachmentId: const Value('att-skip'),
            remoteId: const Value('pushed-before'),
            size: Value(OneNoteResourcesModule.maxPageResourceBytes - 20),
          ),
        );

    final pushed = await OneNoteResourcesModule(
      db,
      fake,
      resAccount,
      dir,
    ).pushForPage(resPageId);
    expect(pushed, 1);
    expect(fake.uploads, hasLength(1));
    expect(fake.uploads.single.parts, hasLength(2));
    expect(fake.uploads.single.parts[1].name, 'att-present');
    final present = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.id.equals('r-present'))).getSingle();
    expect(present.remoteId, 'remote-uploaded');
    final skipped = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.id.equals('r-skip'))).getSingle();
    expect(skipped.remoteId, 'pushed-before');
  });

  test('malformed multipart success leaves the upload retryable', () async {
    final fake = FakeResourceServer();
    final page = await seedPage(
      db,
      html:
          '<object data="attachment://att-bad" '
          'data-attachment="bad.bin" />',
    );
    await seedAttachment(
      db,
      dir,
      'att-bad',
      Uint8List.fromList(<int>[1, 2, 3]),
    );
    await db
        .into(db.oneNoteResources)
        .insert(
          OneNoteResourcesCompanion.insert(
            id: 'r-retry',
            pageId: page.id,
            attachmentId: const Value('att-bad'),
          ),
        );
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    Future<void> expectUnlinked() async {
      final row = await (db.select(
        db.oneNoteResources,
      )..where((t) => t.id.equals('r-retry'))).getSingle();
      expect(row.attachmentId, 'att-bad');
      expect(row.remoteId, isNull);
      expect(row.remoteUrl, isNull);
    }

    // Missing id: the local attachment id must not be fabricated as remote.
    fake.uploadResponse = <String, dynamic>{
      'value': <dynamic>[
        <String, dynamic>{
          'name': 'bad.bin',
          'contentUrl': '/me/onenote/resources/fabricated/content',
        },
      ],
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // Real id without a content URL is still malformed.
    fake.uploadResponse = <String, dynamic>{
      'name': 'bad.bin',
      'id': 'remote-without-url',
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // Index correspondence must agree with the returned part name.
    fake.uploadResponse = <String, dynamic>{
      'value': <dynamic>[
        <String, dynamic>{
          'id': 'remote-wrong-name',
          'name': 'other.bin',
          'contentUrl': '/me/onenote/resources/remote-wrong-name/content',
        },
      ],
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // A valid response on the next sync links the very same row.
    fake.uploadResponse = null;
    expect(await module.pushForPage(resPageId), 1);
    final linked = await (db.select(
      db.oneNoteResources,
    )..where((t) => t.id.equals('r-retry'))).getSingle();
    expect(linked.remoteId, 'remote-uploaded');
    expect(linked.remoteUrl, '/me/onenote/resources/remote-uploaded/content');
    expect(fake.uploads, hasLength(4));
  });

  test('reordered multi-upload response maps by echoed name', () async {
    final fake = FakeResourceServer()
      ..uploadResponse = <String, dynamic>{
        'value': <dynamic>[
          <String, dynamic>{
            'id': 'remote-b',
            'name': 'b.bin',
            'contentUrl': '/me/onenote/resources/remote-b/content',
          },
          <String, dynamic>{
            'id': 'remote-a',
            'name': 'a.bin',
            'contentUrl': '/me/onenote/resources/remote-a/content',
          },
        ],
      };
    await seedPage(
      db,
      html:
          '<object data="attachment://att-a" '
          'data-attachment="a.bin" />'
          '<object data="attachment://att-b" '
          'data-attachment="b.bin" />',
    );
    await seedAttachment(db, dir, 'att-a', Uint8List.fromList(<int>[1]));
    await seedAttachment(db, dir, 'att-b', Uint8List.fromList(<int>[2]));

    expect(
      await OneNoteResourcesModule(
        db,
        fake,
        resAccount,
        dir,
      ).pushForPage(resPageId),
      2,
    );
    final rows = await resourcesFor(db);
    expect(rows, hasLength(2));
    final a = rows.firstWhere((row) => row.attachmentId == 'att-a');
    final b = rows.firstWhere((row) => row.attachmentId == 'att-b');
    expect(a.remoteId, 'remote-a');
    expect(a.remoteUrl, '/me/onenote/resources/remote-a/content');
    expect(b.remoteId, 'remote-b');
    expect(b.remoteUrl, '/me/onenote/resources/remote-b/content');
    expect(fake.uploads.single.parts, hasLength(3));
  });

  test('multi-upload name mismatches leave all rows unlinked', () async {
    final fake = FakeResourceServer();
    final page = await seedPage(
      db,
      html:
          '<object data="attachment://att-a" '
          'data-attachment="a.bin" />'
          '<object data="attachment://att-b" '
          'data-attachment="b.bin" />',
    );
    await seedAttachment(db, dir, 'att-a', Uint8List.fromList(<int>[1]));
    await seedAttachment(db, dir, 'att-b', Uint8List.fromList(<int>[2]));
    for (final id in <String>['att-a', 'att-b']) {
      await db
          .into(db.oneNoteResources)
          .insert(
            OneNoteResourcesCompanion.insert(
              id: 'r-$id',
              pageId: page.id,
              attachmentId: Value(id),
            ),
          );
    }
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    Future<void> expectUnlinked() async {
      final rows = await resourcesFor(db);
      expect(rows, hasLength(2));
      for (final row in rows) {
        expect(row.remoteId, isNull);
        expect(row.remoteUrl, isNull);
      }
    }

    // A missing echoed name cannot identify the second upload.
    fake.uploadResponse = <String, dynamic>{
      'value': <dynamic>[
        <String, dynamic>{
          'id': 'remote-a',
          'name': 'a.bin',
          'contentUrl': '/me/onenote/resources/remote-a/content',
        },
        <String, dynamic>{
          'id': 'remote-b',
          'contentUrl': '/me/onenote/resources/remote-b/content',
        },
      ],
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // A duplicated echoed name would cross-link one attachment twice.
    fake.uploadResponse = <String, dynamic>{
      'value': <dynamic>[
        <String, dynamic>{
          'id': 'remote-x',
          'name': 'a.bin',
          'contentUrl': '/me/onenote/resources/remote-x/content',
        },
        <String, dynamic>{
          'id': 'remote-y',
          'name': 'a.bin',
          'contentUrl': '/me/onenote/resources/remote-y/content',
        },
      ],
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // An echoed name that matches no upload is equally invalid.
    fake.uploadResponse = <String, dynamic>{
      'value': <dynamic>[
        <String, dynamic>{
          'id': 'remote-x',
          'name': 'c.bin',
          'contentUrl': '/me/onenote/resources/remote-x/content',
        },
        <String, dynamic>{
          'id': 'remote-y',
          'name': 'b.bin',
          'contentUrl': '/me/onenote/resources/remote-y/content',
        },
      ],
    };
    await expectLater(
      module.pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    await expectUnlinked();

    // Once the response is fixed, the same two rows become linkable.
    fake.uploadResponse = null;
    expect(await module.pushForPage(resPageId), 2);
    final rows = await resourcesFor(db);
    expect(
      rows.firstWhere((row) => row.attachmentId == 'att-a').remoteId,
      'remote-uploaded',
    );
    expect(
      rows.firstWhere((row) => row.attachmentId == 'att-b').remoteId,
      'remote-uploaded-1',
    );
  });

  test('multi-upload requires unique echoed filenames', () async {
    final fake = FakeResourceServer();
    await seedPage(
      db,
      html:
          '<object data="attachment://att-a" '
          'data-attachment="same.bin" />'
          '<object data="attachment://att-b" '
          'data-attachment="same.bin" />',
    );
    await seedAttachment(db, dir, 'att-a', Uint8List.fromList(<int>[1]));
    await seedAttachment(db, dir, 'att-b', Uint8List.fromList(<int>[2]));

    await expectLater(
      OneNoteResourcesModule(db, fake, resAccount, dir).pushForPage(resPageId),
      throwsA(isA<OneNoteResourceUploadResponseException>()),
    );
    expect(await resourcesFor(db), isEmpty);
  });

  test('placeholder pages are rejected instead of invented', () async {
    final fake = FakeResourceServer();
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);
    await expectLater(
      module.pullForPage('unknown-page'),
      throwsA(isA<OneNotePageMissingException>()),
    );
    await expectLater(
      module.pushForPage('unknown-page'),
      throwsA(isA<OneNotePageMissingException>()),
    );
    expect(await db.select(db.oneNotePages).get(), isEmpty);
    expect(fake.contentGets, isEmpty);
  });

  test('paired and self-closing ink plus raw fences are preserved', () async {
    const paired =
        '<one:ink:shape id="i1"><img src="/me/onenote/resources/ink-1/content" /></one:ink:shape>';
    const selfClosing =
        '<ink:stroke data-fullres-src="/me/onenote/resources/ink-2/content" />';
    const fence =
        '```onenote-raw\n'
        '<img src="/me/onenote/resources/ink-3/content" />\n```';
    final html =
        '<html><body><p>text</p>$paired$selfClosing$fence'
        '<img src="/me/onenote/resources/img-1/content" /></body></html>';
    final fake = FakeResourceServer()..pageHtml[resPageId] = html;
    await seedPage(db);
    final module = OneNoteResourcesModule(db, fake, resAccount, dir);

    expect(await module.pullForPage(resPageId), 1);
    expect(fake.resourceGets, isNot(contains('ink-1')));
    expect(fake.resourceGets, isNot(contains('ink-2')));
    expect(fake.resourceGets, isNot(contains('ink-3')));
    final page = await (db.select(
      db.oneNotePages,
    )..where((t) => t.remoteId.equals(resPageId))).getSingle();
    expect(page.remoteHtml, contains(paired));
    expect(page.remoteHtml, contains(selfClosing));
    expect(page.remoteHtml, contains(fence));

    await module.rewriteLinks(resPageId);
    final after = await (db.select(
      db.oneNotePages,
    )..where((t) => t.id.equals(page.id))).getSingle();
    expect(after.remoteHtml, contains(paired));
    expect(after.remoteHtml, contains(selfClosing));
    expect(after.remoteHtml, contains(fence));
  });

  test('rewriteLinks changes display HTML only, never editable body', () async {
    const body = 'My own text attachment://att-2 do not touch';
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n-2',
            title: const Value('T'),
            body: const Value(body),
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await seedAttachment(db, dir, 'att-2', Uint8List.fromList(<int>[1]));
    final page = await seedPage(
      db,
      noteId: 'n-2',
      html: '<p>Link attachment://att-2 here</p>',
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

    final rewritten = await OneNoteResourcesModule(
      db,
      FakeResourceServer(),
      resAccount,
      dir,
    ).rewriteLinks(resPageId);
    expect(rewritten, contains('/me/onenote/resources/remote-2/content'));
    expect(rewritten, isNot(contains('attachment://att-2')));
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals('n-2'))).getSingle();
    expect(note.body, body);
  });
}
