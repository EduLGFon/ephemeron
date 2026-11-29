import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/habits/habit_stats.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../focus/application/focus_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import 'weekly_review_aggregation.dart';
import 'weekly_review_models.dart';

final weeklyReviewProvider = FutureProvider.autoDispose<WeeklyReviewSummary>((
  ref,
) async {
  final now = DateTime.now();
  final completed = await ref.watch(completedProvider(null).future);
  final open = await ref.watch(openTasksProvider(null).future);
  final habits = await ref.watch(habitsProvider(false).future);
  final focusWeek = await ref.watch(focusWeekMinutesProvider.future);

  final habitStatsById = <String, HabitStatsSummary?>{};
  for (final habit in habits.take(weeklyReviewCap)) {
    try {
      habitStatsById[habit.id] = await ref.read(
        habitStatsProvider(habit.id).future,
      );
    } catch (_) {
      habitStatsById[habit.id] = null;
    }
  }

  final occurrenceRepo = ref.read(occurrenceRepositoryProvider);
  final from = now.toUtc();
  final to = now.toUtc().add(const Duration(days: 7));
  List<OccurrenceCacheData> upcoming = const <OccurrenceCacheData>[];
  try {
    await occurrenceRepo.rebuildWindow(windowStartUtc: from, windowEndUtc: to);
    upcoming = await occurrenceRepo.watchWindow(from, to).first;
  } catch (_) {
    // Best effort: show empty upcoming section when cache is unavailable.
  }

  return buildWeeklyReviewSummary(
    now: now,
    completedTasks: completed,
    openTasks: open,
    habits: habits,
    habitStatsById: habitStatsById,
    focusWeekMinutes: focusWeek,
    upcomingOccurrences: upcoming,
  );
});

final weeklyReviewRescheduleProvider = Provider.autoDispose(
  (ref) => WeeklyReviewReschedule(ref),
);

class WeeklyReviewReschedule {
  WeeklyReviewReschedule(this._ref);

  final Ref _ref;

  Future<({int rescheduled, int failed})> rescheduleOverdue({
    required List<Task> tasks,
    required DateTime day,
  }) async {
    final repo = _ref.read(taskRepositoryProvider);
    final target = dateKey(day.toLocal());
    var rescheduled = 0;
    var failed = 0;
    for (final task in tasks.take(weeklyReviewCap)) {
      if (task.completedAt != null) continue;
      if (task.dueDate == null) continue;
      try {
        await repo.updateTask(task.id, dueDate: () => target);
        rescheduled++;
      } catch (_) {
        failed++;
      }
    }
    return (rescheduled: rescheduled, failed: failed);
  }
}
