import 'dart:convert';
import 'dart:typed_data';

import '../backup_service.dart';

class CloudBackupSnapshot {
  const CloudBackupSnapshot({
    required this.name,
    required this.bytes,
    required this.exportedAtUtc,
  });

  final String name;
  final Uint8List bytes;
  final DateTime exportedAtUtc;

  int get sizeBytes => bytes.length;
}

class CloudBackupStartupResult {
  const CloudBackupStartupResult._(this.status, {this.uploaded = false});

  const CloudBackupStartupResult.skipped(String status)
    : this._(status, uploaded: false);

  const CloudBackupStartupResult.uploaded(String status)
    : this._(status, uploaded: true);

  const CloudBackupStartupResult.failed(String status)
    : this._(status, uploaded: false);

  final String status;
  final bool uploaded;
}

extension BackupServiceCloudBackup on BackupService {
  /// Exports the current backup as bytes for cloud upload.
  /// The local backup format is unchanged (versioned JSON).
  Future<CloudBackupSnapshot> exportCloudSnapshot({
    DateTime? exportedAt,
  }) async {
    final at = (exportedAt ?? DateTime.now()).toUtc();
    final json = await exportJson();
    final raw = encode(json);
    final stamp = at.toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    return CloudBackupSnapshot(
      name: 'ephemeron-backup-$stamp.json',
      bytes: Uint8List.fromList(utf8.encode(raw)),
      exportedAtUtc: at,
    );
  }

  /// D9 single call site (backup_service/ integration): run local automatic
  /// backup first; after a successful local backup, push to the configured
  /// cloud provider when signed in. Failures are non-fatal and surfaced as
  /// status, never blocking startup.
  Future<CloudBackupStartupResult> runAutomaticBackupAtStartupWithCloud({
    required Future<bool> Function() isSignedIn,
    required Future<void> Function(CloudBackupSnapshot snapshot) upload,
  }) async {
    try {
      final localBackupCreated = await runAutomaticBackupIfNeeded();
      if (!localBackupCreated) {
        return const CloudBackupStartupResult.skipped(
          'Local automatic backup not due',
        );
      }
      final signedIn = await isSignedIn();
      if (!signedIn) {
        return const CloudBackupStartupResult.skipped(
          'Cloud backup skipped: no signed-in provider',
        );
      }
      final snapshot = await exportCloudSnapshot();
      await upload(snapshot);
      return const CloudBackupStartupResult.uploaded('Cloud backup uploaded');
    } catch (_) {
      // Never block startup; no secrets/PII in status.
      return const CloudBackupStartupResult.failed('Cloud backup failed');
    }
  }
}
