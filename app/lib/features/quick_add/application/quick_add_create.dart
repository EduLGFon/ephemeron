// Draft-to-repository mapping for the FAB quick-add pill.
//
// The build*Args helpers are pure so tests can assert the exact values passed
// to repositories. The create* helpers resolve container ids and call the
// existing repositories; alarm scheduling stays decoupled.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/picker_memory.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/alarms/reminder.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../countdowns/application/countdowns_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../notes/application/notes_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../../../data/repositories/note_repository.dart';
import '../../tasks/application/tasks_providers.dart';

import 'package:drift/drift.dart';

import 'quick_add_draft.dart';

import 'dart:convert';

import 'package:ephemeron/core/db/db_provider.dart';

import '../../../domain/recurrence/recurrence_rule.dart';

class EventCreateArgs {
  const EventCreateArgs({
    required this.calendarId,
    required this.title,
    this.startUtc,
    this.endUtc,
    this.startDate,
    this.endDate,
    required this.allDay,
    this.tzId,
    this.rrule,
    this.location,
    this.notes,
    this.colorId,
    required this.createMeet,
    required this.reminders,
    required this.alarmPreset,
    required this.guests,
  });

  final String calendarId;
  final String title;
  final DateTime? startUtc;
  final DateTime? endUtc;
  final String? startDate;
  final String? endDate;
  final bool allDay;
  final String? tzId;
  final String? rrule;
  final String? location;
  final String? notes;
  final String? colorId;
  final bool createMeet;
  final String reminders;
  final String alarmPreset;
  final List<String> guests;
}

class TaskCreateArgs {
  const TaskCreateArgs({
    required this.title,
    this.listId,
    this.notes,
    required this.priority,
    this.dueDate,
    this.plannedDate,
    this.plannedStart,
    this.plannedEnd,
    this.dueTime,
    this.durationMin,
    this.rrule,
    this.parentId,
    required this.pinned,
    required this.tags,
    required this.reminders,
    required this.alarmPreset,
  });

  final String title;
  final String? listId;
  final String? notes;
  final int priority;
  final String? dueDate;
  final String? plannedDate;
  final String? plannedStart;
  final String? plannedEnd;
  final int? dueTime;
  final int? durationMin;
  final String? rrule;
  final String? parentId;
  final bool pinned;
  final List<String> tags;
  final String reminders;
  final String alarmPreset;
}

class HabitCreateArgs {
  const HabitCreateArgs({
    required this.name,
    this.sectionId,
    required this.frequency,
    required this.weekdaysMask,
    this.weeklyTarget,
    this.intervalDays,
    this.goalType,
    this.goalAmount,
    this.unit,
    this.increment,
    this.goalDurationDays,
    required this.startDate,
    this.reminderTime,
    required this.alarmPreset,
  });

  final String name;
  final String? sectionId;
  final String frequency;
  final int weekdaysMask;
  final int? weeklyTarget;
  final int? intervalDays;
  final String? goalType;
  final double? goalAmount;
  final String? unit;
  final double? increment;
  final int? goalDurationDays;
  final String startDate;
  final String? reminderTime;
  final String alarmPreset;
}

class NoteCreateArgs {
  const NoteCreateArgs({
    required this.title,
    this.body,
    this.folderId,
    this.linkedEventId,
    required this.pinned,
  });

  final String title;
  final String? body;
  final String? folderId;
  final String? linkedEventId;
  final bool pinned;
}

class CountdownCreateArgs {
  const CountdownCreateArgs({
    required this.title,
    this.targetDate,
    required this.yearlyRepeat,
    required this.showAge,
    this.notes,
    required this.alertOffsetDays,
    required this.alertTimeMin,
    required this.alarmPreset,
    this.linkedType,
    this.linkedId,
  });

  final String title;
  final String? targetDate;
  final bool yearlyRepeat;
  final bool showAge;
  final String? notes;
  final int alertOffsetDays;
  final int alertTimeMin;
  final String alarmPreset;
  final String? linkedType;
  final String? linkedId;
}

/// Calendars used by submit. Extracted so tests can inject the list without
/// opening the database.
final quickAddCalendarsProvider = Provider<Future<List<Calendar>>>(
  (ref) => ref.watch(calendarsProvider.future),
);

/// Thrown when an event has no writable calendar to save into.
class NoWritableCalendar implements Exception {
  const NoWritableCalendar();
}

EventCreateArgs buildEventArgs(EventDraft draft, {required String calendarId}) {
  final date = dateOnly(draft.date);
  final allDayDays = draft.allDayDays < 1 ? 1 : draft.allDayDays;
  final start = DateTime(
    date.year,
    date.month,
    date.day,
    draft.startMinute ~/ 60,
    draft.startMinute % 60,
  );
  final end = start.add(Duration(minutes: draft.durationMin));
  return EventCreateArgs(
    calendarId: calendarId,
    title: draft.title.trim(),
    startUtc: draft.isAllDay ? null : start.toUtc(),
    endUtc: draft.isAllDay ? null : end.toUtc(),
    startDate: draft.isAllDay ? formatYmd(date) : null,
    endDate: draft.isAllDay
        ? formatYmd(date.add(Duration(days: allDayDays)))
        : null,
    allDay: draft.isAllDay,
    tzId: draft.timezone,
    rrule: draft.rrule,
    location: _trimmedOrNull(draft.location),
    notes: _trimmedOrNull(draft.description),
    colorId: draft.colorId,
    createMeet: draft.createMeet,
    reminders: encodeReminderOffsets(draft.reminderMinutes),
    alarmPreset: draft.alarmPreset.id,
    guests: _sanitizeGuests(draft.guests),
  );
}

TaskCreateArgs buildTaskArgs(TaskDraft draft) {
  final plannedDate = draft.plannedDate == null
      ? null
      : dateOnly(draft.plannedDate!);
  DateTime? plannedStart;
  DateTime? plannedEnd;
  final startMinute = draft.plannedStartMinute;
  if (plannedDate != null && startMinute != null) {
    plannedStart = DateTime(
      plannedDate.year,
      plannedDate.month,
      plannedDate.day,
      startMinute ~/ 60,
      startMinute % 60,
    );
    final endMinute = draft.plannedEndMinute;
    plannedEnd = endMinute == null
        ? plannedStart.add(Duration(minutes: draft.durationMin ?? 60))
        : DateTime(
            plannedDate.year,
            plannedDate.month,
            plannedDate.day,
            endMinute ~/ 60,
            endMinute % 60,
          );
  }
  return TaskCreateArgs(
    title: draft.title.trim(),
    listId: draft.listId,
    notes: _trimmedOrNull(draft.notes),
    priority: draft.priority,
    dueDate: draft.dueDate == null ? null : formatYmd(draft.dueDate!),
    // A timed planned interval replaces the all-day planned date, matching
    // the task editor save path.
    plannedDate: plannedStart == null && plannedDate != null
        ? formatYmd(plannedDate)
        : null,
    plannedStart: plannedStart == null ? null : _localIso(plannedStart),
    plannedEnd: plannedEnd == null ? null : _localIso(plannedEnd),
    dueTime: draft.dueTimeMinute,
    durationMin: draft.durationMin,
    rrule: draft.rrule,
    parentId: draft.parentId,
    pinned: draft.pinned,
    tags: _sanitizeTags(draft.tags),
    reminders: encodeReminderOffsets(draft.reminderMinutes),
    alarmPreset: draft.alarmPreset.id,
  );
}

HabitCreateArgs buildHabitArgs(HabitDraft draft) {
  return HabitCreateArgs(
    name: draft.name.trim(),
    sectionId: draft.sectionId,
    frequency: draft.frequency,
    weekdaysMask: draft.frequency == 'weekdays' ? draft.weekdaysMask : 0,
    weeklyTarget: draft.frequency == 'weekly' ? draft.weeklyTarget : null,
    intervalDays: draft.frequency == 'interval' ? draft.intervalDays : null,
    goalType: draft.goalType,
    goalAmount: draft.goalAmount,
    unit: _trimmedOrNull(draft.unit ?? ''),
    increment: draft.increment,
    goalDurationDays: draft.goalDurationDays,
    startDate: formatYmd(dateOnly(draft.startDate)),
    reminderTime: draft.reminderMinute == null
        ? null
        : formatHhmm(draft.reminderMinute! ~/ 60, draft.reminderMinute! % 60),
    alarmPreset: draft.alarmPreset.id,
  );
}

NoteCreateArgs buildNoteArgs(NoteDraft draft) {
  final body = draft.body;
  return NoteCreateArgs(
    title: draft.title.trim(),
    body: body.trim().isEmpty ? null : body,
    folderId: draft.folderId,
    linkedEventId: draft.linkedEventId,
    pinned: draft.pinned,
  );
}

CountdownCreateArgs buildCountdownArgs(CountdownDraft draft) {
  return CountdownCreateArgs(
    title: draft.title.trim(),
    targetDate: formatYmd(dateOnly(draft.targetDate)),
    yearlyRepeat: draft.yearlyRepeat,
    showAge: draft.showAge,
    notes: _trimmedOrNull(draft.notes),
    alertOffsetDays: draft.alertOffsetDays,
    alertTimeMin: draft.alertTimeMinute,
    alarmPreset: draft.alarmPreset.id,
    linkedType: draft.linkedType,
    linkedId: draft.linkedId,
  );
}

Future<void> createEventFromDraft(Ref ref, EventDraft draft) async {
  final calendars = await ref.read(quickAddCalendarsProvider);
  final writable = <Calendar>[];
  for (final calendar in calendars) {
    if (calendar.deletedAt == null && !calendar.readOnly) {
      writable.add(calendar);
    }
  }
  // Resolve the DB only after the writable-calendar guard so a missing/error
  // calendar source fails fast without touching the database (and tests can
  // assert the failure without a real DB binding).
  if (writable.isEmpty) throw const NoWritableCalendar();
  final db = ref.read(appDatabaseProvider);
  final repo = ref.read(eventRepositoryProvider);
  final noteRepo = ref.read(noteRepositoryProvider);
  final requested = draft.calendarId;
  var calendar = requested == null
      ? null
      : _firstWhere<Calendar>(
          writable,
          (c) =>
              c.id == requested ||
              c.name.toLowerCase() == requested.toLowerCase(),
        );
  if (calendar == null) {
    // Prefer the remembered default calendar, as the old editor did. Settings
    // access is best-effort; fall back to the first writable calendar.
    try {
      final settings = await ref.read(settingsRepositoryProvider.future);
      final preferred = settings.defaultCalendarId;
      if (preferred != null) {
        calendar = _firstWhere<Calendar>(writable, (c) => c.id == preferred);
      }
    } catch (_) {}
  }
  calendar ??= writable.first;
  final args = buildEventArgs(draft, calendarId: calendar.id);
  final storedNotes = NoteRepository.cappedEventNotes(draft.description);
  final eventId = await repo.createEvent(
    calendarId: args.calendarId,
    title: args.title,
    startUtc: args.startUtc,
    endUtc: args.endUtc,
    startDate: args.startDate,
    endDate: args.endDate,
    allDay: args.allDay,
    tzId: args.tzId,
    rrule: args.rrule,
    location: args.location,
    notes: storedNotes,
    colorId: args.colorId,
    createMeet: args.createMeet,
    reminders: args.reminders,
    alarmPreset: args.alarmPreset,
  );
  // Remember the calendar used for the next event, matching the old editor.
  try {
    final settings = await ref.read(settingsRepositoryProvider.future);
    await settings.setDefaultCalendarId(calendar.id);
  } catch (_) {}
  if (args.guests.isNotEmpty) {
    await repo.setAttendees(eventId, args.guests);
  }
  await noteRepo.ensureDescriptionNote(
    eventId,
    draft.description.trim(),
    mirrorEventNotes: false,
  );
  await _saveEventCategories(db, eventId, draft.categories);
}

Future<void> createTaskFromDraft(Ref ref, TaskDraft draft) async {
  if (draft.plannedStartMinute != null && draft.plannedEndMinute != null) {
    if (draft.plannedEndMinute! <= draft.plannedStartMinute!) {
      throw Exception('Planned end must be after start.');
    }
  }
  if (draft.rrule != null &&
      draft.rrule!.trim().isNotEmpty &&
      !_isValidRrule(draft.rrule!)) {
    throw Exception('Invalid recurrence rule.');
  }
  final repo = ref.read(taskRepositoryProvider);
  final args = buildTaskArgs(draft);
  if (draft.listId == 'inbox') {
    // Inbox add must bypass the default/list-selection fallback entirely.
    await repo.createInboxTask(
      title: args.title.isEmpty ? 'Untitled' : args.title,
      priority: args.priority,
      dueDate: args.dueDate,
      dueTime: args.dueTime,
      rrule: args.rrule,
      tags: args.tags,
    );
    return;
  }
  final listId = await _resolveTaskListId(ref, draft.listId);
  final resolvedArgs = buildTaskArgs(draft.copyWith(listId: listId));
  await repo.createTask(
    title: resolvedArgs.title,
    listId: resolvedArgs.listId,
    notes: resolvedArgs.notes,
    priority: resolvedArgs.priority,
    dueDate: resolvedArgs.dueDate,
    plannedDate: resolvedArgs.plannedDate,
    plannedStart: resolvedArgs.plannedStart,
    plannedEnd: resolvedArgs.plannedEnd,
    dueTime: resolvedArgs.dueTime,
    durationMin: resolvedArgs.durationMin,
    rrule: resolvedArgs.rrule,
    parentId: resolvedArgs.parentId,
    pinned: resolvedArgs.pinned,
    tags: resolvedArgs.tags,
    alarmPreset: resolvedArgs.alarmPreset,
    reminders: resolvedArgs.reminders,
  );
}

Future<void> createHabitFromDraft(Ref ref, HabitDraft draft) async {
  final sectionId = await _resolveSectionId(ref, draft.sectionId);
  final args = buildHabitArgs(draft.copyWith(sectionId: sectionId));
  final repo = ref.read(habitRepositoryProvider);
  await repo.createHabit(
    name: args.name,
    sectionId: args.sectionId,
    frequency: args.frequency,
    weekdaysMask: args.weekdaysMask,
    weeklyTarget: args.weeklyTarget,
    intervalDays: args.intervalDays,
    goalType: args.goalType,
    goalAmount: args.goalAmount,
    unit: args.unit,
    increment: args.increment,
    goalDurationDays: args.goalDurationDays,
    startDate: args.startDate,
    reminderTime: args.reminderTime,
    alarmPreset: args.alarmPreset,
  );
}

Future<void> createNoteFromDraft(Ref ref, NoteDraft draft) async {
  final folderId = await _resolveFolderId(ref, draft.folderId);
  final args = buildNoteArgs(draft.copyWith(folderId: folderId));
  final repo = ref.read(noteRepositoryProvider);
  final noteId = await repo.createNote(
    title: args.title,
    body: args.body,
    folderId: args.folderId,
    linkedEventId: args.linkedEventId,
  );
  if (args.pinned) await repo.setPinned(noteId, true);
}

Future<void> createCountdownFromDraft(Ref ref, CountdownDraft draft) async {
  final args = buildCountdownArgs(draft);
  final repo = ref.read(countdownRepositoryProvider);
  await repo.createCountdown(
    title: args.title,
    targetDate: args.targetDate,
    yearlyRepeat: args.yearlyRepeat,
    showAge: args.showAge,
    notes: args.notes,
    alertOffsetDays: args.alertOffsetDays,
    alertTimeMin: args.alertTimeMin,
    alarmPreset: args.alarmPreset,
    linkedType: args.linkedType,
    linkedId: args.linkedId,
  );
}

Future<String?> _resolveTaskListId(Ref ref, String? idOrName) async {
  if (idOrName == null || idOrName.trim().isEmpty) return null;
  final value = idOrName.trim();
  final lists = await ref.read(taskListsProvider.future);
  for (final list in lists) {
    if (list.deletedAt == null && list.id == value) return list.id;
  }
  for (final list in lists) {
    if (list.deletedAt == null &&
        list.name.toLowerCase() == value.toLowerCase()) {
      return list.id;
    }
  }
  return ref.read(taskRepositoryProvider).createList(value);
}

Future<String?> _resolveSectionId(Ref ref, String? idOrName) async {
  if (idOrName == null || idOrName.trim().isEmpty) return null;
  final value = idOrName.trim();
  final sections = await ref.read(habitSectionsProvider.future);
  for (final section in sections) {
    if (section.id == value) return section.id;
  }
  for (final section in sections) {
    if (section.name.toLowerCase() == value.toLowerCase()) return section.id;
  }
  return ref.read(habitRepositoryProvider).createSection(value);
}

Future<String?> _resolveFolderId(Ref ref, String? idOrName) async {
  if (idOrName == null || idOrName.trim().isEmpty) return null;
  final value = idOrName.trim();
  final folders = await ref.read(noteRepositoryProvider).allFolders();
  for (final folder in folders) {
    if (folder.deletedAt == null && folder.id == value) return folder.id;
  }
  for (final folder in folders) {
    if (folder.deletedAt == null &&
        folder.name.toLowerCase() == value.toLowerCase()) {
      return folder.id;
    }
  }
  return ref.read(noteRepositoryProvider).createFolder(value);
}

String? _trimmedOrNull(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _localIso(DateTime local) =>
    '${formatYmd(local)}T${formatHhmm(local.hour, local.minute)}';

List<String> _sanitizeGuests(List<String> guests) {
  final out = <String>[];
  for (final guest in guests) {
    final value = guest.trim();
    if (value.isNotEmpty && !out.contains(value)) out.add(value);
  }
  return out;
}

List<String> _sanitizeTags(List<String> tags) {
  final out = <String>[];
  for (final tag in tags) {
    final value = tag.replaceAll('#', '').trim();
    if (value.isNotEmpty && !out.contains(value)) out.add(value);
  }
  return out;
}

T? _firstWhere<T>(Iterable<T> items, bool Function(T) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}

bool _isValidRrule(String value) {
  final body = value.trim().toUpperCase().startsWith('RRULE:')
      ? value.trim().substring(6)
      : value.trim();
  final freqPart = body
      .split(';')
      .where((p) => p.toUpperCase().startsWith('FREQ='))
      .firstOrNull;
  if (freqPart == null) return false;
  final freq = freqPart.split('=').last.toUpperCase();
  if (!const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(freq)) {
    return false;
  }
  try {
    RecurrenceRule.parse(value);
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> _saveEventCategories(
  AppDatabase db,
  String eventId,
  List<String> names,
) async {
  final existing = await (db.select(
    db.events,
  )..where((e) => e.id.equals(eventId))).getSingleOrNull();
  if (existing == null) return;
  final ext = <String, dynamic>{};
  if (existing.extendedPropertiesJson != null) {
    try {
      final decoded = jsonDecode(existing.extendedPropertiesJson!);
      if (decoded is Map) ext.addAll(Map<String, dynamic>.from(decoded));
    } catch (_) {}
  }
  final ms = ext['ms'] is Map
      ? Map<String, dynamic>.from(ext['ms'] as Map)
      : <String, dynamic>{};
  if (names.isEmpty) {
    ms.remove('categories');
  } else {
    ms['categories'] = names;
  }
  if (ms.isEmpty) {
    ext.remove('ms');
  } else {
    ext['ms'] = ms;
  }
  await (db.update(db.events)..where((e) => e.id.equals(eventId))).write(
    EventsCompanion(extendedPropertiesJson: Value(jsonEncode(ext))),
  );
}
