import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../alarms/application/alarm_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import '../../today/application/today_providers.dart';
import 'calendar_cache_coordinator.dart';
import 'calendar_providers.dart';
import 'calendar_state.dart';
import 'derived_data_coordinator.dart';

/// Keeps occurrence_cache and native alarm registrations in step with every
/// source write (local QuickAdd/edit, task/habit/countdown changes and sync
/// pulls) without relying on individual screens remembering to invalidate.
final derivedDataCoordinatorProvider = Provider<DerivedDataCoordinator>((ref) {
  final service = DerivedDataCoordinator(
    db: ref.watch(appDatabaseProvider),
    onRefresh: () async {
      try {
        final calRange = ref.read(calendarCacheRangeProvider);
        final todayRange = ref.read(todayRangeProvider);
        final ranges = calRange.covers(todayRange)
            ? <CalendarRange>[calRange]
            : <CalendarRange>[todayRange, calRange];
        await ref.read(calendarCacheCoordinatorProvider).refreshRanges(ranges);
        ref.read(occurrenceDirtyProvider.notifier).clear();
      } catch (e) {
        debugPrint('[derived] occurrence refresh failed type=${e.runtimeType}');
      }
      try {
        var dueTomorrow = true;
        try {
          dueTomorrow = await ref
              .read(settingsRepositoryProvider.future)
              .then((s) => s.taskDueTomorrowReminder);
        } catch (_) {}
        await ref
            .read(alarmRepositoryProvider)
            .rebuildWindow(dueTomorrowEnabled: dueTomorrow);
      } catch (e) {
        debugPrint('[derived] alarm refresh failed type=${e.runtimeType}');
      }
    },
  );
  ref.onDispose(service.dispose);
  return service;
});
