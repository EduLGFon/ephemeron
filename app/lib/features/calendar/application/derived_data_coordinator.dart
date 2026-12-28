import 'dart:async';

import 'package:drift/drift.dart';

import '../../../data/drift/app_database.dart';

/// Watches alarm/occurrence source tables via Drift's lightweight update stream
/// and runs a debounced, serialized refresh callback.
///
/// Derived tables (occurrence_cache, alarms_index) are deliberately NOT watched,
/// so refreshing them never re-triggers this coordinator in an infinite loop.
class DerivedDataCoordinator {
  DerivedDataCoordinator({
    required AppDatabase db,
    required this.onRefresh,
    Duration debounce = const Duration(milliseconds: 600),
  }) : _debounceDuration = debounce {
    final watched = <TableInfo<Table, dynamic>>{
      db.events,
      db.calendars,
      db.tasks,
      db.taskLists,
      db.taskOccurrenceStates,
      db.habits,
      db.habitLogs,
      db.countdowns,
    };
    _sub = db
        .tableUpdates(TableUpdateQuery.onAllTables(watched))
        .listen((_) => refreshSoon(), onError: (_) {});
  }

  final Future<void> Function() onRefresh;
  final Duration _debounceDuration;
  StreamSubscription<Set<TableUpdate>>? _sub;
  Timer? _timer;
  Future<void> _chain = Future<void>.value();
  bool _disposed = false;

  void refreshSoon() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(_debounceDuration, () {
      _timer = null;
      refreshNow();
    });
  }

  Future<void> refreshNow() {
    _timer?.cancel();
    _timer = null;
    final run = _chain.then((_) async {
      if (_disposed) return;
      await onRefresh();
    });
    _chain = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return run;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    final sub = _sub;
    _sub = null;
    sub?.cancel();
  }
}
