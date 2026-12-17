part of '../home_widget_data_binder.dart';

extension HomeWidgetDataBinderCore on HomeWidgetDataBinder {
  Future<void> refreshAll() {
    final run = _refreshChain.then((_) => _refreshAllImpl());
    _refreshChain = run.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return run;
  }

  Future<void> _refreshAllImpl() async {
    _touched.clear();
    // Serialized (not parallel) so refreshes of shared payloads do not race.
    await _refreshTasks();
    await _refreshCountdowns();
    await _refreshHabits();
    await _refreshNotes();
    await _refreshFocus();
    await _refreshEvents();
    await _refreshWeekCalendar();
    await _refreshMatrix();
    await _refreshAlarms();
    await _refreshTaskVariants();
    await _refreshDailySummary();
    await _refreshSyncStatus();
    await _refreshExtras();
    // Derived last so it can skip keys with dedicated real data.
    await _refreshDerived();
    // Images need a Flutter engine: foreground only, best-effort.
    await _refreshImages();
    // Fill any widget type that has no dedicated wiring yet so pinned
    // widgets are never blank.
    for (final w in homeWidgets) {
      if (_touched.contains(w.keyPrefix)) continue;
      try {
        await _svc.updateByPrefix(
          keyPrefix: w.keyPrefix,
          title: w.keyPrefix.replaceAll('_', ' '),
          body: 'Open Ephemeron for details.',
        );
        _mark(w.keyPrefix);
      } catch (_) {}
    }
    try {
      await _svc.updateByPrefix(
        keyPrefix: 'sync_status',
        title: 'Sync status',
        body: 'Updated ${DateTime.now().toLocal()}',
      );
    } catch (_) {}
  }

  Future<String?> _config(String provider) async {
    try {
      final store = await ref.read(widgetConfigStoreProvider.future);
      return store.get(provider);
    } catch (_) {
      return null;
    }
  }
}
