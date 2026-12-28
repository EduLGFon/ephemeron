import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/habits/habit_stats.dart';
import '../../calendar/application/calendar_cache_coordinator.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../calendar/application/calendar_state.dart';
import '../../focus/application/focus_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import 'weekly_review_aggregation.dart';
import 'weekly_review_models.dart';

/// Local Drift reads normally finish in milliseconds; a source that never
/// settles must not keep the screen in its loading state forever.
const Duration weeklyReviewSourceTimeout = Duration(seconds: 2);

/// Cache work is best effort and must stay off the review screen's critical
/// path, so it gets a tighter bound than the user's own data.
const Duration weeklyReviewOccurrenceTimeout = Duration(seconds: 1);

final weeklyReviewProvider = FutureProvider.autoDispose<WeeklyReviewSummary>((
  ref,
) async {
  final now = DateTime.now();
  final errors = _ReviewErrors();

  // Start every independent read before awaiting any of them. A hanging
  // source then costs at most one timeout, not a serial chain of them.
  final completedRead = _bounded(
    ref.watch(completedProvider(null).future),
    const <Task>[],
    errors,
  );
  final openRead = _bounded(
    ref.watch(openTasksProvider(null).future),
    const <Task>[],
    errors,
  );
  final habitsRead = _bounded(
    ref.watch(habitsProvider(false).future),
    const <Habit>[],
    errors,
  );
  final focusRead = _bounded(
    ref.watch(focusWeekMinutesProvider.future),
    List<int>.filled(7, 0),
    errors,
  );
  final upcomingRead = _readUpcoming(ref, now);

  await Future.wait(<Future<void>>[
    completedRead.then((_) {}),
    openRead.then((_) {}),
    habitsRead.then((_) {}),
    focusRead.then((_) {}),
    upcomingRead.then((_) {}),
  ]);
  // Real failures still reach the screen's error branch; only timeouts fall
  // back to an empty contribution.
  errors.throwIfAny();

  final habitStatsById = <String, HabitStatsSummary?>{};
  final statsReads = <Future<void>>[];
  for (final habit in (await habitsRead).take(weeklyReviewCap)) {
    statsReads.add(() async {
      try {
        habitStatsById[habit.id] = await ref
            .read(habitStatsProvider(habit.id).future)
            .timeout(weeklyReviewSourceTimeout, onTimeout: () => null);
      } catch (_) {
        // Per-habit stats are best effort; keep the rest of the review.
        habitStatsById[habit.id] = null;
      }
    }());
  }
  await Future.wait(statsReads);

  return buildWeeklyReviewSummary(
    now: now,
    completedTasks: await completedRead,
    openTasks: await openRead,
    habits: await habitsRead,
    habitStatsById: habitStatsById,
    focusWeekMinutes: await focusRead,
    upcomingOccurrences: await upcomingRead,
  );
});

Future<List<OccurrenceCacheData>> _readUpcoming(Ref ref, DateTime now) async {
  final repo = ref.read(occurrenceRepositoryProvider);
  final coordinator = ref.read(calendarCacheCoordinatorProvider);
  final from = now.toUtc();
  final to = weeklyReviewUpcomingEnd(now).toUtc();
  try {
    // Route through the same single-flight coordinator as Calendar/Today so
    // review never runs a parallel rebuild against a half-written window. If
    // it is slow, fall back to the last complete cached rows below.
    await coordinator
        .ensureRange(CalendarRange(fromUtc: from, toUtc: to))
        .timeout(weeklyReviewOccurrenceTimeout);
  } on TimeoutException {
    // Read cached complete rows below; the shared coordinator keeps the
    // in-flight rebuild serialized for later callers.
  } catch (_) {
    // Best effort: cached rows remain safe to read.
  }
  try {
    return await repo
        .watchWindow(from, to)
        .first
        .timeout(
          weeklyReviewOccurrenceTimeout,
          onTimeout: () => const <OccurrenceCacheData>[],
        );
  } catch (_) {
    // Best effort: show an empty upcoming section when the cache is missing.
    return const <OccurrenceCacheData>[];
  }
}

Future<T> _bounded<T>(
  Future<T> future,
  T fallback,
  _ReviewErrors errors,
) async {
  try {
    return await future.timeout(
      weeklyReviewSourceTimeout,
      onTimeout: () => fallback,
    );
  } catch (error, stackTrace) {
    errors.add(error, stackTrace);
    return fallback;
  }
}

/// Collects real source failures so they can be surfaced once every bounded
/// read has settled, instead of being swallowed with its fallback value.
class _ReviewErrors {
  Object? _error;
  StackTrace? _stackTrace;

  void add(Object error, StackTrace stackTrace) {
    _error ??= error;
    _stackTrace ??= stackTrace;
  }

  void throwIfAny() {
    final error = _error;
    if (error != null) Error.throwWithStackTrace(error, _stackTrace!);
  }
}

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
      if (task.dueDate == null &&
          task.plannedDate == null &&
          task.plannedStart == null) {
        continue;
      }
      final plan = taskReschedulePlan(task, target);
      try {
        await repo.updateTask(
          task.id,
          dueDate: () => target,
          plannedDate: () => plan.plannedDate,
          plannedStart: () => plan.plannedStart,
          plannedEnd: () => plan.plannedEnd,
        );
        rescheduled++;
      } catch (_) {
        failed++;
      }
    }
    return (rescheduled: rescheduled, failed: failed);
  }
}
