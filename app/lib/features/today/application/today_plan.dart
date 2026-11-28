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
  final busy = busyIntervalsFromOccurrences(occurrences, day);
  final merged = _mergeBusy(busy, window);
  final busyMinutes = merged.fold<int>(0, (sum, i) => sum + i.$2 - i.$1);
  final plannedTaskMinutes = _plannedTaskMinutes(tasks, day, window);
  final freeMinutes = window.durationMinutes - busyMinutes;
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
    window: window,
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
  required List<Task> tasks,
  required Task task,
  required DateTime day,
  DayPlanWindow window = todayPlanWindow,
}) {
  final busy = busyIntervalsFromOccurrences(occurrences, day);
  final result = const DayPlanner().plan(
    busyIntervals: busy,
    tasks: [PlanTask(id: task.id, durationMin: planDurationMinutes(task))],
    window: window,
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
    if (occ.endUtc - occ.startUtc >= msPerDay) {
      intervals.add(const BusyInterval(startMinute: 0, endMinute: 24 * 60));
      continue;
    }
    final startMinute = start.hour * 60 + start.minute;
    var endMinute = end.hour * 60 + end.minute;
    if (end.isAfter(dayEnd) ||
        (endMinute <= startMinute && end.isAfter(start))) {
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
  final merged = _mergeBusy(busyIntervalsFromPlannedTasks(tasks, day), window);
  return merged.fold<int>(0, (sum, i) => sum + i.$2 - i.$1);
}

List<(int, int)> _mergeBusy(List<BusyInterval> busy, DayPlanWindow window) {
  final clipped = <(int, int)>[];
  for (final interval in busy) {
    final start = interval.startMinute.clamp(
      window.startMinute,
      window.endMinute,
    );
    final end = interval.endMinute.clamp(window.startMinute, window.endMinute);
    if (end > start) clipped.add((start, end));
  }
  clipped.sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <(int, int)>[];
  for (final interval in clipped) {
    if (merged.isEmpty || interval.$1 > merged.last.$2) {
      merged.add(interval);
    } else {
      final last = merged.removeLast();
      merged.add((last.$1, interval.$2 > last.$2 ? interval.$2 : last.$2));
    }
  }
  return merged;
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
