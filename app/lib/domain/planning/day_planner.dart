// Pure Dart day planner: computes non-overlapping task placements in free
// slots within a local working window. No Flutter or Drift imports.
class DayPlanWindow {
  const DayPlanWindow({this.startMinute = 9 * 60, this.endMinute = 18 * 60})
    : assert(startMinute >= 0),
      assert(endMinute <= 24 * 60),
      assert(startMinute < endMinute);

  final int startMinute;
  final int endMinute;

  int get durationMinutes => endMinute - startMinute;
}

class BusyInterval {
  const BusyInterval({required this.startMinute, required this.endMinute})
    : assert(endMinute > startMinute);

  final int startMinute;
  final int endMinute;
}

class PlanTask {
  const PlanTask({required this.id, required this.durationMin})
    : assert(durationMin > 0);

  final String id;
  final int durationMin;
}

class PlannedSlot {
  const PlannedSlot({
    required this.taskId,
    required this.startMinute,
    required this.endMinute,
  });

  final String taskId;
  final int startMinute;
  final int endMinute;

  int get durationMinutes => endMinute - startMinute;
}

class DayPlanResult {
  const DayPlanResult({
    required this.placements,
    required this.freeMinutes,
    required this.plannedMinutes,
  });

  final List<PlannedSlot> placements;
  final int freeMinutes;
  final int plannedMinutes;
}

class DayPlanner {
  const DayPlanner();

  DayPlanResult plan({
    required List<BusyInterval> busyIntervals,
    required List<PlanTask> tasks,
    DayPlanWindow window = const DayPlanWindow(),
  }) {
    final merged = _mergeBusy(busyIntervals, window);
    final freeSlots = _freeSlots(merged, window);
    final freeMinutes = freeSlots.fold<int>(
      0,
      (sum, slot) => sum + slot.$2 - slot.$1,
    );
    final placements = <PlannedSlot>[];
    var plannedMinutes = 0;

    // Mutable copy of free slots as [start, end].
    final slots = freeSlots.map((slot) => [slot.$1, slot.$2]).toList();
    for (final task in tasks) {
      final duration = task.durationMin;
      if (duration <= 0) continue;
      final slotIndex = slots.indexWhere(
        (slot) => slot[1] - slot[0] >= duration,
      );
      if (slotIndex == -1) continue;
      final slot = slots[slotIndex];
      final start = slot[0];
      final end = start + duration;
      placements.add(
        PlannedSlot(taskId: task.id, startMinute: start, endMinute: end),
      );
      plannedMinutes += duration;
      slot[0] = end;
      if (slot[1] - slot[0] <= 0) {
        slots.removeAt(slotIndex);
      }
    }

    return DayPlanResult(
      placements: List<PlannedSlot>.unmodifiable(placements),
      freeMinutes: freeMinutes,
      plannedMinutes: plannedMinutes,
    );
  }

  List<(int, int)> _mergeBusy(List<BusyInterval> busy, DayPlanWindow window) {
    final clipped = <(int, int)>[];
    for (final interval in busy) {
      final start = interval.startMinute.clamp(
        window.startMinute,
        window.endMinute,
      );
      final end = interval.endMinute.clamp(
        window.startMinute,
        window.endMinute,
      );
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

  List<(int, int)> _freeSlots(
    List<(int, int)> mergedBusy,
    DayPlanWindow window,
  ) {
    final slots = <(int, int)>[];
    var cursor = window.startMinute;
    for (final busy in mergedBusy) {
      if (busy.$1 > cursor) {
        slots.add((cursor, busy.$1));
      }
      if (busy.$2 > cursor) cursor = busy.$2;
      if (cursor >= window.endMinute) break;
    }
    if (cursor < window.endMinute) {
      slots.add((cursor, window.endMinute));
    }
    return slots;
  }
}
