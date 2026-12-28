// D9 startup cloud backup: standalone library so tests can exercise the real
// startup flow without loading unrelated sync engines.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/db/db_provider.dart';
import '../../../auth/application/auth_providers.dart';
import '../../../auth/data/google_auth.dart';
import '../../../auth/data/microsoft_auth.dart';
import '../../../settings/application/settings_providers.dart';
import '../../../settings/data/backup_service.dart';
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

/// Ordered account ids: the active account first, then the rest in sign-in
/// order. Duplicate or missing active accounts are handled.
List<String> _activeFirst(List<String> accounts, String? active) {
  if (active == null || !accounts.contains(active)) return accounts;
  return [active, ...accounts.where((a) => a != active)];
}

/// Picks the account to upload with. A connected account whose token cannot be
/// resolved (for example a stale Google account kept for reconnect) must not
/// shadow a healthy provider, so accounts that can produce a token win. When
/// none can, the first connected account is still returned so validation can
/// report `noToken` instead of `noAccount`.
@visibleForTesting
Future<StartupCloudAccount?> pickStartupCloudAccount(
  List<StartupCloudAccount> candidates,
) async {
  for (final candidate in candidates) {
    String? token;
    try {
      token = await candidate.accessToken();
    } catch (_) {
      token = null;
    }
    if (token != null && token.isNotEmpty) return candidate;
  }
  return candidates.isEmpty ? null : candidates.first;
}

/// Builds candidate cloud backup accounts in priority order: Google first,
/// then Microsoft, each with the active account before the rest. Includes
/// every connected account so [pickStartupCloudAccount] can fall through a
/// stale/unusable Google token to a healthy Microsoft account (D64).
List<StartupCloudAccount> buildCloudAccountCandidates({
  required GoogleAuth google,
  required MicrosoftAuth microsoft,
}) {
  final candidates = <StartupCloudAccount>[];
  if (AppConfig.driveApiBase.isNotEmpty) {
    for (final account in _activeFirst(google.accounts, google.email)) {
      candidates.add(
        StartupCloudAccount(
          provider: CloudProvider.google,
          account: account,
          accessToken: () => google.accessTokenFor(account),
        ),
      );
    }
  }
  if (AppConfig.microsoftGraphBase.isNotEmpty) {
    for (final account in _activeFirst(
      microsoft.accounts,
      microsoft.activeEmail,
    )) {
      candidates.add(
        StartupCloudAccount(
          provider: CloudProvider.microsoft,
          account: account,
          accessToken: () => microsoft.accessTokenFor(account),
        ),
      );
    }
  }
  return candidates;
}

/// Shared headless variant of the startup account selection (D64): restores
/// both providers, builds the same cross-provider candidate order and picks
/// the first account whose token is actually usable.
Future<StartupCloudAccount?> selectHeadlessCloudAccount({
  GoogleAuth? googleAuth,
  MicrosoftAuth? microsoftAuth,
}) async {
  final google = googleAuth ?? GoogleAuth();
  final microsoft = microsoftAuth ?? MicrosoftAuth();
  try {
    await google.restore();
  } catch (_) {}
  try {
    await microsoft.restore();
  } catch (_) {}
  return pickStartupCloudAccount(
    buildCloudAccountCandidates(google: google, microsoft: microsoft),
  );
}

/// The account used by startup/background cloud backup and by the Settings
/// validation check. Recomputes when accounts are added, removed or made
/// active so a sign-in during the session is picked up without a restart.
final startupCloudAccountProvider = FutureProvider<StartupCloudAccount?>((
  ref,
) async {
  // Re-run when the signed-in set or the active account changes.
  ref.watch(googleAccountsProvider);
  ref.watch(microsoftAccountsProvider);
  ref.watch(googleAccountProvider);
  ref.watch(microsoftAccountProvider);

  final google = ref.read(googleAuthProvider);
  if (google.accounts.isEmpty) {
    try {
      await google.restore();
    } catch (_) {
      // Storage failure is treated as signed out; never log details.
    }
  }
  final microsoft = ref.read(microsoftAuthProvider);
  if (microsoft.accounts.isEmpty) {
    try {
      await microsoft.restore();
    } catch (_) {}
  }
  return pickStartupCloudAccount(
    buildCloudAccountCandidates(google: google, microsoft: microsoft),
  );
});

/// Whether any Google/Microsoft account is connected. Cheap: reads the stored
/// account lists only, so the consent switch and the startup signed-in check do
/// not wait for token refreshes. Token availability is checked when an upload
/// or the Settings validation actually needs it.
final cloudBackupAccountConnectedProvider = FutureProvider<bool>((ref) async {
  // Recompute when the signed-in set or the active account changes.
  ref.watch(googleAccountsProvider);
  ref.watch(microsoftAccountsProvider);
  ref.watch(googleAccountProvider);
  ref.watch(microsoftAccountProvider);

  if (AppConfig.driveApiBase.isNotEmpty) {
    final google = ref.read(googleAuthProvider);
    if (google.accounts.isEmpty) {
      try {
        await google.restore();
      } catch (_) {
        // Storage failure is treated as signed out; never log details.
      }
    }
    if (google.accounts.isNotEmpty) return true;
  }
  if (AppConfig.microsoftGraphBase.isNotEmpty) {
    final microsoft = ref.read(microsoftAuthProvider);
    if (microsoft.accounts.isEmpty) {
      try {
        await microsoft.restore();
      } catch (_) {}
    }
    if (microsoft.accounts.isNotEmpty) return true;
  }
  return false;
});

/// Effective cloud backup consent. Auto-enabled when an account is
/// connected (owner decision D63): an unset preference follows the connected
/// account, an explicit false always wins, and an explicit true stays on.
/// Local automatic backups are unaffected by this value.
final cloudBackupConsentProvider = FutureProvider<bool>((ref) async {
  bool? preference;
  try {
    final repo = await ref.read(settingsRepositoryProvider.future);
    preference = repo.cloudBackupPreference;
  } catch (_) {
    // Preferences unavailable: stay conservative and treat as no consent.
    return false;
  }
  if (preference != null) return preference;
  return ref.watch(cloudBackupAccountConnectedProvider.future);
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

  /// Provider API disabled in the OAuth project (for example Drive API).
  providerDisabled,

  /// Provider denied access (reconnect/consent needed).
  providerDenied,

  /// Provider unreachable (network or server failure).
  unreachable,

  /// Consent on, account selected, token available.
  ready,
}

class CloudBackupValidationResult {
  const CloudBackupValidationResult(this.validation, {this.provider});
  final CloudBackupValidation validation;
  final CloudProvider? provider;

  bool get ok => validation == CloudBackupValidation.ready;
}

/// Read-only probe used by [validateCloudBackupSetup]: calls `listBackups()`
/// and maps any failure to a sanitized [CloudBackupValidation]. Never throws.
/// Exposed for testing with fake clients.
@visibleForTesting
Future<CloudBackupValidation> probeCloudBackup(
  CloudStorageClient client,
) async {
  try {
    await client.listBackups();
    return CloudBackupValidation.ready;
  } on CloudStorageException catch (e) {
    if (e.kind == CloudStorageErrorKind.auth &&
        e.statusCode == 403 &&
        e.reason == 'SERVICE_DISABLED') {
      return CloudBackupValidation.providerDisabled;
    }
    if (e.kind == CloudStorageErrorKind.auth &&
        (e.statusCode == 401 || e.statusCode == 403)) {
      return CloudBackupValidation.providerDenied;
    }
    if (e.kind == CloudStorageErrorKind.network ||
        e.kind == CloudStorageErrorKind.server) {
      return CloudBackupValidation.unreachable;
    }
    // Safe default for any other typed failure.
    return CloudBackupValidation.providerDenied;
  } catch (_) {
    return CloudBackupValidation.unreachable;
  }
}

/// Test seam: when non-null, [validateCloudBackupSetup] uses this client
/// instead of building a real provider client. Production leaves it null.
@visibleForTesting
final cloudBackupValidationClientProvider = Provider<CloudStorageClient?>(
  (ref) => null,
);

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

    final injected = container.read(cloudBackupValidationClientProvider);
    final CloudStorageClient client;
    if (injected != null) {
      client = injected;
    } else {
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

      client = selected.provider == CloudProvider.google
          ? GoogleDriveAppDataClient(request: request)
          : OneDriveAppFolderClient(request: request);
    }
    final validation = await probeCloudBackup(client);
    return CloudBackupValidationResult(validation, provider: selected.provider);
  } catch (_) {
    return const CloudBackupValidationResult(CloudBackupValidation.noAccount);
  }
}

/// True when at least one cloud provider account is connected. Kept separate
/// from token-aware selection so startup does not wait on token refreshes.
final startupCloudSignInProvider = FutureProvider<bool>((ref) {
  return ref.watch(cloudBackupAccountConnectedProvider.future);
});

/// Sanitized classification of the last failed cloud upload: a
/// [CloudStorageErrorKind] name with an optional HTTP status, or the runtime
/// type of any other exception. Never a message, response body, token,
/// account id or prefs value.
final startupCloudFailureDetailProvider = StateProvider<String?>((ref) => null);

@visibleForTesting
String cloudFailureDetail(Object error) {
  if (error is CloudStorageException) {
    final parts = <String>[error.kind.name];
    if (error.statusCode != null) parts.add('${error.statusCode}');
    if (error.reason != null) parts.add(error.reason!);
    if (parts.length == 1) return parts.first;
    return '${parts.first}(${parts.skip(1).join(',')})';
  }
  return error.runtimeType.toString();
}

/// Logs only the failure class: kind/status for a [CloudStorageException],
/// runtime type otherwise. Messages, tokens, account ids and response bodies
/// are never logged.
@visibleForTesting
void logCloudUploadFailure(Object error) {
  if (error is CloudStorageException) {
    debugPrint(
      '[cloud-backup] upload failed kind=${error.kind.name}'
      ' status=${error.statusCode} reason=${error.reason}',
    );
    return;
  }
  debugPrint('[cloud-backup] upload failed type=${error.runtimeType}');
}

/// Status of the single startup attempt. Contains no account, token, path,
/// payload or raw error text. [failureDetail] is a sanitized failure class
/// (for example `auth(403)`) used for diagnostics only.
class StartupCloudBackupStatus {
  const StartupCloudBackupStatus({
    required this.status,
    required this.outcome,
    required this.provider,
    required this.uploaded,
    required this.localBackupCreated,
    this.failureDetail,
  });

  final String status;
  final CloudBackupStartupOutcome? outcome;
  final String? provider;
  final bool uploaded;
  final bool localBackupCreated;
  final String? failureDetail;

  bool get failed => outcome == CloudBackupStartupOutcome.failed;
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

/// Builds a real provider client from the selected account token callback.
CloudStorageClient cloudClientForStartupAccount(StartupCloudAccount selected) {
  Future<CloudResponse> request(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
    int? maxResponseBytes,
  }) {
    final transport = HttpCloudRequestClient(accessToken: selected.accessToken);
    return transport.call(
      method,
      uri,
      headers: headers,
      body: body,
      maxResponseBytes: maxResponseBytes,
    );
  }

  return selected.provider == CloudProvider.google
      ? GoogleDriveAppDataClient(request: request)
      : OneDriveAppFolderClient(request: request);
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
    final real = cloudClientForStartupAccount(selected);
    final sync = CloudStorageSync(
      backupService: _ref.read(backupServiceProvider),
      client: _StartupBackupClient(real, snapshot),
      db: _ref.read(appDatabaseProvider),
    );
    _ref.read(startupCloudFailureDetailProvider.notifier).state = null;
    try {
      final result = await sync.uploadLatestBackupChecked();
      if (result.entry == null) {
        throw CloudBackupNewerThanLocalException(result.status);
      }
    } catch (error) {
      // Classify before the caller's generic catch swallows the error. Only
      // the sanitized class is kept and logged, never the raw message.
      _ref.read(startupCloudFailureDetailProvider.notifier).state =
          cloudFailureDetail(error);
      logCloudUploadFailure(error);
      rethrow;
    }
  }
}

/// Overridable seam used by the real startup function. Tests inject honest
/// isSignedIn/upload callbacks here; production uses the cloud sync uploader.
final startupCloudUploaderProvider =
    Provider<Future<void> Function(CloudBackupSnapshot)>((ref) {
      return StartupCloudUploader(ref).upload;
    });

/// Decides whether [latest] remote backup warrants an "update available"
/// prompt. Pure for testability; callers supply storage reads.
///
/// [knownRemoteModified] maps remote ids this device uploaded to their
/// provider timestamps. [promptedPair] is the `'remoteId@modifiedUtc`
/// snapshot the user was already told about.
@visibleForTesting
bool shouldPromptCloudBackupUpdate({
  required CloudBackupEntry latest,
  required Map<String, int?> knownRemoteModified,
  required String? promptedPair,
}) {
  final pair = '${latest.remoteId}@${latest.modifiedUtc}';
  if (pair == promptedPair) return false;
  final knownModified = knownRemoteModified[latest.remoteId];
  if (knownModified != null && (latest.modifiedUtc ?? 0) <= knownModified) {
    return false;
  }
  return true;
}

/// Returns the latest remote backup when it likely comes from another device
/// and the user has not been told about it yet, else null. Read-only probe:
/// lists remote backups without uploading anything. Consent is checked
/// before the signed-in account and before any token is read, so an
/// explicit opt-out never touches provider tokens. Never throws.
Future<CloudBackupEntry?> checkCloudBackupUpdateAvailable(Ref ref) async {
  try {
    if (kIsWeb) return null;
    if (!await ref.read(cloudBackupConsentProvider.future)) return null;
    if (!await ref.read(startupCloudSignInProvider.future)) return null;
    final selected = await ref.read(startupCloudAccountProvider.future);
    if (selected == null) return null;
    final db = ref.read(appDatabaseProvider);
    final sync = CloudStorageSync(
      backupService: ref.read(backupServiceProvider),
      client: cloudClientForStartupAccount(selected),
      db: db,
    );
    final latest = await sync.findLatestBackup();
    if (latest == null) return null;
    final rows = await (db.select(
      db.cloudBackups,
    )..where((t) => t.provider.equals(selected.provider.wireName))).get();
    final repo = await ref.read(settingsRepositoryProvider.future);
    final prompted = repo.cloudBackupPromptedSnapshot;
    if (!shouldPromptCloudBackupUpdate(
      latest: latest,
      knownRemoteModified: {for (final r in rows) r.remoteId: r.modifiedUtc},
      promptedPair: prompted,
    )) {
      return null;
    }
    return latest;
  } catch (_) {
    return null;
  }
}

/// Overridable seam for the post-sync update check. Tests inject a canned
/// entry; production lists the real provider.
final cloudBackupUpdateCheckProvider =
    Provider<Future<CloudBackupEntry?> Function()>((ref) {
      return () => checkCloudBackupUpdateAvailable(ref);
    });

/// Shared cloud backup flow behind startup and after-sync uploads.
/// Consent is checked before the signed-in account and before any token
/// is read, so an explicit opt-out never touches provider tokens. Never
/// throws; failures become a non-personal status.
Future<StartupCloudBackupStatus> _executeCloudBackup({
  required BackupService backupService,
  required Future<bool> Function() isSignedIn,
  required Future<void> Function(CloudBackupSnapshot snapshot) upload,
  required Future<bool> Function() isCloudBackupEnabled,
  required Future<StartupCloudAccount?> Function() selectedAccount,
  required String? Function() failureDetail,
  required bool forceLocalBackup,
}) async {
  StartupCloudBackupStatus status;
  try {
    if (kIsWeb) {
      status = const StartupCloudBackupStatus(
        status: 'Cloud backup skipped on web',
        outcome: null,
        provider: null,
        uploaded: false,
        localBackupCreated: false,
      );
    } else {
      final result = await backupService.runAutomaticBackupAtStartupWithCloud(
        isSignedIn: isSignedIn,
        upload: upload,
        isCloudBackupEnabled: isCloudBackupEnabled,
        forceLocalBackup: forceLocalBackup,
      );
      // Only resolve the token-aware account when an upload happened; the
      // uploader already selected it, so this is a cached read. A skipped
      // attempt needs no detail and no token probe.
      final selected = result.uploaded ? await selectedAccount() : null;
      status = StartupCloudBackupStatus(
        status: result.status,
        outcome: result.outcome,
        provider: selected?.provider.wireName,
        uploaded: result.uploaded,
        localBackupCreated: result.localBackupCreated,
        // Diagnostics only; sanitized class from the uploader, never text.
        failureDetail: result.outcome == CloudBackupStartupOutcome.failed
            ? failureDetail()
            : null,
      );
    }
  } catch (error) {
    // Failure outside the uploader seam (for example account selection).
    // Same sanitized classification, no raw message.
    logCloudUploadFailure(error);
    status = StartupCloudBackupStatus(
      status: 'Cloud backup failed',
      outcome: CloudBackupStartupOutcome.failed,
      provider: null,
      uploaded: false,
      localBackupCreated: false,
      failureDetail: cloudFailureDetail(error),
    );
  }
  return status;
}

/// Runs once at startup. Never throws; failures become a non-personal status.
/// Called after the first frame from main.dart so it cannot block rendering.
Future<StartupCloudBackupStatus> runStartupCloudBackup(
  ProviderContainer container,
) async {
  final status = await _executeCloudBackup(
    backupService: container.read(backupServiceProvider),
    isSignedIn: () => container.read(startupCloudSignInProvider.future),
    upload: (snapshot) =>
        container.read(startupCloudUploaderProvider)(snapshot),
    isCloudBackupEnabled: () =>
        container.read(cloudBackupConsentProvider.future),
    selectedAccount: () => container.read(startupCloudAccountProvider.future),
    failureDetail: () => container.read(startupCloudFailureDetailProvider),
    forceLocalBackup: false,
  );
  container.read(startupCloudBackupStatusProvider.notifier).set(status);
  return status;
}

/// Uploads a cloud backup after a sync. Throttled by default (auto-sync
/// ticks): the upload only happens when a fresh local automatic backup was
/// due. Forced (manual sync-all) skips the weekly due check and always
/// pushes a fresh snapshot. Explicit opt-out always wins and is checked
/// before any token is read. Never throws; the status tile reflects the
/// latest attempt.
Future<StartupCloudBackupStatus> runCloudBackupAfterSync(
  Ref ref, {
  bool force = false,
}) async {
  StartupCloudBackupStatus status;
  try {
    status = await _executeCloudBackup(
      backupService: ref.read(backupServiceProvider),
      isSignedIn: () => ref.read(startupCloudSignInProvider.future),
      upload: (snapshot) => ref.read(startupCloudUploaderProvider)(snapshot),
      isCloudBackupEnabled: () => ref.read(cloudBackupConsentProvider.future),
      selectedAccount: () => ref.read(startupCloudAccountProvider.future),
      failureDetail: () => ref.read(startupCloudFailureDetailProvider),
      forceLocalBackup: force,
    );
  } catch (error) {
    logCloudUploadFailure(error);
    status = StartupCloudBackupStatus(
      status: 'Cloud backup failed',
      outcome: CloudBackupStartupOutcome.failed,
      provider: null,
      uploaded: false,
      localBackupCreated: false,
      failureDetail: cloudFailureDetail(error),
    );
  }
  try {
    ref.read(startupCloudBackupStatusProvider.notifier).set(status);
    if (status.localBackupCreated) {
      ref.invalidate(lastBackupAtProvider);
    }
  } catch (_) {
    // Status/UI bookkeeping must never fail a sync.
  }
  return status;
}
