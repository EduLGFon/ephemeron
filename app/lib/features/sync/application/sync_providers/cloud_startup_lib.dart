// D9 startup cloud backup: standalone library so tests can exercise the real
// startup flow without loading unrelated sync engines.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/db/db_provider.dart';
import '../../../auth/application/auth_providers.dart';
import '../../../settings/application/settings_providers.dart';
import '../../../settings/data/backup_service/cloud_backup.dart';
import '../../data/cloud_storage_sync.dart';

/// D9 startup cloud backup. The signed-in provider is resolved through the
/// real auth repositories; the account and token stay out of every status
/// value and log line.
class StartupCloudAccount {
  const StartupCloudAccount({
    required this.provider,
    required this.account,
    required this.accessToken,
  });

  final CloudProvider provider;
  final String account;
  final Future<String?> Function() accessToken;
}

final startupCloudAccountProvider = FutureProvider<StartupCloudAccount?>((
  ref,
) async {
  final google = ref.read(googleAuthProvider);
  if (google.accounts.isEmpty) {
    try {
      await google.restore();
    } catch (_) {
      // Storage failure is treated as signed out; never log details.
    }
  }
  if (google.accounts.isNotEmpty && AppConfig.driveApiBase.isNotEmpty) {
    final account = google.email ?? google.accounts.first;
    return StartupCloudAccount(
      provider: CloudProvider.google,
      account: account,
      accessToken: () => google.accessTokenFor(account),
    );
  }
  final microsoft = ref.read(microsoftAuthProvider);
  if (microsoft.accounts.isEmpty) {
    try {
      await microsoft.restore();
    } catch (_) {}
  }
  if (microsoft.accounts.isNotEmpty &&
      AppConfig.microsoftGraphBase.isNotEmpty) {
    final account = microsoft.activeEmail ?? microsoft.accounts.first;
    return StartupCloudAccount(
      provider: CloudProvider.microsoft,
      account: account,
      accessToken: () => microsoft.accessTokenFor(account),
    );
  }
  return null;
});

/// Effective cloud backup consent. Auto-enabled when an account is
/// connected (owner decision D63): an unset preference follows the connected
/// account, an explicit false always wins, and an explicit true stays on.
/// Local automatic backups are unaffected by this value.
final cloudBackupConsentProvider = FutureProvider<bool>((ref) async {
  // Recompute when the signed-in account lists change (restore/sign-in/out).
  ref.watch(googleAccountsProvider);
  ref.watch(microsoftAccountsProvider);
  bool? preference;
  try {
    final repo = await ref.read(settingsRepositoryProvider.future);
    preference = repo.cloudBackupPreference;
  } catch (_) {
    // Preferences unavailable: stay conservative and treat as no consent.
    return false;
  }
  if (preference != null) return preference;
  final selected = await ref.read(startupCloudAccountProvider.future);
  return selected != null;
});

/// Typed outcome of [validateCloudBackupSetup]. No account, token, payload
/// or raw error text is ever exposed; only the classification.
enum CloudBackupValidation {
  /// Consent switch is off.
  disabled,

  /// No signed-in Google/Microsoft account.
  noAccount,

  /// Account selected but no usable access token (reconnect needed).
  noToken,

  /// Consent on, account selected, token available.
  ready,
}

class CloudBackupValidationResult {
  const CloudBackupValidationResult(this.validation, {this.provider});
  final CloudBackupValidation validation;
  final CloudProvider? provider;

  bool get ok => validation == CloudBackupValidation.ready;
}

/// Validates the startup provider/token wiring without uploading anything:
/// consent -> signed-in account -> usable access token. Never throws and
/// never logs secrets. This is the check to run on a real device after
/// sign-in and after granting/revoking consent.
Future<CloudBackupValidationResult> validateCloudBackupSetup(
  ProviderContainer container,
) async {
  try {
    final repo = await container.read(settingsRepositoryProvider.future);
    if (repo.cloudBackupPreference == false) {
      return const CloudBackupValidationResult(CloudBackupValidation.disabled);
    }
    final selected = await container.read(startupCloudAccountProvider.future);
    if (selected == null) {
      return const CloudBackupValidationResult(CloudBackupValidation.noAccount);
    }
    String? token;
    try {
      token = await selected.accessToken();
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) {
      return CloudBackupValidationResult(
        CloudBackupValidation.noToken,
        provider: selected.provider,
      );
    }
    return CloudBackupValidationResult(
      CloudBackupValidation.ready,
      provider: selected.provider,
    );
  } catch (_) {
    return const CloudBackupValidationResult(CloudBackupValidation.noAccount);
  }
}

/// True when a real signed-in provider was selected for the startup backup.
final startupCloudSignInProvider = FutureProvider<bool>((ref) async {
  final selected = await ref.read(startupCloudAccountProvider.future);
  return selected != null;
});

/// Status of the single startup attempt. Contains no account, token, path,
/// payload or raw error text.
class StartupCloudBackupStatus {
  const StartupCloudBackupStatus({
    required this.status,
    required this.provider,
    required this.uploaded,
    required this.localBackupCreated,
  });

  final String status;
  final String? provider;
  final bool uploaded;
  final bool localBackupCreated;

  bool get failed => status == 'Cloud backup failed';
  bool get skipped => !uploaded && !failed;
}

final startupCloudBackupStatusProvider =
    NotifierProvider<
      StartupCloudBackupStatusNotifier,
      StartupCloudBackupStatus?
    >(StartupCloudBackupStatusNotifier.new);

class StartupCloudBackupStatusNotifier
    extends Notifier<StartupCloudBackupStatus?> {
  @override
  StartupCloudBackupStatus? build() => null;

  void set(StartupCloudBackupStatus status) => state = status;
}

/// Pins the bytes exported by the real startup flow to the first cloud upload,
/// so the snapshot written locally is the one uploaded. All other operations
/// delegate to the real provider client.
class _StartupBackupClient implements CloudStorageClient {
  _StartupBackupClient(this._inner, this._snapshot);

  final CloudStorageClient _inner;
  final CloudBackupSnapshot _snapshot;
  bool _used = false;

  @override
  CloudProvider get provider => _inner.provider;

  @override
  Future<CloudBackupEntry> uploadBackup({
    required String name,
    required Uint8List bytes,
    String? existingRemoteId,
  }) {
    final usePinned = !_used;
    _used = true;
    return _inner.uploadBackup(
      name: usePinned ? _snapshot.name : name,
      bytes: usePinned ? _snapshot.bytes : bytes,
      existingRemoteId: existingRemoteId,
    );
  }

  @override
  Future<List<CloudBackupEntry>> listBackups() => _inner.listBackups();

  @override
  Future<Uint8List> downloadBackup(String remoteId) =>
      _inner.downloadBackup(remoteId);

  @override
  Future<CloudAttachmentEntry> uploadAttachment({
    required String attachmentId,
    required String name,
    required Uint8List bytes,
    required String mime,
    String? existingRemoteId,
  }) => _inner.uploadAttachment(
    attachmentId: attachmentId,
    name: name,
    bytes: bytes,
    mime: mime,
    existingRemoteId: existingRemoteId,
  );

  @override
  Future<Uint8List> downloadAttachment(String remoteId) =>
      _inner.downloadAttachment(remoteId);
}

/// Production uploader: builds a real provider client with the token callback
/// from the selected account and uploads through CloudStorageSync.
class StartupCloudUploader {
  const StartupCloudUploader(this._ref);

  final Ref _ref;

  Future<void> upload(CloudBackupSnapshot snapshot) async {
    final selected = await _ref.read(startupCloudAccountProvider.future);
    if (selected == null) {
      throw StateError('No signed-in cloud provider');
    }
    Future<CloudResponse> request(
      String method,
      Uri uri, {
      Map<String, String>? headers,
      Object? body,
      int? maxResponseBytes,
    }) {
      final transport = HttpCloudRequestClient(
        accessToken: selected.accessToken,
      );
      return transport.call(
        method,
        uri,
        headers: headers,
        body: body,
        maxResponseBytes: maxResponseBytes,
      );
    }

    final real = selected.provider == CloudProvider.google
        ? GoogleDriveAppDataClient(request: request)
        : OneDriveAppFolderClient(request: request);
    final sync = CloudStorageSync(
      backupService: _ref.read(backupServiceProvider),
      client: _StartupBackupClient(real, snapshot),
      db: _ref.read(appDatabaseProvider),
    );
    await sync.uploadLatestBackup();
  }
}

/// Overridable seam used by the real startup function. Tests inject honest
/// isSignedIn/upload callbacks here; production uses the cloud sync uploader.
final startupCloudUploaderProvider =
    Provider<Future<void> Function(CloudBackupSnapshot)>((ref) {
      return StartupCloudUploader(ref).upload;
    });

/// Runs once at startup. Never throws; failures become a non-personal status.
/// Called after the first frame from main.dart so it cannot block rendering.
Future<StartupCloudBackupStatus> runStartupCloudBackup(
  ProviderContainer container,
) async {
  StartupCloudBackupStatus status;
  try {
    if (kIsWeb) {
      status = const StartupCloudBackupStatus(
        status: 'Cloud backup skipped on web',
        provider: null,
        uploaded: false,
        localBackupCreated: false,
      );
    } else {
      final result = await container
          .read(backupServiceProvider)
          .runAutomaticBackupAtStartupWithCloud(
            isSignedIn: () => container.read(startupCloudSignInProvider.future),
            upload: (snapshot) =>
                container.read(startupCloudUploaderProvider)(snapshot),
            isCloudBackupEnabled: () =>
                container.read(cloudBackupConsentProvider.future),
          );
      final selected = await container.read(startupCloudAccountProvider.future);
      status = StartupCloudBackupStatus(
        status: result.status,
        provider: selected?.provider.wireName,
        uploaded: result.uploaded,
        localBackupCreated: result.localBackupCreated,
      );
    }
  } catch (_) {
    status = const StartupCloudBackupStatus(
      status: 'Cloud backup failed',
      provider: null,
      uploaded: false,
      localBackupCreated: false,
    );
  }
  container.read(startupCloudBackupStatusProvider.notifier).set(status);
  return status;
}
