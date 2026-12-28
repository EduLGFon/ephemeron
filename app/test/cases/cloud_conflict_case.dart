import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

class _FakeCloudClient implements CloudStorageClient {
  _FakeCloudClient(this.provider);

  @override
  final CloudProvider provider;
  final List<CloudBackupEntry> backups = <CloudBackupEntry>[];
  final Map<String, Uint8List> bytes = <String, Uint8List>{};
  int uploads = 0;
  String? lastExistingRemoteId;
  int uploadClock = 2000;

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async {
    uploads++;
    lastExistingRemoteId = existingRemoteId;
    final remoteId = existingRemoteId ?? 'remote-$uploads';
    final entry = CloudBackupEntry(
      provider: provider,
      remoteId: remoteId,
      name: name,
      modifiedUtc: uploadClock,
      size: bytes.length,
      etag: 'e-$uploads',
    );
    backups.removeWhere((b) => b.remoteId == remoteId);
    backups.add(entry);
    this.bytes[remoteId] = Uint8List.fromList(bytes);
    return entry;
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() async =>
      List<CloudBackupEntry>.from(backups);

  @override
  Future<Uint8List> downloadBackup(String remoteId) async => bytes[remoteId]!;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) =>
      Future<Uint8List>.error(UnimplementedError());

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) => Future<CloudAttachmentEntry>.error(UnimplementedError());
}

void main() {
  test(
    'B18 stale device skips upload and allowed uploads are immutable',
    () async {
      final dbA = newTestDb();
      final dbB = newTestDb();
      addTearDown(dbA.close);
      addTearDown(dbB.close);
      Future<void> seed(AppDatabase db, int stamp) async {
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 't1',
                title: const Value('Task'),
                updatedAt: stamp,
                createdAt: stamp,
              ),
            );
      }

      await seed(dbA, 1500);
      await seed(dbB, 1000);
      final client = _FakeCloudClient(CloudProvider.google);
      final syncA = CloudStorageSync(
        backupService: BackupService(dbA),
        client: client,
        db: dbA,
      );
      final syncB = CloudStorageSync(
        backupService: BackupService(dbB),
        client: client,
        db: dbB,
      );

      final uploaded = await syncA.uploadLatestBackupChecked();
      expect(uploaded.ok, isTrue);
      expect(client.uploads, 1);
      expect(client.lastExistingRemoteId, isNull);
      final bytesA = client.bytes.values.single;

      // Device B has older local data than the remote snapshot -> skip.
      final stale = await syncB.uploadLatestBackupChecked();
      expect(stale.ok, isTrue);
      expect(stale.entry, isNull);
      expect(stale.status, contains('newer'));
      expect(client.uploads, 1);
      expect(client.bytes.values.single, bytesA);

      // Newer local edit on B uploads a separate immutable snapshot.
      await (dbB.update(dbB.tasks)..where((t) => t.id.equals('t1'))).write(
        const TasksCompanion(updatedAt: Value(3000)),
      );
      client.uploadClock = 3000;
      final fresh = await syncB.uploadLatestBackupChecked();
      expect(fresh.entry, isNotNull);
      expect(client.uploads, 2);
      expect(client.lastExistingRemoteId, isNull);
      expect(client.backups, hasLength(2));
      expect(client.bytes.values.first, bytesA);
    },
  );
}
