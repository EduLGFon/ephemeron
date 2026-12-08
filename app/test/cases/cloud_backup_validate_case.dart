import 'package:ephemeron/features/sync/application/sync_providers/cloud_startup_lib.dart';
import 'package:ephemeron/features/sync/data/cloud_storage_sync.dart';

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

class _ThrowingClient implements CloudStorageClient {
  _ThrowingClient(this.error);

  @override
  final CloudProvider provider = CloudProvider.google;

  final Object error;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) => throw error;

  @override
  Future<Uint8List> downloadBackup(String remoteId) => throw error;

  @override
  Future<List<CloudBackupEntry>> listBackups() async {
    throw error;
  }

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) => throw error;

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) => throw error;
}

void main() {
  test('probe success path reports ready', () async {
    final client = FakeCloudStorageClient(CloudProvider.google);
    expect(await probeCloudBackup(client), CloudBackupValidation.ready);
  });

  test('SERVICE_DISABLED 403 reports providerDisabled', () async {
    final client = _ThrowingClient(
      const CloudStorageException(
        CloudStorageErrorKind.auth,
        'disabled',
        statusCode: 403,
        reason: 'SERVICE_DISABLED',
      ),
    );
    expect(
      await probeCloudBackup(client),
      CloudBackupValidation.providerDisabled,
    );
  });

  test('other 403 reports providerDenied', () async {
    final client = _ThrowingClient(
      const CloudStorageException(
        CloudStorageErrorKind.auth,
        'denied',
        statusCode: 403,
        reason: 'insufficientPermissions',
      ),
    );
    expect(
      await probeCloudBackup(client),
      CloudBackupValidation.providerDenied,
    );
  });

  test('401 reports providerDenied', () async {
    final client = _ThrowingClient(
      const CloudStorageException(
        CloudStorageErrorKind.auth,
        'unauthorized',
        statusCode: 401,
      ),
    );
    expect(
      await probeCloudBackup(client),
      CloudBackupValidation.providerDenied,
    );
  });

  test('network reports unreachable', () async {
    final client = _ThrowingClient(
      const CloudStorageException(CloudStorageErrorKind.network, 'offline'),
    );
    expect(await probeCloudBackup(client), CloudBackupValidation.unreachable);
  });

  test('server reports unreachable', () async {
    final client = _ThrowingClient(
      const CloudStorageException(
        CloudStorageErrorKind.server,
        'boom',
        statusCode: 500,
      ),
    );
    expect(await probeCloudBackup(client), CloudBackupValidation.unreachable);
  });
}

// Reuse FakeCloudStorageClient from cloud_storage_sync_case? It's in another file's scope.
// Define a minimal fake here to avoid cross-file dependency.
class FakeCloudStorageClient implements CloudStorageClient {
  FakeCloudStorageClient(this.provider);

  @override
  final CloudProvider provider;

  @override
  Future<Uint8List> downloadAttachment(String remoteId) async => Uint8List(0);

  @override
  Future<Uint8List> downloadBackup(String remoteId) async => Uint8List(0);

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
  }) async => CloudAttachmentEntry(
    provider: provider,
    attachmentId: attachmentId,
    remoteId: 'r',
    name: name,
    mime: mime,
    size: bytes.length,
    etag: 'e',
  );

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) async => CloudBackupEntry(
    provider: provider,
    remoteId: 'r',
    name: name,
    modifiedUtc: 0,
    size: bytes.length,
    etag: 'e',
  );
}
