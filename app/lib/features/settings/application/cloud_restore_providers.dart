// Cloud restore: read-only path from Google Drive appDataFolder or OneDrive
// AppRoot. No upload consent, no backend, no token or payload in error text.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../sync/application/sync_providers/cloud_startup_lib.dart';
import '../../sync/data/cloud_storage_sync.dart';
import '../data/backup_service.dart';
import 'settings_providers.dart';

/// Coarse, non-secret classification shown by the Settings restore UI.
enum CloudRestoreProblem {
  none,
  noAccount,
  empty,
  auth,
  providerDisabled,
  network,
  invalid,
  failed,
}

class CloudRestoreException implements Exception {
  const CloudRestoreException(this.problem);

  final CloudRestoreProblem problem;

  @override
  String toString() => 'CloudRestoreException(${problem.name})';
}

/// Metadata for the latest cloud backup. A listing never contains bytes.
class CloudBackupListing {
  const CloudBackupListing({
    this.latest,
    this.problem = CloudRestoreProblem.none,
  });

  final CloudBackupEntry? latest;
  final CloudRestoreProblem problem;

  bool get canRestore => latest != null && problem == CloudRestoreProblem.none;
}

String cloudProviderLabel(CloudProvider provider) => switch (provider) {
  CloudProvider.google => 'Google Drive',
  CloudProvider.microsoft => 'OneDrive',
};

/// Fixed, non-secret messages; raw provider errors never reach the widget.
String cloudRestoreMessage(CloudRestoreProblem problem) => switch (problem) {
  CloudRestoreProblem.none => 'Cloud backup ready.',
  CloudRestoreProblem.noAccount =>
    'Connect a Google or Microsoft account to restore cloud backups.',
  CloudRestoreProblem.empty => 'No cloud backup found in this account.',
  CloudRestoreProblem.auth =>
    'Cloud sign-in expired. Reconnect the account to restore.',
  CloudRestoreProblem.providerDisabled => 'Cloud backup provider is disabled. Enable its API in the cloud project, then try again.',
  CloudRestoreProblem.network => 'Could not reach the cloud backup provider.',
  CloudRestoreProblem.invalid =>
    'The cloud backup is invalid and was not restored.',
  CloudRestoreProblem.failed => 'Cloud backup restore failed.',
};

/// Maps a typed cloud failure to a restore problem. Kept top-level so the
/// SERVICE_DISABLED classification can be verified without a live provider
/// client.
CloudRestoreProblem cloudRestoreProblemFor(CloudStorageException error) =>
    switch (error.kind) {
      CloudStorageErrorKind.auth =>
        (error.statusCode == 403 && error.reason == 'SERVICE_DISABLED')
            ? CloudRestoreProblem.providerDisabled
            : CloudRestoreProblem.auth,
      CloudStorageErrorKind.notFound => CloudRestoreProblem.empty,
      CloudStorageErrorKind.tooLarge => CloudRestoreProblem.invalid,
      CloudStorageErrorKind.network => CloudRestoreProblem.network,
      CloudStorageErrorKind.server => CloudRestoreProblem.network,
      CloudStorageErrorKind.invalidResponse =>
        (error.statusCode == 403 && error.reason == 'SERVICE_DISABLED')
            ? CloudRestoreProblem.providerDisabled
            : (error.statusCode == 401 || error.statusCode == 403
                  ? CloudRestoreProblem.auth
                  : CloudRestoreProblem.invalid),
      CloudStorageErrorKind.validation => CloudRestoreProblem.invalid,
    };

/// Injectable seam: widgets only list, preview, download and restore.
abstract class CloudRestoreService {
  Future<CloudBackupListing> listLatest();

  /// Downloads and validates through [CloudStorageSync.downloadLatestBackup].
  Future<CloudBackupDownload> downloadLatest();

  /// Writes the pre-restore snapshot, then replaces local rows.
  Future<void> restore(CloudBackupDownload download);
}

final cloudRestoreServiceProvider = Provider<CloudRestoreService>((ref) {
  return CloudRestoreServiceImpl(ref);
});

/// Production service. Builds the provider client from the selected cloud
/// account exactly like the startup uploader, but only reads remote backups.
class CloudRestoreServiceImpl implements CloudRestoreService {
  CloudRestoreServiceImpl(this._ref);

  final Ref _ref;

  // Lazily created once per selected account; listing and downloading share
  // the same HTTP client instead of opening one per request.
  HttpCloudRequestClient? _transport;
  String? _transportAccountKey;

  Future<CloudStorageSync> _sync() async {
    final selected = await _ref.read(startupCloudAccountProvider.future);
    if (selected == null) {
      throw const CloudRestoreException(CloudRestoreProblem.noAccount);
    }
    final accountKey = '${selected.provider.wireName}:${selected.account}';
    if (_transport == null || _transportAccountKey != accountKey) {
      _transport = HttpCloudRequestClient(accessToken: selected.accessToken);
      _transportAccountKey = accountKey;
    }
    final transport = _transport!;
    Future<CloudResponse> request(
      String method,
      Uri uri, {
      Map<String, String>? headers,
      Object? body,
      int? maxResponseBytes,
    }) {
      return transport.call(
        method,
        uri,
        headers: headers,
        body: body,
        maxResponseBytes: maxResponseBytes,
      );
    }

    final client = selected.provider == CloudProvider.google
        ? GoogleDriveAppDataClient(request: request)
        : OneDriveAppFolderClient(request: request);
    return CloudStorageSync(
      backupService: _ref.read(backupServiceProvider),
      client: client,
      db: _ref.read(appDatabaseProvider),
    );
  }

  @override
  Future<CloudBackupListing> listLatest() async {
    try {
      final latest = await (await _sync()).findLatestBackup();
      if (latest == null) {
        return const CloudBackupListing(problem: CloudRestoreProblem.empty);
      }
      return CloudBackupListing(latest: latest);
    } on CloudRestoreException catch (e) {
      return CloudBackupListing(problem: e.problem);
    } on CloudStorageException catch (e) {
      return CloudBackupListing(problem: cloudRestoreProblemFor(e));
    } catch (_) {
      // Storage, plugin or token failures are never surfaced verbatim.
      return const CloudBackupListing(problem: CloudRestoreProblem.failed);
    }
  }

  @override
  Future<CloudBackupDownload> downloadLatest() async {
    try {
      return await (await _sync()).downloadLatestBackup();
    } on CloudRestoreException {
      rethrow;
    } on CloudStorageException catch (e) {
      throw CloudRestoreException(cloudRestoreProblemFor(e));
    } catch (_) {
      throw const CloudRestoreException(CloudRestoreProblem.failed);
    }
  }

  @override
  Future<void> restore(CloudBackupDownload download) async {
    try {
      // The pre-restore snapshot is part of this single call site.
      await _ref.read(backupServiceProvider).restoreWithSnapshot(download.json);
    } on BackupFormatException {
      throw const CloudRestoreException(CloudRestoreProblem.invalid);
    } on BackupSnapshotException {
      throw const CloudRestoreException(CloudRestoreProblem.failed);
    } catch (_) {
      throw const CloudRestoreException(CloudRestoreProblem.failed);
    }
  }
}
