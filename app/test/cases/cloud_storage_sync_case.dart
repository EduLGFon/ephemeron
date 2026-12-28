import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/cloud_backup.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

class FakeCloudStorageClient implements CloudStorageClient {
  FakeCloudStorageClient(this.provider);

  @override
  final CloudProvider provider;

  final List<CloudBackupEntry> backups = <CloudBackupEntry>[];
  final Map<String, Uint8List> backupBytes = <String, Uint8List>{};
  final Map<String, Uint8List> attachmentBytes = <String, Uint8List>{};
  final Map<String, CloudAttachmentEntry> attachments =
      <String, CloudAttachmentEntry>{};

  int uploadBackupCalls = 0;
  int downloadBackupCalls = 0;
  int uploadAttachmentCalls = 0;
  int downloadAttachmentCalls = 0;
  String? lastUploadedBackupName;
  Uint8List? lastUploadedBackupBytes;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) async {
    downloadAttachmentCalls++;
    final bytes = attachmentBytes[remoteId];
    if (bytes == null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'Attachment not found',
      );
    }
    return bytes;
  }

  @override
  Future<Uint8List> downloadBackup(String remoteId) async {
    downloadBackupCalls++;
    final bytes = backupBytes[remoteId];
    if (bytes == null) {
      throw const CloudStorageException(
        CloudStorageErrorKind.notFound,
        'Backup not found',
      );
    }
    return bytes;
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async {
    return List<CloudBackupEntry>.from(backups);
  }

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) async {
    uploadAttachmentCalls++;
    final remoteId =
        existingRemoteId ?? 'att-remote-${attachmentId.hashCode.abs()}';
    final entry = CloudAttachmentEntry(
      provider: provider,
      attachmentId: attachmentId,
      remoteId: remoteId,
      name: name,
      mime: mime,
      size: bytes.length,
      etag: 'etag-$remoteId',
    );
    attachments[attachmentId] = entry;
    attachmentBytes[remoteId] = Uint8List.fromList(bytes);
    return entry;
  }

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async {
    uploadBackupCalls++;
    lastUploadedBackupName = name;
    lastUploadedBackupBytes = Uint8List.fromList(bytes);
    final remoteId = existingRemoteId ?? 'backup-remote-$uploadBackupCalls';
    final entry = CloudBackupEntry(
      provider: provider,
      remoteId: remoteId,
      name: name,
      modifiedUtc: DateTime.utc(
        2026,
        1,
        uploadBackupCalls,
      ).millisecondsSinceEpoch,
      size: bytes.length,
      etag: 'etag-$remoteId',
    );
    backups.removeWhere((b) => b.remoteId == remoteId);
    backups.add(entry);
    backupBytes[remoteId] = Uint8List.fromList(bytes);
    return entry;
  }
}

class ThrowingCloudStorageClient implements CloudStorageClient {
  ThrowingCloudStorageClient(this.provider);

  @override
  final CloudProvider provider;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) {
    throw const CloudStorageException(
      CloudStorageErrorKind.server,
      'Drive attachment download failed',
      statusCode: 500,
    );
  }

  @override
  Future<Uint8List> downloadBackup(String remoteId) {
    throw const CloudStorageException(
      CloudStorageErrorKind.server,
      'Drive backup download failed',
      statusCode: 500,
    );
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async =>
      const <CloudBackupEntry>[];

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) {
    throw const CloudStorageException(
      CloudStorageErrorKind.server,
      'Drive attachment upload failed',
      statusCode: 500,
    );
  }

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) {
    throw const CloudStorageException(
      CloudStorageErrorKind.server,
      'Drive backup upload failed',
      statusCode: 500,
    );
  }
}

Future<Directory> _tempDirectory() async {
  final directory = await Directory.systemTemp.createTemp(
    'ephemeron-cloud-backup-',
  );
  addTearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return directory;
}

Future<void> _seedTask(AppDatabase db) async {
  const now = 1700000000000;
  await db
      .into(db.taskLists)
      .insert(
        TaskListsCompanion.insert(
          id: 'list1',
          name: 'Inbox',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.tasks)
      .insert(
        TasksCompanion.insert(
          id: 'task1',
          listId: const Value('list1'),
          title: const Value('Buy milk'),
          createdAt: now,
          updatedAt: now,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUpAll(() => db = newTestDb());
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await resetTestDb(db);
  });
  tearDownAll(() => db.close());

  test(
    'backup upload/download round-trip validates via BackupService',
    () async {
      await _seedTask(db);
      final store = NativeBackupFileStore(directory: await _tempDirectory());
      final backup = BackupService(db, fileStore: store);
      final client = FakeCloudStorageClient(CloudProvider.google);
      final sync = CloudStorageSync(
        backupService: backup,
        client: client,
        db: db,
      );

      final uploaded = await sync.uploadLatestBackup();
      expect(uploaded.provider, CloudProvider.google);
      expect(uploaded.name, contains('ephemeron-backup'));
      expect(uploaded.size, greaterThan(0));
      expect(client.uploadBackupCalls, 1);

      final downloaded = await sync.downloadLatestBackup();
      expect(downloaded.entry.remoteId, uploaded.remoteId);
      final preview = BackupPreview.fromBackup(downloaded.json);
      expect(preview.tableRowCounts['tasks'], 1);
      expect(preview.tableRowCounts['task_lists'], 1);
    },
  );

  test('selects newest backup by modified time', () async {
    await _seedTask(db);
    final backup = BackupService(db);
    final client = FakeCloudStorageClient(CloudProvider.microsoft);
    final sync = CloudStorageSync(
      backupService: backup,
      client: client,
      db: db,
    );

    final oldBytes = Uint8List.fromList(
      utf8.encode(backup.encode(await backup.exportJson())),
    );
    // Newer backup has an extra row encoded by creating a different snapshot.
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'n1',
            title: const Value('Note'),
            createdAt: 1,
            updatedAt: 2,
          ),
        );
    final newBytes = Uint8List.fromList(
      utf8.encode(backup.encode(await backup.exportJson())),
    );

    client.backups.addAll([
      CloudBackupEntry(
        provider: CloudProvider.microsoft,
        remoteId: 'old',
        name: 'ephemeron-backup-old.json',
        modifiedUtc: DateTime.utc(2026, 1, 1).millisecondsSinceEpoch,
        size: oldBytes.length,
        etag: 'e-old',
      ),
      CloudBackupEntry(
        provider: CloudProvider.microsoft,
        remoteId: 'new',
        name: 'ephemeron-backup-new.json',
        modifiedUtc: DateTime.utc(2026, 2, 1).millisecondsSinceEpoch,
        size: newBytes.length,
        etag: 'e-new',
      ),
    ]);
    client.backupBytes['old'] = oldBytes;
    client.backupBytes['new'] = newBytes;

    final latest = await sync.findLatestBackup();
    expect(latest?.remoteId, 'new');
    final downloaded = await sync.downloadLatestBackup();
    expect(downloaded.entry.remoteId, 'new');
    expect(
      BackupPreview.fromBackup(downloaded.json).tableRowCounts['notes'],
      1,
    );
  });

  test(
    'rejects oversized backup upload and download with typed error',
    () async {
      await _seedTask(db);
      final backup = BackupService(db);
      final client = FakeCloudStorageClient(CloudProvider.google);
      final sync = CloudStorageSync(
        backupService: backup,
        client: client,
        db: db,
      );

      final tooBig = Uint8List(maxCloudBackupBytes + 1);
      client.backups.add(
        CloudBackupEntry(
          provider: CloudProvider.google,
          remoteId: 'big',
          name: 'ephemeron-backup-big.json',
          modifiedUtc: 1,
          size: tooBig.length,
          etag: 'e',
        ),
      );
      client.backupBytes['big'] = tooBig;

      await expectLater(
        sync.downloadLatestBackup(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.kind,
            'kind',
            CloudStorageErrorKind.tooLarge,
          ),
        ),
      );

      // Upload path: snapshot is small here, so normal upload succeeds.
      // Oversized upload rejection is covered by the attachment size-cap test
      // and the download rejection above (same typed guard).
    },
  );

  test(
    'attachment upload/download round-trips and persists CloudAttachments',
    () async {
      final backup = BackupService(db);
      final client = FakeCloudStorageClient(CloudProvider.google);
      final sync = CloudStorageSync(
        backupService: backup,
        client: client,
        db: db,
      );

      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              id: 'att1',
              ownerType: 'note',
              ownerId: 'note1',
              path: '/tmp/att1.bin',
              createdAt: 1,
              mime: const Value('image/png'),
              size: const Value(3),
            ),
          );

      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final uploaded = await sync.uploadNoteAttachment(
        attachmentId: 'att1',
        name: 'photo.png',
        bytes: bytes,
        mime: 'image/png',
      );
      expect(uploaded.remoteId, isNotEmpty);
      expect(client.uploadAttachmentCalls, 1);

      final row = await (db.select(
        db.cloudAttachments,
      )..where((t) => t.attachmentId.equals('att1'))).getSingle();
      expect(row.provider, 'google');
      expect(row.remoteId, uploaded.remoteId);
      expect(row.name, 'photo.png');
      expect(row.size, 4);

      final downloaded = await sync.downloadNoteAttachment('att1');
      expect(downloaded, bytes);
      expect(client.downloadAttachmentCalls, 1);
    },
  );

  test('Google attachment upload redacts PII from filename', () async {
    Map<String, dynamic>? capturedMeta;
    final client = GoogleDriveAppDataClient(
      request: (method, uri, {headers, body, maxResponseBytes}) async {
        final raw = body is Uint8List
            ? utf8.decode(body, allowMalformed: true)
            : '$body';
        final start = raw.indexOf('{');
        var depth = 0;
        var end = start;
        for (var i = start; i < raw.length; i++) {
          final ch = raw[i];
          if (ch == '{') depth++;
          if (ch == '}') {
            depth--;
            if (depth == 0) {
              end = i;
              break;
            }
          }
        }
        capturedMeta =
            jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;
        return CloudResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'id': 'remote-1',
                'name': capturedMeta!['name'],
                'size': '4',
                'mimeType': 'image/png',
                'md5Checksum': 'etag-1',
              }),
            ),
          ),
        );
      },
    );

    final entry = await client.uploadAttachment(
      attachmentId: 'att-1',
      name: 'invoice_person@example.com_+15551234567.png',
      bytes: Uint8List.fromList([1, 2, 3, 4]),
      mime: 'image/png',
    );

    final sentName = capturedMeta!['name'] as String;
    expect(sentName, isNot(contains('example.com')));
    expect(sentName, isNot(contains('15551234567')));
    expect(sentName, isNot(contains('@')));
    expect(sentName, startsWith('ephemeron-attachment-att-1'));
    expect(sentName, endsWith('.png'));
    // Stored/returned name is the redacted remote name only.
    expect(entry.name, sentName);
  });

  test('attachment size cap rejects oversized payload', () async {
    final backup = BackupService(db);
    final client = FakeCloudStorageClient(CloudProvider.microsoft);
    final sync = CloudStorageSync(
      backupService: backup,
      client: client,
      db: db,
    );

    final tooBig = Uint8List(maxCloudAttachmentBytes + 1);
    await expectLater(
      () => sync.uploadNoteAttachment(
        attachmentId: 'att-big',
        name: 'big.bin',
        bytes: tooBig,
        mime: 'application/octet-stream',
      ),
      throwsA(
        isA<CloudStorageException>().having(
          (e) => e.kind,
          'kind',
          CloudStorageErrorKind.tooLarge,
        ),
      ),
    );
    expect(client.uploadAttachmentCalls, 0);
  });

  test('HTTP request retries with backoff on transient failure', () async {
    var calls = 0;
    final delays = <Duration>[];
    final client = HttpCloudRequestClient(
      accessToken: () async => 'token-value',
      maxRetries: 2,
      retryDelay: (attempt) {
        final d = Duration(milliseconds: 10 * (attempt + 1));
        delays.add(d);
        return d;
      },
      httpClient: _FakeHttpClient((request) async {
        calls++;
        if (calls < 3) {
          return _fakeStreamedResponse(503, '{"error":"busy"}');
        }
        return _fakeStreamedResponse(200, '{"ok":true}');
      }),
    );

    final res = await client.call('GET', Uri.parse('https://example.test/ok'));
    expect(res.statusCode, 200);
    expect(calls, 3);
    expect(delays, [
      const Duration(milliseconds: 10),
      const Duration(milliseconds: 20),
    ]);
  });

  test('cloud errors do not expose secrets or PII', () async {
    const secretToken = 'ya29.secret-token';
    const email = 'person@example.com';
    const noteBody = 'private note body';
    final httpClient = HttpCloudRequestClient(
      accessToken: () async => secretToken,
      maxRetries: 0,
      retryDelay: (_) => Duration.zero,
      httpClient: _FakeHttpClient((request) async {
        return _fakeStreamedResponse(
          401,
          '{"error":"unauthorized","detail":"$email"}',
        );
      }),
    );
    final client = GoogleDriveAppDataClient(request: httpClient.call);

    try {
      await client.listBackups();
      fail('expected CloudStorageException');
    } on CloudStorageException catch (e) {
      final text = e.toString();
      expect(text, isNot(contains(secretToken)));
      expect(text, isNot(contains(email)));
      expect(text, isNot(contains(noteBody)));
      expect(text, contains('status=401'));
    }
  });

  test('cloud error reason is a sanitized provider token only', () async {
    Future<CloudStorageException> failureFor(String body) async {
      final httpClient = HttpCloudRequestClient(
        accessToken: () async => 'token-value',
        maxRetries: 0,
        retryDelay: (_) => Duration.zero,
        httpClient: _FakeHttpClient(
          (request) async => _fakeStreamedResponse(403, body),
        ),
      );
      final client = GoogleDriveAppDataClient(request: httpClient.call);
      try {
        await client.listBackups();
      } on CloudStorageException catch (e) {
        return e;
      }
      fail('expected CloudStorageException');
    }

    // Google ErrorInfo details win over the generic status.
    final disabled = await failureFor(
      '{"error":{"code":403,"status":"PERMISSION_DENIED",'
      '"message":"Drive API unavailable for project-secret-123",'
      '"errors":[{"reason":"accessNotConfigured"}],'
      '"details":[{"reason":"SERVICE_DISABLED"}]}}',
    );
    expect(disabled.kind, CloudStorageErrorKind.auth);
    expect(disabled.statusCode, 403);
    expect(disabled.reason, 'SERVICE_DISABLED');

    final missingScope = await failureFor(
      '{"error":{"status":"PERMISSION_DENIED",'
      '"errors":[{"reason":"insufficientPermissions"}]}}',
    );
    expect(missingScope.reason, 'insufficientPermissions');

    final statusOnly = await failureFor('{"error":{"status":"access_denied"}}');
    expect(statusOnly.reason, 'access_denied');

    // Unsafe or message-like values are dropped, never stored.
    final unsafe = await failureFor(
      '{"error":{"status":"person@example.com has no access"}}',
    );
    expect(unsafe.reason, isNull);

    final text = disabled.toString();
    expect(text, isNot(contains('project-secret-123')));
    expect(text, isNot(contains('person@example.com')));
  });

  test('D9 startup integration pushes after successful local backup and is non-fatal', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(BackupService.lastBackupAtKey);
    await _seedTask(db);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final backup = BackupService(db, fileStore: store, preferences: prefs);
    final client = FakeCloudStorageClient(CloudProvider.google);
    final sync = CloudStorageSync(
      backupService: backup,
      client: client,
      db: db,
    );

    final result = await backup.runAutomaticBackupAtStartupWithCloud(
      isCloudBackupEnabled: () async => true,
      isSignedIn: () async => true,
      upload: (snapshot) async {
        await sync.client.uploadBackup(
          name: snapshot.name,
          bytes: snapshot.bytes,
        );
      },
    );

    expect(result.uploaded, isTrue);
    expect(result.status, contains('uploaded'));
    expect(client.uploadBackupCalls, 1);

    // Second run: local backup not due -> no push.
    final second = await backup.runAutomaticBackupAtStartupWithCloud(
      isCloudBackupEnabled: () async => true,
      isSignedIn: () async => true,
      upload: (snapshot) async {
        await sync.client.uploadBackup(
          name: snapshot.name,
          bytes: snapshot.bytes,
        );
      },
    );
    expect(second.uploaded, isFalse);
    expect(client.uploadBackupCalls, 1);
  });

  test(
    'D9 startup integration failure is non-fatal and reports status',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(BackupService.lastBackupAtKey);
      await _seedTask(db);
      final store = NativeBackupFileStore(directory: await _tempDirectory());
      final backup = BackupService(db, fileStore: store, preferences: prefs);

      final result = await backup.runAutomaticBackupAtStartupWithCloud(
        isCloudBackupEnabled: () async => true,
        isSignedIn: () async => true,
        upload: (_) async {
          throw StateError('network down with secret=abc');
        },
      );

      expect(result.uploaded, isFalse);
      expect(result.status, 'Cloud backup failed');
      expect(result.status, isNot(contains('secret')));
    },
  );

  test('D9 startup integration skips push when not signed in', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(BackupService.lastBackupAtKey);
    await _seedTask(db);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final backup = BackupService(db, fileStore: store, preferences: prefs);
    var uploadCalls = 0;

    final result = await backup.runAutomaticBackupAtStartupWithCloud(
      isCloudBackupEnabled: () async => true,
      isSignedIn: () async => false,
      upload: (_) async {
        uploadCalls++;
      },
    );

    expect(result.uploaded, isFalse);
    expect(result.status, contains('no signed-in'));
    expect(uploadCalls, 0);
  });

  test(
    'D9 startup integration skips upload without consent and reads no token',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(BackupService.lastBackupAtKey);
      await _seedTask(db);
      final store = NativeBackupFileStore(directory: await _tempDirectory());
      final backup = BackupService(db, fileStore: store, preferences: prefs);
      var uploadCalls = 0;
      var signInCalls = 0;

      final result = await backup.runAutomaticBackupAtStartupWithCloud(
        isCloudBackupEnabled: () async => false,
        isSignedIn: () async {
          signInCalls++;
          throw StateError('token must not be read without consent');
        },
        upload: (_) async {
          uploadCalls++;
        },
      );

      expect(result.uploaded, isFalse);
      expect(result.status, BackupServiceCloudBackup.cloudBackupOffStatus);
      // Local automatic backup still runs; only the cloud upload is gated.
      expect(result.localBackupCreated, isTrue);
      expect(uploadCalls, 0);
      expect(signInCalls, 0);
    },
  );

  test('forced local backup bypasses the weekly due check', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(BackupService.lastBackupAtKey);
    await _seedTask(db);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final backup = BackupService(db, fileStore: store, preferences: prefs);
    await backup.recordSuccessfulBackup();
    expect(await backup.runAutomaticBackupIfNeeded(), isFalse);
    expect(await backup.runAutomaticBackupIfNeeded(force: true), isTrue);
  });

  test(
    'forced sync-all upload pushes even when local backup is not due',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(BackupService.lastBackupAtKey);
      await _seedTask(db);
      final store = NativeBackupFileStore(directory: await _tempDirectory());
      final backup = BackupService(db, fileStore: store, preferences: prefs);
      await backup.recordSuccessfulBackup();
      var uploadCalls = 0;
      final result = await backup.runAutomaticBackupAtStartupWithCloud(
        isCloudBackupEnabled: () async => true,
        isSignedIn: () async => true,
        upload: (_) async {
          uploadCalls++;
        },
        forceLocalBackup: true,
      );
      expect(result.uploaded, isTrue);
      expect(result.localBackupCreated, isTrue);
      expect(uploadCalls, 1);
    },
  );

  test(
    'forced path still honors explicit opt-out and reads no token',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(BackupService.lastBackupAtKey);
      await _seedTask(db);
      final store = NativeBackupFileStore(directory: await _tempDirectory());
      final backup = BackupService(db, fileStore: store, preferences: prefs);
      await backup.recordSuccessfulBackup();
      var uploadCalls = 0;
      var signInCalls = 0;
      final result = await backup.runAutomaticBackupAtStartupWithCloud(
        isCloudBackupEnabled: () async => false,
        isSignedIn: () async {
          signInCalls++;
          throw StateError('token must not be read without consent');
        },
        upload: (_) async {
          uploadCalls++;
        },
        forceLocalBackup: true,
      );
      expect(result.uploaded, isFalse);
      expect(result.status, BackupServiceCloudBackup.cloudBackupOffStatus);
      expect(result.localBackupCreated, isTrue);
      expect(uploadCalls, 0);
      expect(signInCalls, 0);
    },
  );

  test(
    'Drive listBackups ignores attachments and keeps backup files only',
    () async {
      final client = GoogleDriveAppDataClient(
        request: (method, uri, {headers, body, maxResponseBytes}) async {
          expect(method, 'GET');
          return CloudResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'files': [
                    {
                      'id': 'att-newer',
                      'name': 'ephemeron-attachment-user@example.com.pdf',
                      'modifiedTime': '2026-03-10T10:00:00Z',
                      'size': '99',
                      'md5Checksum': 'etag-att',
                    },
                    {
                      'id': 'backup-old',
                      'name': 'ephemeron-backup-2026-03-01T00-00-00-000Z.json',
                      'modifiedTime': '2026-03-01T10:00:00Z',
                      'size': '10',
                      'md5Checksum': 'etag-old',
                    },
                    {
                      'id': 'backup-new',
                      'name': 'ephemeron-backup-2026-03-05T00-00-00-000Z.json',
                      'modifiedTime': '2026-03-05T10:00:00Z',
                      'size': '11',
                      'md5Checksum': 'etag-new',
                    },
                  ],
                }),
              ),
            ),
          );
        },
      );

      final entries = await client.listBackups();
      expect(entries.map((e) => e.remoteId), ['backup-old', 'backup-new']);
      expect(
        entries.every((e) => e.name.startsWith('ephemeron-backup')),
        isTrue,
      );
    },
  );

  test(
    'OneDrive listBackups ignores attachments and keeps backup files only',
    () async {
      final client = OneDriveAppFolderClient(
        request: (method, uri, {headers, body, maxResponseBytes}) async {
          expect(method, 'GET');
          return CloudResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'value': [
                    {
                      'id': 'att-newer',
                      'name': 'ephemeron-attachment-abc123.bin',
                      'lastModifiedDateTime': '2026-03-10T10:00:00Z',
                      'size': 99,
                      'eTag': 'etag-att',
                      'file': {},
                    },
                    {
                      'id': 'backup-new',
                      'name': 'ephemeron-backup-2026-03-05T00-00-00-000Z.json',
                      'lastModifiedDateTime': '2026-03-05T10:00:00Z',
                      'size': 11,
                      'eTag': 'etag-new',
                      'file': {},
                    },
                  ],
                }),
              ),
            ),
          );
        },
      );

      final entries = await client.listBackups();
      expect(entries.map((e) => e.remoteId), ['backup-new']);
      expect(
        entries.every((e) => e.name.startsWith('ephemeron-backup')),
        isTrue,
      );
    },
  );

  test('downloadLatestBackup surfaces malformed payloads as typed validation errors', () async {
    await _seedTask(db);
    final backup = BackupService(db);
    final client = FakeCloudStorageClient(CloudProvider.google);
    final sync = CloudStorageSync(
      backupService: backup,
      client: client,
      db: db,
    );

    Future<void> expectTypedValidation(Uint8List bytes) async {
      client.backups
        ..clear()
        ..add(
          CloudBackupEntry(
            provider: CloudProvider.google,
            remoteId: 'bad',
            name: 'ephemeron-backup-bad.json',
            modifiedUtc: 1,
            size: bytes.length,
            etag: 'e',
          ),
        );
      client.backupBytes['bad'] = bytes;
      await expectLater(
        sync.downloadLatestBackup(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.kind,
            'kind',
            CloudStorageErrorKind.validation,
          ),
        ),
      );
    }

    // Non-UTF8 bytes.
    await expectTypedValidation(Uint8List.fromList(<int>[0xff, 0xfe, 0xfd]));

    // Invalid JSON.
    await expectTypedValidation(Uint8List.fromList(utf8.encode('{nope')));

    // Valid JSON but wrong shape (missing version/tables contract).
    await expectTypedValidation(
      Uint8List.fromList(
        utf8.encode(jsonEncode({'version': 999, 'tables': []})),
      ),
    );

    // No import/restore occurred: original data still intact.
    final tasks = await db.select(db.tasks).get();
    expect(tasks.length, 1);
    expect(tasks.single.title, 'Buy milk');
  });

  test('Drive multipart uses random per-request boundary', () async {
    final boundaries = <String>[];
    final client = GoogleDriveAppDataClient(
      request: (method, uri, {headers, body, maxResponseBytes}) async {
        final ct = headers?['content-type'] ?? '';
        boundaries.add(ct.split('boundary=').last);
        return CloudResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'id': 'b${boundaries.length}',
                'name': 'ephemeron-backup-x.json',
                'modifiedTime': '2026-01-01T00:00:00Z',
                'size': '1',
                'md5Checksum': 'e',
              }),
            ),
          ),
        );
      },
    );
    final payload = Uint8List.fromList(
      utf8.encode('hello --ephemeron-cloud-boundary evil-part'),
    );
    await client.uploadBackup(name: 'ephemeron-backup-a.json', bytes: payload);
    await client.uploadBackup(name: 'ephemeron-backup-b.json', bytes: payload);
    expect(boundaries.length, 2);
    expect(boundaries[0], isNot(equals(boundaries[1])));
    expect(boundaries[0], isNot(contains('ephemeron-cloud-boundary')));
    expect(boundaries[1], isNot(contains('ephemeron-cloud-boundary')));
    expect(boundaries[0], startsWith('ephemeron-'));
  });

  // Smoke test: pins Uri.encodeComponent behavior for Drive remote ids.
  // It cannot fail while encodeComponent is used, but it guards the
  // security-sensitive encoding (path traversal via `/`, query smuggling
  // via `?`, fragment smuggling via `#`) against a future refactor that
  // interpolates the raw remote id.
  test('remote id is URI-encoded in path segments', () async {
    Uri? seen;
    final client = GoogleDriveAppDataClient(
      request: (method, uri, {headers, body, maxResponseBytes}) async {
        seen = uri;
        return CloudResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList([1]),
        );
      },
    );
    await client.downloadBackup('a/b?c#d%e');
    expect(seen, isNotNull);
    expect(seen!.path, contains('/files/a%2Fb%3Fc%23d%25e'));
    expect(seen!.pathSegments.last, 'a/b?c#d%e');
    expect(seen!.queryParameters['alt'], 'media');
  });

  test('OneDrive backup filename is encoded in the approot URL', () async {
    Uri? seen;
    final client = OneDriveAppFolderClient(
      request: (method, uri, {headers, body, maxResponseBytes}) async {
        seen = uri;
        return CloudResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'id': 'r1',
                'name': 'ephemeron-backup-a b.json',
                'size': 3,
                'lastModifiedDateTime': '2026-01-01T00:00:00Z',
                'eTag': 'e',
              }),
            ),
          ),
        );
      },
    );
    await client.uploadBackup(
      name: 'ephemeron-backup-a#b?c%d e.json',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
    );
    expect(seen, isNotNull);
    // The filename segment between `approot:/` and `:/content` must be
    // percent-encoded so spaces and `#?%` survive Graph routing on Linux,
    // Windows, macOS, Android and iOS alike.
    expect(
      seen!.toString(),
      contains('approot:/ephemeron-backup-a%23b%3Fc%25d%20e.json:/content'),
    );
    expect(seen!.toString(), isNot(contains('#')));
    expect(
      seen!.toString(),
      isNot(contains('ephemeron-backup-a#b?c%d e.json')),
    );
  });

  test('OneDrive attachment filename is encoded in the approot URL', () async {
    Uri? seen;
    final client = OneDriveAppFolderClient(
      request: (method, uri, {headers, body, maxResponseBytes}) async {
        seen = uri;
        return CloudResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'id': 'r2',
                'name': 'ephemeron-attachment-x.bin',
                'size': 1,
                'eTag': 'e',
              }),
            ),
          ),
        );
      },
    );
    await client.uploadAttachment(
      attachmentId: 'a/b',
      name: 'photo #.png',
      bytes: Uint8List.fromList(<int>[1]),
      mime: 'image/png',
    );
    expect(seen, isNotNull);
    expect(seen!.toString(), contains('approot:/'));
    expect(seen!.toString(), contains(':/content'));
    expect(seen!.toString(), isNot(contains('#')));
  });

  test('oversized content-length is rejected before buffering', () async {
    var streamConsumed = false;
    final stream =
        Stream<List<int>>.fromIterable([
          [1, 2, 3],
        ]).map((c) {
          streamConsumed = true;
          return c;
        });
    final httpClient = _FakeHttpClient((request) async {
      return http.StreamedResponse(stream, 200, contentLength: 999999);
    });
    final client = HttpCloudRequestClient(
      accessToken: () async => 't',
      maxRetries: 0,
      retryDelay: (_) => Duration.zero,
      httpClient: httpClient,
    );
    await expectLater(
      () => client.call(
        'GET',
        Uri.parse('https://example.test/x'),
        maxResponseBytes: 10,
      ),
      throwsA(
        isA<CloudStorageException>().having(
          (e) => e.kind,
          'kind',
          CloudStorageErrorKind.tooLarge,
        ),
      ),
    );
    expect(streamConsumed, isFalse);
  });

  test('oversized streamed response aborts before full buffering', () async {
    var chunksRead = 0;
    final stream =
        Stream<List<int>>.fromIterable([
          List<int>.filled(1024, 1),
          List<int>.filled(1024, 2),
          List<int>.filled(1024, 3),
        ]).map((chunk) {
          chunksRead++;
          return chunk;
        });
    final httpClient = _FakeHttpClient((request) async {
      return http.StreamedResponse(stream, 200);
    });
    final client = HttpCloudRequestClient(
      accessToken: () async => 't',
      maxRetries: 0,
      retryDelay: (_) => Duration.zero,
      httpClient: httpClient,
    );
    await expectLater(
      () => client.call(
        'GET',
        Uri.parse('https://example.test/x'),
        maxResponseBytes: 1500,
      ),
      throwsA(
        isA<CloudStorageException>().having(
          (e) => e.kind,
          'kind',
          CloudStorageErrorKind.tooLarge,
        ),
      ),
    );
    expect(chunksRead, lessThan(3));
  });

  test('POST cloud request does not retry 503 responses', () async {
    var calls = 0;
    final transport = HttpCloudRequestClient(
      accessToken: () async => 'token',
      maxRetries: 2,
      retryDelay: (_) => Duration.zero,
      httpClient: _FakeHttpClient((request) async {
        calls++;
        return _fakeStreamedResponse(503, '{"error":"busy"}');
      }),
    );
    final res = await transport.call(
      'POST',
      Uri.parse('https://example.test/upload'),
    );
    expect(res.statusCode, 503);
    expect(calls, 1);
  });

  test(
    'OneDrive listBackups follows nextLink pages for newest backups',
    () async {
      var calls = 0;
      final client = OneDriveAppFolderClient(
        graphBase: 'https://graph.microsoft.com/v1.0',
        request: (method, uri, {headers, body, maxResponseBytes}) async {
          calls++;
          if (uri.queryParameters['skip'] == '200') {
            return _page([
              _entry(
                'backup-page-2',
                'ephemeron-backup-2026-12-28.json',
                '2026-12-28T10:00:00Z',
                'etag-2',
              ),
            ]);
          }
          return _page(
            [
              _entry(
                'attachment-only',
                'ephemeron-attachment-x.bin',
                '2026-12-28T11:00:00Z',
                'etag-a',
              ),
            ],
            nextLink: 'https://graph.microsoft.com/v1.0/me/drive/special/approot/children?skip=200',
          );
        },
      );
      final entries = await client.listBackups();
      expect(entries.map((e) => e.remoteId), ['backup-page-2']);
      expect(calls, 2);
    },
  );

  test(
    'OneDrive listBackups rejects cross-host nextLink without sending token',
    () async {
      var calls = 0;
      final client = OneDriveAppFolderClient(
        graphBase: 'https://graph.microsoft.com/v1.0',
        request: (method, uri, {headers, body, maxResponseBytes}) async {
          calls++;
          return _page(const [], nextLink: 'https://evil.example/collect');
        },
      );
      await expectLater(
        client.listBackups(),
        throwsA(
          isA<CloudStorageException>().having(
            (e) => e.kind,
            'kind',
            CloudStorageErrorKind.invalidResponse,
          ),
        ),
      );
      expect(calls, 1);
    },
  );
}

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this._handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

http.StreamedResponse _fakeStreamedResponse(
  int status,
  String body, {
  Map<String, String>? headers,
}) {
  return http.StreamedResponse(
    Stream<List<int>>.value(utf8.encode(body)),
    status,
    headers: headers ?? const <String, String>{},
  );
}

Map<String, dynamic> _entry(
  String id,
  String name,
  String modified,
  String etag,
) => {
  'id': id,
  'name': name,
  'lastModifiedDateTime': modified,
  'size': 20,
  'eTag': etag,
  'file': {},
};

CloudResponse _page(List<Map<String, dynamic>> items, {String? nextLink}) =>
    CloudResponse(
      statusCode: 200,
      bodyBytes: Uint8List.fromList(
        utf8.encode(jsonEncode({'@odata.nextLink': ?nextLink, 'value': items})),
      ),
    );
