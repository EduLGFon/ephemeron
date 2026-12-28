// Riverpod providers for habits. UI reads only from Drift streams
// (streaks derive from the logs stream input via the repository).
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/db_provider.dart';
import '../../../core/time/local_day.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/habit_repository.dart';
import '../../../domain/habits/date_key.dart';
import '../../../domain/habits/habit_stats.dart';
import '../../settings/application/settings_providers.dart';
import '../../../data/services/habit_timer_store.dart';

final habitRepositoryProvider = Provider<HabitRepository>((ref) {
  return HabitRepository(ref.watch(appDatabaseProvider));
});

String habitTodayKey() => habitDateKey(DateTime.now());

final habitSectionsProvider = StreamProvider<List<HabitSection>>((ref) {
  return ref.watch(habitRepositoryProvider).watchSections();
});

final habitsProvider = StreamProvider.family<List<Habit>, bool>((
  ref,
  archived,
) {
  return ref.watch(habitRepositoryProvider).watchHabits(archived: archived);
});

final habitLogsProvider = StreamProvider.family<List<HabitLog>, String>((
  ref,
  habitId,
) {
  return ref.watch(habitRepositoryProvider).watchLogs(habitId);
});

final habitByIdProvider = StreamProvider.family<Habit?, String>((ref, id) {
  return ref.watch(habitRepositoryProvider).watchHabitById(id);
});

final habitStreakProvider =
    FutureProvider.family<({int current, int best}), String>((ref, habitId) {
      final today = ref.watch(localDayProvider);
      return ref.watch(habitRepositoryProvider).streaks(habitId, today);
    });

final habitStatsProvider = StreamProvider.family<HabitStatsSummary?, String>((
  ref,
  habitId,
) {
  final today = ref.watch(localDayProvider);
  return ref.watch(habitRepositoryProvider).watchHabitStats(habitId, today);
});

/// Day the habit list acts on (backfill past days). Defaults to today.
final selectedHabitDayProvider = NotifierProvider<SelectedHabitDay, String>(
  SelectedHabitDay.new,
);

class SelectedHabitDay extends Notifier<String> {
  bool _followToday = true;

  @override
  String build() {
    final today = ref.read(localDayProvider);
    ref.listen<String>(localDayProvider, (_, next) {
      if (_followToday) state = next;
    });
    return today;
  }

  void select(String day) {
    _followToday = day == ref.read(localDayProvider);
    state = day;
  }
}

final showArchivedHabitsProvider = NotifierProvider<ShowArchivedHabits, bool>(
  ShowArchivedHabits.new,
);

class ShowArchivedHabits extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final habitTimerStoreProvider = FutureProvider<HabitTimerStore>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  return HabitTimerStore(prefs);
});
