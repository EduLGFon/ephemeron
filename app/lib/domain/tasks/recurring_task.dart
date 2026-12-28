// Recurring task helpers. Pure Dart; uses recurrence engine for date math.

import 'package:ephemeron/domain/recurrence/recurrence_rule.dart';

/// Compute the next due date for a recurring task after completion.
///
/// [mode] is 'from_due_date' (default) or 'from_completion_date'.
///
/// When [seriesOriginUtc] is supplied, COUNT rules are evaluated against the
/// original series anchor instead of re-anchoring on the current occurrence.
/// [consumedOccurrences] caps 'from_completion_date' series by the number of
/// occurrences already materialized in the series.
DateTime? nextTaskDueDate({
  required DateTime? currentDueUtc,
  required DateTime completedAtUtc,
  required String? rrule,
  required String mode,
  String? tzId,
  DateTime? seriesOriginUtc,
  int? consumedOccurrences,
}) {
  if (rrule == null || rrule.isEmpty) return null;
  final rule = RecurrenceRule.parse(
    rrule,
    allDay:
        currentDueUtc != null &&
        currentDueUtc.hour == 0 &&
        currentDueUtc.minute == 0 &&
        currentDueUtc.second == 0,
  );
  if (rule.count != null &&
      consumedOccurrences != null &&
      consumedOccurrences >= rule.count!) {
    return null;
  }
  final current = currentDueUtc ?? completedAtUtc;
  final base = (mode == 'from_completion_date') ? completedAtUtc : current;
  final anchor =
      (mode == 'from_due_date' && rule.count != null && seriesOriginUtc != null)
      ? seriesOriginUtc
      : base;
  final occs = expandOccurrences(
    startUtc: anchor,
    rrule: rrule,
    tzId: tzId,
    allDay: rule.allDay,
    rangeStartUtc: base.add(const Duration(seconds: 1)),
    cap: 1,
  );
  if (occs.isEmpty) return null;
  return occs.first;
}
