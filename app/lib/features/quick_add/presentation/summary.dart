import 'package:ephemeron/core/time/picker_memory.dart' show formatHhmm;
import 'package:ephemeron/domain/tasks/eisenhower.dart'
    show matrixPriorityLabel;
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:intl/intl.dart';

/// Human-readable one-line summary for a quick-add draft.
///
/// Pure: no widgets, no BuildContext. Uses [AppLocalizations] for labels and
/// [DateFormat] for date formatting (same pattern as DeviceDateFormat).
String quickAddSummary(
  QuickAddDraft draft,
  AppLocalizations l10n,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  return switch (draft) {
    EventDraft d => _eventSummary(d, l10n, today),
    TaskDraft d => _taskSummary(d, l10n, today),
    HabitDraft d => _habitSummary(d, l10n),
    NoteDraft d => _noteSummary(d, l10n),
    CountdownDraft d => _countdownSummary(d, l10n, today),
  };
}

String _eventSummary(EventDraft draft, AppLocalizations l10n, DateTime today) {
  final parts = <String>[_dateLabel(draft.date, today, l10n)];
  if (draft.isAllDay) {
    parts.add(l10n.fabAllDay);
    if (draft.allDayDays > 1) {
      parts.add('${draft.allDayDays} ${l10n.fabDays}');
    }
  } else {
    final start = formatHhmm(draft.startMinute ~/ 60, draft.startMinute % 60);
    final end = formatHhmm(draft.endMinute ~/ 60, draft.endMinute % 60);
    final sameDay = dateOnly(draft.date) == dateOnly(draft.endDate);
    parts.add(
      sameDay
          ? '$start - $end'
          : '$start - ${_dateLabel(draft.endDate, today, l10n)} $end',
    );
  }
  return parts.join(' · ');
}

String _taskSummary(TaskDraft draft, AppLocalizations l10n, DateTime today) {
  final priority =
      matrixPriorityLabel(draft.priority) ?? l10n.streamPeekPriorityNone;
  final due = draft.dueDate == null
      ? l10n.fabNoDate
      : _dateLabel(draft.dueDate!, today, l10n);
  return [priority, due].join(' · ');
}

String _habitSummary(HabitDraft draft, AppLocalizations l10n) {
  final frequency = _frequencyLabel(draft, l10n);
  final goal = _habitGoalLabel(draft, l10n);
  return [frequency, goal].join(' · ');
}

String _noteSummary(NoteDraft draft, AppLocalizations l10n) {
  return draft.pinned ? l10n.fabPinned : l10n.fabNone;
}

String _countdownSummary(
  CountdownDraft draft,
  AppLocalizations l10n,
  DateTime today,
) {
  final date = _dateLabel(draft.targetDate, today, l10n);
  final alert = '${l10n.fabAlert} ${draft.alertOffsetDays}d';
  return [date, alert].join(' · ');
}

String _dateLabel(DateTime date, DateTime today, AppLocalizations l10n) {
  final d = DateTime(date.year, date.month, date.day);
  final t = DateTime(today.year, today.month, today.day);
  if (d == t) return l10n.fabToday;
  if (d == t.add(const Duration(days: 1))) return l10n.fabTomorrow;
  return DateFormat.yMMMd().format(d);
}

String _frequencyLabel(HabitDraft draft, AppLocalizations l10n) {
  return switch (draft.frequency) {
    'daily' => l10n.fabDailyPreset,
    'weekdays' => l10n.fabWeekdaysPreset,
    'weekly' => l10n.fabWeekly,
    'interval' => l10n.fabEveryNDays.replaceFirst(
      'N',
      '${draft.intervalDays ?? 2}',
    ),
    _ => draft.frequency,
  };
}

String _habitGoalLabel(HabitDraft draft, AppLocalizations l10n) {
  final amount = draft.goalAmount;
  if (amount != null) {
    final formatted = _formatAmount(amount);
    final unit = draft.unit?.trim();
    if (unit != null && unit.isNotEmpty) {
      return '$formatted $unit';
    }
    return formatted;
  }
  return switch (draft.goalType ?? 'check') {
    'time' => l10n.fabTime,
    'count' => l10n.fabAmount,
    _ => l10n.streamMarkActionComplete,
  };
}

String _formatAmount(double amount) {
  final rounded = amount.roundToDouble();
  if ((amount - rounded).abs() < 0.000001) return rounded.toInt().toString();
  return amount.toString();
}
