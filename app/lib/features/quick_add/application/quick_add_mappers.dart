// Entity -> draft mappers for edit mode. Pure functions where possible.
import 'dart:convert';

import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/domain/alarms/reminder.dart';

import 'quick_add_draft.dart';

DateTime? _parseDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim());
}

int? _parseMinute(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final dt = DateTime.tryParse(raw.trim());
  if (dt != null) return dt.hour * 60 + dt.minute;
  final parts = raw.trim().split(':');
  if (parts.length == 2) {
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h != null && m != null) return h * 60 + m;
  }
  return null;
}

TaskDraft taskToDraft(Task task, {List<String> tags = const <String>[]}) {
  return TaskDraft(
    title: task.title,
    notes: task.notes ?? '',
    listId: task.listId,
    dueTimeMinute: task.dueTime,
    dueDate: _parseDate(task.dueDate),
    plannedDate: _parseDate(task.plannedDate),
    plannedStartMinute: _parseMinute(task.plannedStart),
    plannedEndMinute: _parseMinute(task.plannedEnd),
    durationMin: task.durationMin,
    priority: task.priority,
    rrule: task.rrule,
    pinned: task.pinned,
    tags: tags,
    parentId: task.parentId,
    reminderMinutes: task.reminders == null || task.reminders!.trim().isEmpty
        ? const [0]
        : parseReminderOffsets(task.reminders),
    alarmPreset:
        AlarmPreset.tryParse(task.alarmPreset) ?? AlarmPreset.notification,
  );
}

EventDraft eventToDraft(Event event) {
  final start = event.startUtc == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          event.startUtc!,
          isUtc: true,
        ).toLocal();
  final end = event.endUtc == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          event.endUtc!,
          isUtc: true,
        ).toLocal();
  final startAt = start ?? DateTime.now();
  final endAt = (end != null && end.isAfter(startAt))
      ? end
      : startAt.add(const Duration(hours: 1));
  final allDayStart = _parseDate(event.startDate);
  final allDayEndExclusive = _parseDate(event.endDate);
  final allDayDays =
      event.isAllDay &&
          allDayStart != null &&
          allDayEndExclusive != null &&
          allDayEndExclusive.isAfter(allDayStart)
      ? allDayEndExclusive.difference(allDayStart).inDays
      : 1;
  final allDayLast = event.isAllDay
      ? addCalendarDays(allDayStart ?? DateTime.now(), allDayDays - 1)
      : endAt;
  return EventDraft(
    title: event.title,
    description: event.notes ?? '',
    calendarId: event.calendarId,
    isAllDay: event.isAllDay,
    date: event.isAllDay ? (allDayStart ?? DateTime.now()) : startAt,
    startMinute: start == null ? 0 : start.hour * 60 + start.minute,
    endDate: dateOnly(allDayLast),
    endMinute: event.isAllDay
        ? (start == null ? 0 : start.hour * 60 + start.minute)
        : endAt.hour * 60 + endAt.minute,
    allDayDays: allDayDays,
    rrule: event.rrule,
    timezone: event.tzId,
    location: event.location ?? '',
    colorId: event.colorId,
    createMeet: false,
    guests: const <String>[],
    reminderMinutes: parseReminderOffsets(event.reminders),
    alarmPreset:
        AlarmPreset.tryParse(event.alarmPreset) ?? AlarmPreset.notification,
    categories: _eventCategoriesOf(event),
  );
}

List<String> _eventCategoriesOf(Event event) {
  final raw = event.extendedPropertiesJson;
  if (raw == null || raw.isEmpty) return const <String>[];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const <String>[];
    final ms = decoded['ms'];
    if (ms is! Map) return const <String>[];
    final value = ms['categories'];
    if (value is! List) return const <String>[];
    return value.whereType<String>().toList(growable: false);
  } catch (_) {
    return const <String>[];
  }
}

HabitDraft habitToDraft(Habit habit) {
  final start = _parseDate(habit.startDate) ?? DateTime.now();
  return HabitDraft(
    name: habit.name,
    sectionId: habit.sectionId,
    frequency: habit.frequency,
    weekdaysMask: habit.weekdaysMask,
    weeklyTarget: habit.weeklyTarget,
    intervalDays: habit.intervalDays,
    goalType: habit.goalType,
    goalAmount: habit.goalAmount,
    unit: habit.unit,
    increment: habit.increment,
    goalDurationDays: habit.goalDurationDays,
    startDate: start,
    reminderMinute: habit.reminderTime == null
        ? null
        : _parseMinute(habit.reminderTime),
    alarmPreset:
        AlarmPreset.tryParse(habit.alarmPreset) ?? AlarmPreset.notification,
  );
}

NoteDraft noteToDraft(Note note) {
  return NoteDraft(
    title: note.title,
    body: note.body ?? '',
    folderId: note.folderId,
    linkedEventId: note.linkedEventId,
    pinned: note.pinned,
  );
}

CountdownDraft countdownToDraft(Countdown countdown) {
  final target = _parseDate(countdown.targetDate) ?? DateTime.now();
  return CountdownDraft(
    title: countdown.title,
    notes: countdown.notes ?? '',
    targetDate: target,
    yearlyRepeat: countdown.yearlyRepeat,
    showAge: countdown.showAge,
    alertOffsetDays: countdown.alertOffsetDays ?? 3,
    alertTimeMinute: countdown.alertTimeMin ?? 9 * 60,
    alarmPreset:
        AlarmPreset.tryParse(countdown.alarmPreset) ?? AlarmPreset.notification,
    linkedType: countdown.linkedType,
    linkedId: countdown.linkedId,
  );
}
