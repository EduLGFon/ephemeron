// Periodic background sync via WorkManager (PLAN 6.1).
// Foreground auto-sync stops when the OS kills the app; this registers a
// constrained periodic task (network connected, battery not low) that runs
// headless: it reopens the Drift database, restores stored credentials from
// the keystore, and runs the Google + Microsoft engines best-effort.
// The two engines share only the local database handle.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/safe_storage.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/services/headless_widget_push.dart';
import '../../auth/data/google_auth.dart';
import '../../auth/data/microsoft_auth.dart';
import '../../settings/data/backup_service.dart';
import '../../settings/data/settings_repository.dart';
import '../../alarms/data/alarm_repository.dart';
import '../application/sync_providers/cloud_startup_lib.dart';
import 'microsoft_sync_engine.dart';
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
/// task keeps Google + Microsoft calendar/tasks sync; the others are opt-in
/// surfaces that must still run headless after the UI process is killed.
const backgroundSyncTaskNames = <String>[
  _taskName,
  _contactsTaskName,
  _cloudBackupTaskName,
];

enum BackgroundSyncSurface {
  calendarTasks,
  contacts,
  oneNote,
  cloudBackup,
  unknown,
}

const _minIntervalMin = 15;

const _scheduledSurfaces = <BackgroundSyncSurface>[
  BackgroundSyncSurface.calendarTasks,
  BackgroundSyncSurface.contacts,
  BackgroundSyncSurface.cloudBackup,
];

/// Pure routing used by the dispatcher, scheduler and tests; no platform
/// side effects. An unknown surface has no task name.
String taskNameForBackgroundSurface(BackgroundSyncSurface surface) =>
    switch (surface) {
      BackgroundSyncSurface.calendarTasks => _taskName,
      BackgroundSyncSurface.contacts => _contactsTaskName,
      BackgroundSyncSurface.oneNote => _oneNoteTaskName,
      BackgroundSyncSurface.cloudBackup => _cloudBackupTaskName,
      BackgroundSyncSurface.unknown => '',
    };

BackgroundSyncSurface surfaceForBackgroundTask(String task) => switch (task) {
  _taskName => BackgroundSyncSurface.calendarTasks,
  _contactsTaskName => BackgroundSyncSurface.contacts,
  _oneNoteTaskName => BackgroundSyncSurface.oneNote,
  _cloudBackupTaskName => BackgroundSyncSurface.cloudBackup,
  _ => BackgroundSyncSurface.unknown,
};

/// One interval per headless surface. Zero disables only that surface.
class BackgroundSyncIntervals {
  const BackgroundSyncIntervals({
    required this.calendarTasks,
    required this.contacts,
    required this.oneNote,
    required this.cloudBackup,
  });

  final int calendarTasks;
  final int contacts;
  final int oneNote;
  final int cloudBackup;

  int forSurface(BackgroundSyncSurface surface) => switch (surface) {
    BackgroundSyncSurface.calendarTasks => calendarTasks,
    BackgroundSyncSurface.contacts => contacts,
    BackgroundSyncSurface.oneNote => oneNote,
    BackgroundSyncSurface.cloudBackup => cloudBackup,
    BackgroundSyncSurface.unknown => 0,
  };
}

int _sharedIntervalMin(int first, int second) {
  if (first <= 0) return second > 0 ? second : 0;
  if (second <= 0) return first;
  return first < second ? first : second;
}

/// Google and Microsoft share the calendar/tasks runner, so that runner stays
/// alive while either provider is enabled. Contacts and cloud backup have
/// independent schedules: one provider going manual never cancels them.
BackgroundSyncIntervals resolveBackgroundSyncIntervals({
  required int googleIntervalMin,
  required int microsoftIntervalMin,
}) {
  final base = AppConfig.syncIntervalMin > 0
      ? AppConfig.syncIntervalMin
      : _minIntervalMin;
  return BackgroundSyncIntervals(
    calendarTasks: _sharedIntervalMin(googleIntervalMin, microsoftIntervalMin),
    contacts: base,
    oneNote: base,
    cloudBackup: base,
  );
}

typedef BackgroundSyncTaskPlan = ({
  BackgroundSyncSurface surface,
  String task,
  int intervalMin,
});

/// Pure per-surface plan consumed by [BackgroundSync.reschedule] and tests.
List<BackgroundSyncTaskPlan> backgroundSyncPlan(
  BackgroundSyncIntervals intervals,
) => [
  for (final surface in _scheduledSurfaces)
    (
      surface: surface,
      task: taskNameForBackgroundSurface(surface),
      intervalMin: intervals.forSurface(surface),
    ),
];

/// Whether a headless run should ask WorkManager for a retry. Missing
/// consent/account and permanent provider errors are terminal for this run.
enum HeadlessTaskOutcome { success, retry }

@pragma('vm:entry-point')
void backgroundSyncDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    final surface = surfaceForBackgroundTask(task);
    if (surface == BackgroundSyncSurface.unknown) return true;
    try {
      await SafeSecureStorage.resolveBackend();
      final db = AppDatabase();
      HeadlessTaskOutcome outcome;
      try {
        outcome = switch (surface) {
          BackgroundSyncSurface.contacts => await _syncContactsHeadless(db),
          BackgroundSyncSurface.oneNote => await _syncOneNoteHeadless(db),
          BackgroundSyncSurface.cloudBackup => await _uploadCloudBackupHeadless(
            db,
          ),
          BackgroundSyncSurface.calendarTasks =>
            await _syncCalendarAndTasksHeadless(db),
          BackgroundSyncSurface.unknown => HeadlessTaskOutcome.success,
        };
      } finally {
        await db.close();
      }
      return outcome == HeadlessTaskOutcome.success;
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
Future<HeadlessTaskOutcome> _syncCalendarAndTasksHeadless(
  AppDatabase db,
) async {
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
  await syncMicrosoftCalendarAndTasksHeadless(db);
  await _rebuildAlarmsHeadless(db);
  try {
    await pushAllHeadlessWidgets(db);
  } catch (_) {}
  return HeadlessTaskOutcome.success;
}

/// Rebuilds the native alarm mirror after background sync, throttled by a
/// cross-isolate lease so overlapping workers do not run competing diffs.
Future<void> _rebuildAlarmsHeadless(AppDatabase db) async {
  final lease = SyncLease(db);
  if (!await lease.tryAcquire('alarms', ttl: const Duration(minutes: 1))) {
    return;
  }
  try {
    await AlarmRepository(db).rebuildWindow();
  } catch (e) {
    debugPrint('[bg-sync] alarm rebuild failed type=${e.runtimeType}');
  } finally {
    await lease.release('alarms');
  }
}

/// Headless Microsoft calendar/tasks sync. Each account is isolated: the
/// active account is set per account, the Graph client closes over that
/// account's token callback, and one account's failure never cancels the
/// others. The `microsoft` lease guards concurrent headless runners.
/// Production passes no doubles; tests inject [auth], [clientFactory] and
/// [engineFactory] to cover the credential/engine path without network.
@visibleForTesting
Future<void> syncMicrosoftCalendarAndTasksHeadless(
  AppDatabase db, {
  MicrosoftAuth? auth,
  MicrosoftGraphClient Function(
    Future<String?> Function() accessToken,
    String account,
  )?
  clientFactory,
  MicrosoftSyncEngine Function(
    AppDatabase db,
    MicrosoftGraphClient client,
    String account,
    List<String> signedInAccounts,
  )?
  engineFactory,
}) async {
  final microsoft = auth ?? MicrosoftAuth();
  try {
    await microsoft.restore();
  } catch (e) {
    debugPrint('[bg-sync] microsoft restore type=${e.runtimeType}');
  }
  final msAccounts = microsoft.accounts;
  if (msAccounts.isNotEmpty) {
    final msLease = SyncLease(db);
    if (await msLease.tryAcquire('microsoft')) {
      try {
        bool onenoteEnabled = true;
        try {
          final settings = SettingsRepository(
            await SharedPreferences.getInstance(),
          );
          onenoteEnabled = settings.onenoteSyncEnabled;
        } catch (_) {
          onenoteEnabled = false;
        }
        for (final account in msAccounts) {
          MicrosoftGraphClient? client;
          try {
            client = clientFactory != null
                ? clientFactory(
                    () => microsoft.accessTokenFor(account),
                    account,
                  )
                : HttpMicrosoftGraphClient(
                    accessToken: () => microsoft.accessTokenFor(account),
                  );
            await microsoft.setActiveAccount(account);
            final engine = engineFactory != null
                ? engineFactory(db, client, account, msAccounts)
                : MicrosoftSyncEngine(
                    db,
                    client,
                    account,
                    signedInAccounts: msAccounts,
                  );
            await engine.syncNow();
          } catch (e) {
            debugPrint('[bg-sync] microsoft failed type=${e.runtimeType}');
          }

          final MicrosoftGraphRequestClient? onenoteClient =
              client is MicrosoftGraphRequestClient
              ? client as MicrosoftGraphRequestClient
              : null;
          if (onenoteEnabled && onenoteClient != null) {
            final onenoteLease = SyncLease(db);
            if (await onenoteLease.tryAcquire('onenote')) {
              try {
                await OneNoteSyncEngine.syncAccount(
                  db,
                  onenoteClient,
                  account,
                  enabled: true,
                );
              } catch (e) {
                debugPrint('[bg-sync] onenote failed type=${e.runtimeType}');
              } finally {
                await onenoteLease.release('onenote');
              }
            }
          }
        }
      } finally {
        await msLease.release('microsoft');
      }
    }
  }
}

Future<HeadlessTaskOutcome> _syncContactsHeadless(AppDatabase db) async {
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
  return HeadlessTaskOutcome.success;
}

Future<HeadlessTaskOutcome> _syncOneNoteHeadless(AppDatabase db) async {
  try {
    final settings = SettingsRepository(await SharedPreferences.getInstance());
    if (!settings.onenoteSyncEnabled) return HeadlessTaskOutcome.success;
  } catch (_) {
    // Prefs unavailable: stay conservative and skip optional note sync.
    return HeadlessTaskOutcome.success;
  }
  final msLease = SyncLease(db);
  if (!await msLease.tryAcquire('microsoft')) {
    return HeadlessTaskOutcome.success;
  }
  try {
    final onenoteLease = SyncLease(db);
    if (!await onenoteLease.tryAcquire('onenote')) {
      return HeadlessTaskOutcome.success;
    }
    try {
      final microsoft = MicrosoftAuth();
      try {
        await microsoft.restore();
      } catch (e) {
        debugPrint('[bg-sync] onenote restore type=${e.runtimeType}');
        return HeadlessTaskOutcome.success;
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
    } finally {
      await onenoteLease.release('onenote');
    }
  } finally {
    await msLease.release('microsoft');
  }
  return HeadlessTaskOutcome.success;
}

@visibleForTesting
Future<HeadlessTaskOutcome> uploadCloudBackupHeadless(
  AppDatabase db, {
  BackupService? backupService,
  Future<void> Function(BackupService service)? prepareService,
  Future<StartupCloudAccount?> Function()? selectAccount,
  CloudStorageClient Function(StartupCloudAccount)? clientFactory,
}) async {
  final prefs = await SharedPreferences.getInstance();
  try {
    // Auto-on-connect: only an explicit off preference skips the task. The
    // upload path still requires a signed-in account and a usable token.
    if (SettingsRepository(prefs).cloudBackupPreference == false) {
      return HeadlessTaskOutcome.success;
    }
  } catch (_) {
    // Prefs unavailable: stay conservative and skip optional cloud upload.
    return HeadlessTaskOutcome.success;
  }
  final service = backupService ?? BackupService(db, preferences: prefs);
  if (!await service.runAutomaticBackupIfNeeded()) {
    return HeadlessTaskOutcome.success;
  }
  final selected = await (selectAccount ?? selectHeadlessCloudAccount)();
  if (selected == null) {
    // No signed-in account or no usable token: retrying cannot fix consent.
    return HeadlessTaskOutcome.success;
  }
  final client = (clientFactory ?? cloudClientForStartupAccount)(selected);
  try {
    final result = await CloudStorageSync(
      backupService: service,
      client: client,
      db: db,
    ).uploadLatestBackupChecked();
    return result.ok || result.status == CloudStorageSync.cloudNewerStatus
        ? HeadlessTaskOutcome.success
        : HeadlessTaskOutcome.retry;
  } on CloudStorageException catch (e) {
    debugPrint('[bg-sync] cloud upload failed kind=${e.kind.name}');
    if (e.kind == CloudStorageErrorKind.network ||
        e.kind == CloudStorageErrorKind.server) {
      return HeadlessTaskOutcome.retry;
    }
    return HeadlessTaskOutcome.success;
  } catch (e) {
    debugPrint('[bg-sync] cloud upload failed type=${e.runtimeType}');
    return HeadlessTaskOutcome.success;
  }
}

Future<HeadlessTaskOutcome> _uploadCloudBackupHeadless(AppDatabase db) {
  return uploadCloudBackupHeadless(db);
}

class BackgroundSync {
  /// Registers, replaces or cancels each surface independently. Intervals are
  /// clamped to the WorkManager 15-minute minimum; zero cancels only that
  /// surface's task. Android and iOS only; other platforms are no-ops.
  static Future<void> reschedule(BackgroundSyncIntervals intervals) async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await Workmanager().initialize(backgroundSyncDispatcher);
      // Retired surface: OneNote now runs inside the Microsoft pass. Cancel
      // any stale periodic registration from older app versions so it cannot
      // starve or duplicate the Microsoft sync.
      await Workmanager().cancelByUniqueName(_oneNoteTaskName);
      for (final entry in backgroundSyncPlan(intervals)) {
        if (entry.intervalMin <= 0) {
          await Workmanager().cancelByUniqueName(entry.task);
          continue;
        }
        final minutes = entry.intervalMin < _minIntervalMin
            ? _minIntervalMin
            : entry.intervalMin;
        // replace keeps one live schedule per surface without stacking
        // duplicates when another provider reschedules.
        await Workmanager().registerPeriodicTask(
          entry.task,
          entry.task,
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
