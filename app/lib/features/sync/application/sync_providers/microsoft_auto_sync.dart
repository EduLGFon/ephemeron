part of '../sync_providers.dart';

/// Battery-friendly Microsoft auto-sync: mirrors GoogleAutoSyncService.
/// The provider sync itself runs through the shared SyncStatusNotifier
/// (which covers Google and Microsoft together); this service only owns
/// the Microsoft cadence. Manual syncs reschedule so the next auto run
/// is a full interval later.
final microsoftAutoSyncServiceProvider = Provider<MicrosoftAutoSyncService>((
  ref,
) {
  final svc = MicrosoftAutoSyncService(ref);
  ref.onDispose(svc.dispose);
  return svc;
});

class MicrosoftAutoSyncService {
  MicrosoftAutoSyncService(this._ref);

  final Ref _ref;
  Timer? _timer;

  Future<void> start() => reschedule();

  Future<void> reschedule() async {
    int intervalMin = AppConfig.microsoftSyncIntervalMin;
    try {
      final repo = await _ref.read(settingsRepositoryProvider.future);
      intervalMin = repo.microsoftSyncIntervalMin;
      final lowBattery = await PowerSavingManager.instance.isLowBattery;
      final savePower =
          repo.powerSavingMode == PowerSavingMode.on ||
          (repo.powerSavingMode == PowerSavingMode.auto && lowBattery);
      if (savePower && intervalMin > 0) {
        intervalMin = intervalMin * 2;
      }
    } catch (_) {
      // Prefs unavailable: stay on the compiled default.
    }
    _timer?.cancel();
    _timer = null;
    try {
      _ref
          .read(backgroundSyncSchedulerProvider.notifier)
          .setMicrosoftIntervalMin(intervalMin);
    } catch (_) {
      // Ignore platform-channel failures on desktop/headless hosts.
    }
    if (intervalMin <= 0) return;
    _timer = Timer.periodic(Duration(minutes: intervalMin), (_) => _tick());
  }

  Future<void> _tick() async {
    if (_ref.read(microsoftAuthProvider).accounts.isEmpty) return;
    // Scoped to Microsoft: a manual Google interval must not be overridden
    // by the Microsoft cadence. Google state is left untouched.
    await _ref.read(syncStatusProvider.notifier).syncNow(includeGoogle: false);
    // Throttled: uploads only when a fresh local automatic backup is due.
    // Explicit opt-out wins inside; failures never escape the tick.
    try {
      await runCloudBackupAfterSync(_ref);
    } catch (_) {}
  }

  /// Test-only entry to the periodic tick. Production ticks come from the
  /// timer armed in [reschedule].
  @visibleForTesting
  Future<void> debugTick() => _tick();

  Future<void> syncNowAndReschedule() async {
    await _ref.read(syncStatusProvider.notifier).syncNow();
    await reschedule();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
