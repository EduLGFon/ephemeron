// Periodic background sync via WorkManager (PLAN 6.1).
// Foreground auto-sync stops when the OS kills the app; this registers a
// constrained periodic task (network connected, battery not low) that runs
// headless: it reopens the Drift database, restores stored credentials from
// the keystore, and runs the Google + backend engines best-effort.
// Google data still never touches the backend: the two engines share only
// the local database handle.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/safe_storage.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/remote/backend_sync_api.dart';
import '../../../data/services/headless_widget_push.dart';
import '../../auth/data/backend_auth.dart';
import '../../auth/data/google_auth.dart';
import '../../auth/data/microsoft_auth.dart';
import '../../settings/data/backup_service.dart';
import '../../settings/data/settings_repository.dart';
import 'backend_sync_engine.dart';
import 'cloud_storage_sync.dart';
import 'contacts_sync.dart';
import 'microsoft_graph_client.dart';
import 'microsoft_notes_sync.dart';
import 'google_account_sync.dart';
import 'sync_lease.dart';

const _taskName = 'ephemeron-periodic-sync';
const _contactsTaskName = 'ephemeron-contacts-sync';
const _oneNoteTaskName = 'ephemeron-onenote-sync';
const _cloudBackupTaskName = 'ephemeron-cloud-backup';

/// Every periodic task registered by [BackgroundSync.reschedule]. The main
/// task keeps calendar/tasks + backend sync; the others are opt-in surfaces
/// that must still run headless after the UI process is killed.
const backgroundSyncTaskNames = <String>[
  _taskName,
  _contactsTaskName,
  _oneNoteTaskName,
  _cloudBackupTaskName,
];

enum BackgroundSyncSurface {
  calendarTasks,
  contacts,
  oneNote,
  cloudBackup,
  unknown,
}

/// Pure routing used by the dispatcher and by tests; no platform side effects.
BackgroundSyncSurface surfaceForBackgroundTask(String task) => switch (task) {
  _taskName => BackgroundSyncSurface.calendarTasks,
  _contactsTaskName => BackgroundSyncSurface.contacts,
  _oneNoteTaskName => BackgroundSyncSurface.oneNote,
  _cloudBackupTaskName => BackgroundSyncSurface.cloudBackup,
  _ => BackgroundSyncSurface.unknown,
};

@pragma('vm:entry-point')
void backgroundSyncDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    final surface = surfaceForBackgroundTask(task);
    if (surface == BackgroundSyncSurface.unknown) return true;
    try {
      await SafeSecureStorage.resolveBackend();
      final db = AppDatabase();
      try {
        switch (surface) {
          case BackgroundSyncSurface.contacts:
            await _syncContactsHeadless(db);
          case BackgroundSyncSurface.oneNote:
            await _syncOneNoteHeadless(db);
          case BackgroundSyncSurface.cloudBackup:
            await _uploadCloudBackupHeadless(db);
          case BackgroundSyncSurface.calendarTasks:
            await _syncCalendarAndTasksHeadless(db);
          case BackgroundSyncSurface.unknown:
            break;
        }
      } finally {
        await db.close();
      }
      return true;
    } catch (e) {
      debugPrint('[bg-sync] failed type=${e.runtimeType}');
      // Retry with backoff rather than dropping the schedule.
      return false;
    }
  });
}

/// Headless helpers are best-effort: each provider account is isolated so a
/// revoked grant never cancels the other registrations. No PII or token is
/// logged, only exception runtime types.
Future<void> _syncCalendarAndTasksHeadless(AppDatabase db) async {
  final googleAuth = GoogleAuth();
  await googleAuth.restore();
  var googleAuthFailure = false;
  final googleAccounts = googleAuth.accounts;
  final googleLease = SyncLease(db);
  if (await googleLease.tryAcquire('google')) {
    try {
      for (final account in googleAccounts) {
        final result = await syncGoogleAccount(
          db: db,
          auth: googleAuth,
          account: account,
          signedInAccounts: googleAccounts,
        );
        if (result.authFailure) googleAuthFailure = true;
      }
      if (googleAuthFailure) {
        try {
          final settings = SettingsRepository(
            await SharedPreferences.getInstance(),
          );
          await settings.setGoogleReconnectNeeded(true);
        } catch (_) {}
      }
    } finally {
      await googleLease.release('google');
    }
  }
  final backendAuth = BackendAuth();
  await backendAuth.restore();
  if (backendAuth.isSignedIn && AppConfig.backendBaseUrl.isNotEmpty) {
    final backendLease = SyncLease(db);
    if (await backendLease.tryAcquire('backend')) {
      try {
        final backend = BackendSyncEngine(
          db,
          backendAuth,
          apiFactory: (token) => HttpBackendSyncApi(accessToken: token),
        );
        await backend.syncNow();
      } finally {
        await backendLease.release('backend');
      }
    }
  }
  try {
    await pushAllHeadlessWidgets(db);
  } catch (_) {}
}

Future<void> _syncContactsHeadless(AppDatabase db) async {
  final engine = ContactsSyncEngine(db);
  final googleAuth = GoogleAuth();
  try {
    await googleAuth.restore();
    for (final account in googleAuth.accounts) {
      try {
        await engine.importGoogle(
          account: account,
          client: HttpGooglePeopleClient(
            accessToken: () => googleAuth.accessTokenFor(account),
          ),
        );
      } catch (e) {
        debugPrint('[bg-sync] contacts google failed type=${e.runtimeType}');
      }
    }
  } catch (e) {
    debugPrint('[bg-sync] contacts google restore type=${e.runtimeType}');
  }
  final microsoft = MicrosoftAuth();
  try {
    await microsoft.restore();
    for (final account in microsoft.accounts) {
      try {
        await engine.importMicrosoft(
          account: account,
          client: HttpMicrosoftContactsClient(
            accessToken: () => microsoft.accessTokenFor(account),
          ),
        );
      } catch (e) {
        debugPrint('[bg-sync] contacts microsoft failed type=${e.runtimeType}');
      }
    }
  } catch (e) {
    debugPrint('[bg-sync] contacts microsoft restore type=${e.runtimeType}');
  }
}

Future<void> _syncOneNoteHeadless(AppDatabase db) async {
  try {
    final settings = SettingsRepository(await SharedPreferences.getInstance());
    if (!settings.onenoteSyncEnabled) return;
  } catch (_) {
    // Prefs unavailable: stay conservative and skip optional note sync.
    return;
  }
  final microsoft = MicrosoftAuth();
  try {
    await microsoft.restore();
  } catch (e) {
    debugPrint('[bg-sync] onenote restore type=${e.runtimeType}');
    return;
  }
  for (final account in microsoft.accounts) {
    try {
      await OneNoteSyncEngine.syncAccount(
        db,
        HttpMicrosoftGraphClient(
          accessToken: () => microsoft.accessTokenFor(account),
        ),
        account,
        enabled: true,
      );
    } catch (e) {
      debugPrint('[bg-sync] onenote failed type=${e.runtimeType}');
    }
  }
}

Future<void> _uploadCloudBackupHeadless(AppDatabase db) async {
  final prefs = await SharedPreferences.getInstance();
  final service = BackupService(db, preferences: prefs);
  if (!await service.runAutomaticBackupIfNeeded()) return;
  CloudStorageClient client;
  final googleAuth = GoogleAuth();
  await googleAuth.restore();
  if (googleAuth.accounts.isNotEmpty && AppConfig.driveApiBase.isNotEmpty) {
    final account = googleAuth.email ?? googleAuth.accounts.first;
    final transport = HttpCloudRequestClient(
      accessToken: () => googleAuth.accessTokenFor(account),
    );
    Future<CloudResponse> request(
      String method,
      Uri uri, {
      Map<String, String>? headers,
      Object? body,
      int? maxResponseBytes,
    }) => transport.call(
      method,
      uri,
      headers: headers,
      body: body,
      maxResponseBytes: maxResponseBytes,
    );
    client = GoogleDriveAppDataClient(request: request);
  } else {
    final microsoft = MicrosoftAuth();
    await microsoft.restore();
    if (microsoft.accounts.isEmpty || AppConfig.microsoftGraphBase.isEmpty) {
      return;
    }
    final account = microsoft.activeEmail ?? microsoft.accounts.first;
    final transport = HttpCloudRequestClient(
      accessToken: () => microsoft.accessTokenFor(account),
    );
    Future<CloudResponse> request(
      String method,
      Uri uri, {
      Map<String, String>? headers,
      Object? body,
      int? maxResponseBytes,
    }) => transport.call(
      method,
      uri,
      headers: headers,
      body: body,
      maxResponseBytes: maxResponseBytes,
    );
    client = OneDriveAppFolderClient(request: request);
  }
  await CloudStorageSync(
    backupService: service,
    client: client,
    db: db,
  ).uploadLatestBackup();
}

class BackgroundSync {
  /// Registers or replaces the periodic task. intervalMin is clamped to the
  /// WorkManager 15-minute minimum; 0 cancels the task. Android and iOS
  /// only; other platforms are no-ops.
  static Future<void> reschedule(int intervalMin) async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await Workmanager().initialize(backgroundSyncDispatcher);
      if (intervalMin <= 0) {
        for (final name in backgroundSyncTaskNames) {
          await Workmanager().cancelByUniqueName(name);
        }
        return;
      }
      final minutes = intervalMin < 15 ? 15 : intervalMin;
      // One constrained periodic task per surface. replace keeps a single
      // live schedule per name without stacking duplicates on reschedule.
      for (final name in backgroundSyncTaskNames) {
        await Workmanager().registerPeriodicTask(
          name,
          name,
          frequency: Duration(minutes: minutes),
          constraints: Constraints(
            networkType: NetworkType.connected,
            requiresBatteryNotLow: true,
          ),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
        );
      }
    } catch (e) {
      debugPrint('[bg-sync] schedule failed type=${e.runtimeType}');
    }
  }
}
