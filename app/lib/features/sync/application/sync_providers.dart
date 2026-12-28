// Sync providers: engine, status, manual triggers, auto-sync schedule.
import 'dart:async';

// Settings sections import this library; re-export typed parity strings and
// the standalone D9 startup flow so their part files need no extra imports.
export 'sync_providers/sync_parity_strings.dart' show SyncParityStrings;
export 'sync_providers/cloud_startup_lib.dart'
    show
        runStartupCloudBackup,
        runCloudBackupAfterSync,
        StartupCloudBackupStatus,
        startupCloudBackupStatusProvider,
        cloudBackupConsentProvider,
        cloudBackupUpdateCheckProvider,
        validateCloudBackupSetup,
        CloudBackupValidation,
        CloudBackupValidationResult;
export '../data/cloud_storage_sync.dart' show CloudProvider, CloudBackupEntry;
export '../../settings/data/backup_service/cloud_backup.dart'
    show CloudBackupStartupOutcome;

import 'package:flutter/foundation.dart';

import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../calendar/application/derived_data_coordinator_provider.dart';

import '../../../core/config/app_config.dart';
import '../../../core/db/db_provider.dart';
import '../../../data/remote/google_api_client.dart';
import '../../auth/application/auth_providers.dart';
import '../../auth/domain/account_email.dart';
import '../data/cloud_storage_sync.dart' show CloudProvider;
import '../data/microsoft_sync_engine.dart';
import '../data/microsoft_notes_sync.dart';
import '../data/microsoft_graph_client.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../../settings/data/settings_repository.dart';
import '../../notes/application/notes_providers.dart';
import '../../notes/presentation/notes_strings.dart';
import '../../../core/power/power_saving_manager.dart';
import '../data/background_sync.dart';
import 'sync_providers/cloud_startup_lib.dart';
import '../data/sync_lease.dart';
import '../data/google_account_sync.dart';
import '../data/sync_engine.dart';

part 'sync_providers/google_sync_status.dart';
part 'sync_providers/google_auto_sync.dart';
part 'sync_providers/microsoft_auto_sync.dart';
part 'sync_providers/account_health.dart';

final googleApiClientProvider = Provider<GoogleApiClient>((ref) {
  final auth = ref.watch(googleAuthProvider);
  return HttpGoogleApiClient(accessToken: auth.accessToken);
});

final syncEngineProvider = Provider<SyncEngine>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final accounts = ref.watch(googleAccountsProvider);
  return SyncEngine(
    db,
    clientFactory: () {
      try {
        return ref.read(googleApiClientProvider);
      } catch (_) {
        return null;
      }
    },
    signedInAccounts: accounts,
  );
});

final failedChangesProvider = StreamProvider((ref) {
  return ref.watch(syncEngineProvider).watchFailed();
});

/// Failed or retrying outbox rows for the user-facing Sync issues screen.
final syncOutboxIssuesProvider = StreamProvider((ref) {
  return ref.watch(syncEngineProvider).watchOutboxIssues();
});

/// Per-calendar/task-list errors recorded in syncState.
final syncStateIssuesProvider = StreamProvider((ref) {
  return ref.watch(syncEngineProvider).watchSyncStateIssues();
});

/// Shared background schedule. Foreground providers contribute their own
/// interval; one provider going manual never cancels another surface's task.
final backgroundSyncSchedulerProvider =
    NotifierProvider<BackgroundSyncScheduler, BackgroundSyncIntervals>(
      BackgroundSyncScheduler.new,
    );

class BackgroundSyncScheduler extends Notifier<BackgroundSyncIntervals> {
  int _googleIntervalMin = AppConfig.syncIntervalMin;
  int _microsoftIntervalMin = AppConfig.microsoftSyncIntervalMin;

  @override
  BackgroundSyncIntervals build() => resolveBackgroundSyncIntervals(
    googleIntervalMin: _googleIntervalMin,
    microsoftIntervalMin: _microsoftIntervalMin,
  );

  void setGoogleIntervalMin(int minutes) {
    _googleIntervalMin = minutes;
    _publish();
  }

  void setMicrosoftIntervalMin(int minutes) {
    _microsoftIntervalMin = minutes;
    _publish();
  }

  void _publish() {
    state = resolveBackgroundSyncIntervals(
      googleIntervalMin: _googleIntervalMin,
      microsoftIntervalMin: _microsoftIntervalMin,
    );
    unawaited(BackgroundSync.reschedule(state));
  }
}

/// Combined provider status. `syncStatusProvider` already covers Google and
/// Microsoft; this alias keeps header/title call sites stable.
final combinedSyncStatusProvider = Provider<SyncStatus>((ref) {
  return ref.watch(syncStatusProvider);
});

/// Manual sync-all action (title tap): starts Google and Microsoft provider
/// syncs concurrently, then reschedules both countdowns, then forces a
/// cloud backup upload so a forced sync syncs everything. Opt-out still
/// wins: without consent no upload happens and no token is read.
final syncAllProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    await Future.wait<void>([
      ref.read(googleAutoSyncServiceProvider).syncNowAndReschedule(),
      ref.read(microsoftAutoSyncServiceProvider).syncNowAndReschedule(),
    ]);
    await runCloudBackupAfterSync(ref, force: true);
  };
});
