import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/habits/habit_stats.dart';
import 'weekly_review_models.dart';

const int weeklyReviewCap = 50;

DateTime weeklyReviewWindowStart(DateTime now) =>
    weeklyReviewWindowStartForLocal(now.toLocal());

DateTime weeklyReviewWindowStartForLocal(DateTime localNow) =>
    DateTime(localNow.year, localNow.month, localNow.day - 6);

DateTime weeklyReviewWindowEnd(DateTime now) =>
    weeklyReviewWindowEndForLocal(now.toLocal());

DateTime weeklyReviewWindowEndForLocal(DateTime localNow) =>
    DateTime(localNow.year, localNow.month, localNow.day, 23, 59, 59, 999);

DateTime weeklyReviewUpcomingEnd(DateTime now) =>
    weeklyReviewUpcomingEndForLocal(now.toLocal());

DateTime weeklyReviewUpcomingEndForLocal(DateTime localNow) => DateTime(
  localNow.year,
  localNow.month,
  localNow.day + 7,
  localNow.hour,
  localNow.minute,
  localNow.second,
  localNow.millisecond,
  localNow.microsecond,
);

bool isWeeklyReviewOverdueTask(Task task, DateTime now) {
  if (task.completedAt != null) return false;
  final due = task.dueDate;
  if (due == null) return false;
  return due.compareTo(dateKey(now.toLocal())) < 0;
}

bool isWeeklyReviewUnscheduledTask(Task task) {
  return _blank(task.plannedStart) &&
      _blank(task.plannedDate) &&
      _blank(task.dueDate);
}

bool _blank(String? value) => value == null || value.isEmpty;

List<Task> selectCompletedTasksInWindow(
  Iterable<Task> tasks,
  DateTime now, {
  int cap = weeklyReviewCap,
}) {
  final start = weeklyReviewWindowStart(now);
  final end = weeklyReviewWindowEnd(now);
  final startMs = start.millisecondsSinceEpoch;
  final endMs = end.millisecondsSinceEpoch;
  final selected =
      tasks
          .where((task) {
            final completedAt = task.completedAt;
            if (completedAt == null) return false;
            return completedAt >= startMs && completedAt <= endMs;
          })
          .toList(growable: false)
        ..sort((a, b) => (b.completedAt ?? 0).compareTo(a.completedAt ?? 0));
  return selected.take(cap).toList(growable: false);
}

List<Task> selectOverdueTasks(
  Iterable<Task> tasks,
  DateTime now, {
  int cap = weeklyReviewCap,
}) {
  final today = dateKey(now.toLocal());
  final selected =
      tasks
          .where((task) => isWeeklyReviewOverdueTask(task, now))
          .toList(growable: false)
        ..sort((a, b) {
          final due = (a.dueDate ?? '').compareTo(b.dueDate ?? '');
          if (due != 0) return due;
          return a.sortOrder.compareTo(b.sortOrder);
        });
  // Keep deterministic order; cap after sort.
  final capped = selected.take(cap).toList(growable: false);
  // Ensure comparison uses same today definition as predicate.
  assert(capped.every((task) => task.dueDate!.compareTo(today) < 0));
  return capped;
}

List<Task> selectUnscheduledTasks(
  Iterable<Task> tasks, {
  int cap = weeklyReviewCap,
}) {
  final selected =
      tasks
          .where(
            (task) =>
                task.completedAt == null && isWeeklyReviewUnscheduledTask(task),
          )
          .toList(growable: false)
        ..sort((a, b) {
          final sort = a.sortOrder.compareTo(b.sortOrder);
          if (sort != 0) return sort;
          return a.title.compareTo(b.title);
        });
  return selected.take(cap).toList(growable: false);
}

List<WeeklyReviewHabitCompliance> buildHabitCompliance(
  Iterable<Habit> habits,
  Map<String, HabitStatsSummary?> statsByHabitId, {
  int cap = weeklyReviewCap,
}) {
  final selected =
      habits
          .where((habit) => !habit.archived)
          .map(
            (habit) => WeeklyReviewHabitCompliance(
              habitId: habit.id,
              name: habit.name,
              compliance7: (statsByHabitId[habit.id]?.compliance7 ?? 0)
                  .clamp(0.0, 1.0)
                  .toDouble(),
            ),
          )
          .toList(growable: false)
        ..sort((a, b) {
          final compliance = b.compliance7.compareTo(a.compliance7);
          if (compliance != 0) return compliance;
          return a.name.compareTo(b.name);
        });
  return selected.take(cap).toList(growable: false);
}

List<WeeklyReviewDayFocus> buildFocusByDay(
  List<int> weekMinutes,
  DateTime now,
) => buildFocusByDayForLocal(weekMinutes, now.toLocal());

List<WeeklyReviewDayFocus> buildFocusByDayForLocal(
  List<int> weekMinutes,
  DateTime localNow,
) {
  final minutes = weekMinutes.length >= 7
      ? weekMinutes.sublist(weekMinutes.length - 7)
      : <int>[...List<int>.filled(7 - weekMinutes.length, 0), ...weekMinutes];
  return List<WeeklyReviewDayFocus>.generate(7, (index) {
    final day = DateTime(
      localNow.year,
      localNow.month,
      localNow.day - (6 - index),
    );
    return WeeklyReviewDayFocus(day: day, minutes: minutes[index]);
  }, growable: false);
}

List<OccurrenceCacheData> selectUpcomingEvents(
  Iterable<OccurrenceCacheData> occurrences,
  DateTime now, {
  int cap = weeklyReviewCap,
}) {
  final localNow = now.toLocal();
  final startMs = localNow.millisecondsSinceEpoch;
  final endMs = weeklyReviewUpcomingEnd(now).millisecondsSinceEpoch;
  final selected =
      occurrences
          .where(
            (occurrence) =>
                occurrence.sourceType == 'event' &&
                occurrence.startUtc >= startMs &&
                occurrence.startUtc < endMs,
          )
          .toList(growable: false)
        ..sort((a, b) => a.startUtc.compareTo(b.startUtc));
  return selected.take(cap).toList(growable: false);
}

WeeklyReviewSummary buildWeeklyReviewSummary({
  required DateTime now,
  required Iterable<Task> completedTasks,
  required Iterable<Task> openTasks,
  required Iterable<Habit> habits,
  required Map<String, HabitStatsSummary?> habitStatsById,
  required List<int> focusWeekMinutes,
  required Iterable<OccurrenceCacheData> upcomingOccurrences,
  int cap = weeklyReviewCap,
}) {
  return WeeklyReviewSummary(
    windowStart: weeklyReviewWindowStart(now),
    windowEnd: weeklyReviewWindowEnd(now),
    completedTasks: selectCompletedTasksInWindow(completedTasks, now, cap: cap),
    habitCompliance: buildHabitCompliance(habits, habitStatsById, cap: cap),
    focusByDay: buildFocusByDay(focusWeekMinutes, now),
    overdueTasks: selectOverdueTasks(openTasks, now, cap: cap),
    unscheduledTasks: selectUnscheduledTasks(openTasks, cap: cap),
    upcomingEvents: selectUpcomingEvents(upcomingOccurrences, now, cap: cap),
  );
}
