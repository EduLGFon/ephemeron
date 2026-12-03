import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/planning/day_planner.dart';

const DayPlanWindow todayPlanWindow = DayPlanWindow();

class TodayPlanSnapshot {
  const TodayPlanSnapshot({
    required this.plannedTaskMinutes,
    required this.freeMinutes,
  });

  final int plannedTaskMinutes;
  final int freeMinutes;
}

class TodayPlanSuggestion {
  const TodayPlanSuggestion({
    required this.task,
    required this.startMinute,
    required this.endMinute,
  });

  final Task task;
  final int startMinute;
  final int endMinute;
}

TodayPlanSnapshot buildTodayPlanSnapshot({
  required List<OccurrenceCacheData> occurrences,
  required List<Task> tasks,
  required DateTime day,
  DayPlanWindow window = todayPlanWindow,
}) {
  final planWindow = _effectiveWindow(day, window);
  final busy = busyIntervalsFromOccurrences(occurrences, day);
  final merged = mergeBusyIntervals(busy, planWindow ?? todayPlanWindow);
  final busyMinutes = merged.fold<int>(0, (sum, i) => sum + i.$2 - i.$1);
  final plannedTaskMinutes = planWindow == null
      ? 0
      : _plannedTaskMinutes(tasks, day, planWindow);
  final freeMinutes = planWindow == null
      ? 0
      : planWindow.durationMinutes - busyMinutes;
  return TodayPlanSnapshot(
    plannedTaskMinutes: plannedTaskMinutes,
    freeMinutes: freeMinutes < 0 ? 0 : freeMinutes,
  );
}

List<TodayPlanSuggestion> suggestTodayPlan({
  required List<OccurrenceCacheData> occurrences,
  required List<Task> tasks,
  required DateTime day,
  DayPlanWindow window = todayPlanWindow,
}) {
  final planWindow = _effectiveWindow(day, window);
  if (planWindow == null) return const <TodayPlanSuggestion>[];
  final busy = busyIntervalsFromOccurrences(occurrences, day);
  final candidates = tasks
      .where(canScheduleInPlanBatch)
      .toList(growable: false);
  final sorted = [...candidates]..sort(_comparePlanCandidates);
  final result = const DayPlanner().plan(
    busyIntervals: busy,
    tasks: [
      for (final task in sorted)
        PlanTask(id: task.id, durationMin: planDurationMinutes(task)),
    ],
    window: planWindow,
  );
  final byId = {for (final task in sorted) task.id: task};
  return [
    for (final slot in result.placements)
      if (byId[slot.taskId] case final task?)
        TodayPlanSuggestion(
          task: task,
          startMinute: slot.startMinute,
          endMinute: slot.endMinute,
        ),
  ];
}

PlannedSlot? suggestNextFreeSlot({
  required List<OccurrenceCacheData> occurrences,
  required Task task,
  required DateTime day,
  DayPlanWindow window = todayPlanWindow,
}) {
  final planWindow = _effectiveWindow(day, window);
  if (planWindow == null) return null;
  final result = const DayPlanner().plan(
    busyIntervals: busyIntervalsFromOccurrences(occurrences, day),
    tasks: [PlanTask(id: task.id, durationMin: planDurationMinutes(task))],
    window: planWindow,
  );
  if (result.placements.isEmpty) return null;
  return result.placements.first;
}

bool canScheduleInPlanBatch(Task task) {
  if (task.completedAt != null) return false;
  if (task.wontDo) return false;
  if (_hasPlannedBlock(task)) return false;
  if (task.plannedDate != null && task.plannedDate!.isNotEmpty) return false;
  return true;
}

bool _hasPlannedBlock(Task task) {
  return (task.plannedStart != null && task.plannedStart!.isNotEmpty) ||
      (task.plannedEnd != null && task.plannedEnd!.isNotEmpty);
}

int planDurationMinutes(Task task) {
  final value = task.durationMin;
  if (value == null || value <= 0) return 30;
  return value;
}

String planDayKey(DateTime day) {
  final y = day.year.toString().padLeft(4, '0');
  final m = day.month.toString().padLeft(2, '0');
  final d = day.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String planMinuteToIso(DateTime day, int minute) {
  final dt = DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '${planDayKey(dt)}T$h:$min';
}

// The plan starts no earlier than the plan day's own time, so a day
// snapshot taken later in the day only counts the remaining working window.
// Returns null when no working window remains today.
DayPlanWindow? _effectiveWindow(DateTime day, DayPlanWindow window) {
  final nowMinute = day.hour * 60 + day.minute;
  final start = window.startMinute > nowMinute ? window.startMinute : nowMinute;
  if (start >= window.endMinute) return null;
  return DayPlanWindow(startMinute: start, endMinute: window.endMinute);
}

List<BusyInterval> busyIntervalsFromOccurrences(
  List<OccurrenceCacheData> occurrences,
  DateTime day,
) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final dayEnd = dayStart.add(const Duration(days: 1));
  final intervals = <BusyInterval>[];
  for (final occ in occurrences) {
    final start = DateTime.fromMillisecondsSinceEpoch(occ.startUtc).toLocal();
    final end = DateTime.fromMillisecondsSinceEpoch(occ.endUtc).toLocal();
    if (!end.isAfter(dayStart) || !start.isBefore(dayEnd)) continue;

    final duration = occ.endUtc - occ.startUtc;
    final isAllDay =
        duration >= msPerDay - const Duration(hours: 2).inMilliseconds;
    if (isAllDay) {
      // All-day events are date-level, not timed blocks, so they must not
      // consume the 09:00-18:00 working window. Task projections are
      // date-level too and stay excluded from busy intervals.
      continue;
    }

    final clampedStart = start.isBefore(dayStart) ? dayStart : start;
    final clampedEnd = end.isAfter(dayEnd) ? dayEnd : end;
    final startMinute = clampedStart.hour * 60 + clampedStart.minute;
    var endMinute = clampedEnd.hour * 60 + clampedEnd.minute;
    if (!clampedEnd.isBefore(dayEnd)) {
      endMinute = 24 * 60;
    }
    if (endMinute > startMinute) {
      intervals.add(
        BusyInterval(startMinute: startMinute, endMinute: endMinute),
      );
    }
  }
  return intervals;
}

List<BusyInterval> busyIntervalsFromPlannedTasks(
  List<Task> tasks,
  DateTime day,
) {
  final dayKey = dateKey(day);
  final intervals = <BusyInterval>[];
  for (final task in tasks) {
    if (task.completedAt != null || task.wontDo) continue;
    final startRaw = task.plannedStart;
    if (startRaw != null && startRaw.isNotEmpty) {
      final start = DateTime.tryParse(startRaw);
      if (start == null) continue;
      if (dateKey(start) != dayKey) continue;
      final endRaw = task.plannedEnd;
      final end = endRaw != null && endRaw.isNotEmpty
          ? DateTime.tryParse(endRaw)
          : null;
      final resolvedEnd = end != null && end.isAfter(start)
          ? end
          : start.add(Duration(minutes: planDurationMinutes(task)));
      final startMinute = start.hour * 60 + start.minute;
      var endMinute = resolvedEnd.hour * 60 + resolvedEnd.minute;
      if (dateKey(resolvedEnd) != dayKey || endMinute <= startMinute) {
        endMinute = 24 * 60;
      }
      intervals.add(
        BusyInterval(startMinute: startMinute, endMinute: endMinute),
      );
    }
  }
  return intervals;
}

int _plannedTaskMinutes(List<Task> tasks, DateTime day, DayPlanWindow window) {
  final merged = mergeBusyIntervals(
    busyIntervalsFromPlannedTasks(tasks, day),
    window,
  );
  return merged.fold<int>(0, (sum, i) => sum + i.$2 - i.$1);
}

int _comparePlanCandidates(Task a, Task b) {
  final byDue = (a.dueDate ?? '9999-99-99').compareTo(
    b.dueDate ?? '9999-99-99',
  );
  if (byDue != 0) return byDue;
  final byDueTime = (a.dueTime ?? 24 * 60).compareTo(b.dueTime ?? 24 * 60);
  if (byDueTime != 0) return byDueTime;
  final byPriority = b.priority.compareTo(a.priority);
  if (byPriority != 0) return byPriority;
  final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  if (byTitle != 0) return byTitle;
  return a.id.compareTo(b.id);
}
