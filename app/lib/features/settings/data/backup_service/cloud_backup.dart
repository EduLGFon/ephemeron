import 'dart:convert';
import 'dart:math';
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
}

/// Why a startup cloud backup attempt ended the way it did. The UI needs the
/// reason, not only the free-form status: a skipped attempt with a connected
/// account is not the same as having no signed-in provider.
enum CloudBackupStartupOutcome {
  uploaded,
  skippedNotDue,
  skippedOff,
  skippedNoAccount,
  skippedCloudNewer,
  failed,
}

/// Thrown by the production uploader when another device has a newer cloud
/// snapshot; the startup flow reports it as a skip instead of a failure or a
/// silent overwrite.
class CloudBackupNewerThanLocalException implements Exception {
  const CloudBackupNewerThanLocalException(this.status);
  final String status;
  @override
  String toString() => status;
}

class CloudBackupStartupResult {
  const CloudBackupStartupResult._(
    this.status,
    this.outcome, {
    this.uploaded = false,
    this.localBackupCreated = false,
  });

  const CloudBackupStartupResult.skipped(
    String status,
    CloudBackupStartupOutcome outcome, {
    bool localBackupCreated = false,
  }) : this._(
         status,
         outcome,
         uploaded: false,
         localBackupCreated: localBackupCreated,
       );

  const CloudBackupStartupResult.uploaded(
    String status, {
    bool localBackupCreated = true,
  }) : this._(
         status,
         CloudBackupStartupOutcome.uploaded,
         uploaded: true,
         localBackupCreated: localBackupCreated,
       );

  const CloudBackupStartupResult.failed(
    String status, {
    bool localBackupCreated = false,
  }) : this._(
         status,
         CloudBackupStartupOutcome.failed,
         uploaded: false,
         localBackupCreated: localBackupCreated,
       );

  final String status;
  final CloudBackupStartupOutcome outcome;
  final bool uploaded;
  final bool localBackupCreated;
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
    final nonce = Random.secure().nextInt(1 << 32).toRadixString(16);
    return CloudBackupSnapshot(
      name: 'ephemeron-backup-$stamp-$nonce.json',
      bytes: Uint8List.fromList(utf8.encode(raw)),
      exportedAtUtc: at,
    );
  }

  /// Local automatic backup first; after a successful local backup, push
  /// to the configured cloud provider when signed in. Failures are
  /// non-fatal and surfaced as status, never blocking startup or sync.
  /// Cloud upload requires effective consent via [isCloudBackupEnabled]
  /// (auto-enabled when an account is connected unless explicitly off).
  /// When consent is off, the local automatic backup still runs, but
  /// nothing is uploaded and no token is read. When [forceLocalBackup] is
  /// true (manual sync-all) the weekly local due check is skipped so a
  /// forced sync always pushes a fresh snapshot.
  static const cloudBackupOffStatus = 'Cloud backup is off';

  Future<CloudBackupStartupResult> runAutomaticBackupAtStartupWithCloud({
    required Future<bool> Function() isSignedIn,
    required Future<void> Function(CloudBackupSnapshot snapshot) upload,
    required Future<bool> Function() isCloudBackupEnabled,
    bool forceLocalBackup = false,
  }) async {
    var localBackupCreated = false;
    try {
      localBackupCreated = await runAutomaticBackupIfNeeded(
        force: forceLocalBackup,
      );
      if (!localBackupCreated) {
        return const CloudBackupStartupResult.skipped(
          'Local automatic backup not due',
          CloudBackupStartupOutcome.skippedNotDue,
          localBackupCreated: false,
        );
      }
      final consent = await isCloudBackupEnabled();
      if (!consent) {
        return const CloudBackupStartupResult.skipped(
          cloudBackupOffStatus,
          CloudBackupStartupOutcome.skippedOff,
          localBackupCreated: true,
        );
      }
      final signedIn = await isSignedIn();
      if (!signedIn) {
        return const CloudBackupStartupResult.skipped(
          'Cloud backup skipped: no signed-in provider',
          CloudBackupStartupOutcome.skippedNoAccount,
          localBackupCreated: true,
        );
      }
      final snapshot = await exportCloudSnapshot();
      await upload(snapshot);
      return const CloudBackupStartupResult.uploaded(
        'Cloud backup uploaded',
        localBackupCreated: true,
      );
    } on CloudBackupNewerThanLocalException catch (e) {
      return CloudBackupStartupResult.skipped(
        e.status,
        CloudBackupStartupOutcome.skippedCloudNewer,
        localBackupCreated: localBackupCreated,
      );
    } catch (_) {
      // Never block startup; no secrets/PII in status.
      return CloudBackupStartupResult.failed(
        'Cloud backup failed',
        localBackupCreated: localBackupCreated,
      );
    }
  }
}
