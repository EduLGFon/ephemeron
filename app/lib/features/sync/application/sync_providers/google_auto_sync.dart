part of '../sync_providers.dart';

/// Battery-friendly auto-sync: one periodic timer, no background polling.
/// Manual syncs reschedule so the next auto run is a full interval later.
final googleAutoSyncServiceProvider = Provider<GoogleAutoSyncService>((ref) {
  final svc = GoogleAutoSyncService(ref);
  ref.onDispose(svc.dispose);
  return svc;
});

class GoogleAutoSyncService {
  GoogleAutoSyncService(this._ref);

  final Ref _ref;
  Timer? _timer;
  int _armedIntervalMin = -1;

  /// Starts (or restarts) the schedule from the persisted interval.
  /// Startup must never fail because a platform channel is unavailable.
  Future<void> start() async {
    try {
      await reschedule();
    } catch (_) {
      // Keep the app running; a later manual sync retries the schedule.
    }
  }

  /// Applies the persisted interval. A repeated call with the same
  /// interval keeps the single timer instead of churning it.
  Future<void> reschedule() async {
    final intervalMin = await _resolveIntervalMin();
    _applyInterval(intervalMin);
  }

  /// Manual sync (title tap): sync now, then restart the auto countdown.
  Future<void> syncNowAndReschedule() async {
    await _ref.read(syncStatusProvider.notifier).syncNow();
    await _restartCountdown();
  }

  Future<void> _restartCountdown() async {
    final intervalMin = await _resolveIntervalMin();
    _applyInterval(intervalMin, restart: true);
  }

  Future<int> _resolveIntervalMin() async {
    int intervalMin = AppConfig.syncIntervalMin;
    try {
      final repo = await _ref.read(settingsRepositoryProvider.future);
      intervalMin = repo.syncIntervalMin;
      final lowBattery = await PowerSavingManager.instance.isLowBattery;
      final savePower =
          repo.powerSavingMode == PowerSavingMode.on ||
          (repo.powerSavingMode == PowerSavingMode.auto && lowBattery);
      // Battery-aware: halve frequency when power saving is active.
      if (savePower && intervalMin > 0) {
        intervalMin = intervalMin * 2;
      }
    } catch (_) {
      // Prefs unavailable: fall back to the compiled default.
    }
    return intervalMin;
  }

  void _applyInterval(int intervalMin, {bool restart = false}) {
    if (!restart && _timer != null && _armedIntervalMin == intervalMin) {
      // Dedupe: the schedule is unchanged, keep the single timer.
      return;
    }
    _timer?.cancel();
    _timer = null;
    _armedIntervalMin = intervalMin;
    debugPrint('[sync] auto-sync reschedule intervalMin=$intervalMin');
    // Only this provider's schedule changes. The shared scheduler keeps the
    // contacts, OneNote and cloud tasks alive when Google goes manual.
    try {
      _ref
          .read(backgroundSyncSchedulerProvider.notifier)
          .setGoogleIntervalMin(intervalMin);
    } catch (_) {
      // Ignore platform-channel failures on desktop/headless hosts.
    }
    if (intervalMin <= 0) return;
    _timer = Timer.periodic(Duration(minutes: intervalMin), (_) => _tick());
  }

  /// Whether the periodic tick timer is currently armed.
  bool get isArmed => _timer != null;

  Future<void> _tick() async {
    debugPrint('[sync] auto-sync tick');
    if (_ref.read(googleAuthProvider).accounts.isEmpty) {
      debugPrint('[sync] auto-sync tick skipped: signed out');
      return;
    }
    await _ref.read(syncStatusProvider.notifier).syncNow();
    // Throttled: uploads only when a fresh local automatic backup is due.
    // Explicit opt-out wins inside; failures never escape the tick.
    try {
      await runCloudBackupAfterSync(_ref);
    } catch (_) {}
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Pure gate for the single startup sync: skip it when the last successful
/// sync is still within the settled auto-sync interval, so a fresh restart
/// does not repeat work the schedule just did. [intervalMin] is the
/// persisted setting (0 means manual: always due). Callers fail open on
/// prefs errors; this function itself never throws.
bool isStartupSyncDue({
  required int intervalMin,
  required DateTime? lastSyncAt,
  required DateTime now,
}) {
  if (intervalMin <= 0) return true;
  if (lastSyncAt == null) return true;
  return now.toUtc().difference(lastSyncAt.toUtc()) >=
      Duration(minutes: intervalMin);
}
