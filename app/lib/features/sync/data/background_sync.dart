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
import '../../settings/data/settings_repository.dart';
import 'backend_sync_engine.dart';
import 'google_account_sync.dart';
import 'sync_lease.dart';

const _taskName = 'ephemeron-periodic-sync';

@pragma('vm:entry-point')
void backgroundSyncDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != _taskName) return true;
    try {
      await SafeSecureStorage.resolveBackend();
      final db = AppDatabase();
      try {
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
        await Workmanager().cancelByUniqueName(_taskName);
        return;
      }
      final minutes = intervalMin < 15 ? 15 : intervalMin;
      await Workmanager().registerPeriodicTask(
        _taskName,
        _taskName,
        frequency: Duration(minutes: minutes),
        constraints: Constraints(
          networkType: NetworkType.connected,
          requiresBatteryNotLow: true,
        ),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
      );
    } catch (e) {
      debugPrint('[bg-sync] schedule failed type=${e.runtimeType}');
    }
  }
}
