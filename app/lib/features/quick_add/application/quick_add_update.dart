import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';

import '../../../data/repositories/event_repository.dart';
import '../../../data/repositories/note_repository.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../countdowns/application/countdowns_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../notes/application/notes_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import '../../../domain/recurrence/recurrence_rule.dart';
import 'quick_add_create.dart';
import 'quick_add_draft.dart';

Future<void> updateTaskFromDraft(Ref ref, String id, TaskDraft draft) async {
  // Validation.
  if (draft.plannedStartMinute != null && draft.plannedEndMinute != null) {
    final s = draft.plannedStartMinute!;
    final e = draft.plannedEndMinute!;
    if (e <= s) {
      throw Exception('Planned end must be after start.');
    }
  }
  if (draft.rrule != null &&
      draft.rrule!.trim().isNotEmpty &&
      !_isValidRrule(draft.rrule!)) {
    throw Exception('Invalid recurrence rule.');
  }
  final listId = await _resolveTaskListId(ref, draft.listId);
  final args = buildTaskArgs(draft.copyWith(listId: listId));
  final repo = ref.read(taskRepositoryProvider);
  final existing = await repo.getTask(id);
  if (existing != null && existing.listId != listId) {
    await repo.moveTasks([id], listId);
  }
  await repo.updateTask(
    id,
    title: args.title,
    notes: args.notes,
    priority: args.priority,
    dueDate: () => args.dueDate,
    plannedDate: () => args.plannedDate,
    plannedStart: () => args.plannedStart,
    plannedEnd: () => args.plannedEnd,
    dueTime: () => args.dueTime,
    durationMin: () => args.durationMin,
    rrule: () => args.rrule,
    pinned: args.pinned,
    alarmPreset: () => args.alarmPreset,
    reminders: () => args.reminders,
  );
  if (args.tags.isNotEmpty) {
    await repo.setTaskTags(id, args.tags);
  }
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

Future<void> updateEventFromDraft(
  Ref ref,
  String id,
  EventDraft draft, {
  int? occurrenceStartMs,
  EditScope scope = EditScope.all,
}) async {
  final db = ref.read(appDatabaseProvider);
  final repo = ref.read(eventRepositoryProvider);
  final noteRepo = ref.read(noteRepositoryProvider);
  final event = await repo.getEvent(id);
  if (event == null) return;
  if (await repo.isEventReadOnly(event)) {
    throw const EventReadOnlyException();
  }
  final calendarId = draft.calendarId ?? event.calendarId;
  final args = buildEventArgs(draft, calendarId: calendarId);
  final isException = event.recurringMasterId != null;
  final master = isException
      ? await repo.getEvent(event.recurringMasterId!)
      : event;
  final seriesId = master?.id ?? event.id;
  // Exception rows carry no rule of their own; non-single scopes must keep
  // the master's rule rather than write the exception's empty draft rule.
  final effectiveRrule = isException ? master?.rrule : draft.rrule;
  final originalStart = event.originalStart != null
      ? DateTime.fromMillisecondsSinceEpoch(event.originalStart!, isUtc: true)
      : occurrenceStartMs != null
      ? DateTime.fromMillisecondsSinceEpoch(occurrenceStartMs, isUtc: true)
      : (event.startUtc != null
            ? DateTime.fromMillisecondsSinceEpoch(event.startUtc!, isUtc: true)
            : DateTime.now());
  if (!draft.isAllDay && args.startUtc != null && args.endUtc != null) {
    final overlaps = await repo.overlappingEvents(
      calendarId: calendarId,
      startUtc: args.startUtc!,
      endUtc: args.endUtc!,
      excludeId: seriesId,
    );
    final filtered = overlaps.where((e) => e.id != event.id).toList();
    if (filtered.isNotEmpty) {
      throw EventConflictException(filtered.length);
    }
  }
  final datesChanged = event.isAllDay
      ? args.startDate != event.startDate || args.endDate != event.endDate
      : args.startUtc?.millisecondsSinceEpoch != event.startUtc ||
            args.endUtc?.millisecondsSinceEpoch != event.endUtc;
  // Single edits create/patch an exception and following edits create a new
  // branch; their side effects must follow that row, never the old series.
  final affectedId = await repo.editOccurrence(
    seriesId,
    originalStart,
    scope: scope,
    title: args.title,
    startUtc: args.startUtc,
    endUtc: args.endUtc,
    startDate: args.startDate,
    endDate: args.endDate,
    location: args.location,
    notes: () => NoteRepository.cappedEventNotes(draft.description),
    colorId: args.colorId,
    tzId: args.tzId,
    createMeet: args.createMeet,
    rrule: scope == EditScope.single ? null : () => effectiveRrule,
    resetExceptions: scope == EditScope.all && datesChanged,
    reminders: () => args.reminders,
    alarmPreset: () => args.alarmPreset,
    syncLinkedDate: datesChanged,
  );
  if (calendarId != event.calendarId) {
    await repo.moveEventToCalendar(seriesId, calendarId);
  }
  final sideEffectId = scope == EditScope.all ? seriesId : affectedId;
  await noteRepo.ensureDescriptionNote(
    sideEffectId,
    draft.description.trim(),
    mirrorEventNotes: false,
  );
  if (args.guests.isNotEmpty) {
    await repo.setAttendees(sideEffectId, args.guests);
  }
  await _saveEventCategories(db, sideEffectId, draft.categories);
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
  final current = _eventCategoriesOf(existing);
  if (current.length == names.length) {
    var unchanged = true;
    for (var i = 0; i < names.length; i++) {
      if (current[i] != names[i]) {
        unchanged = false;
        break;
      }
    }
    if (unchanged) return;
  }
  final ext = <String, dynamic>{};
  if (existing.extendedPropertiesJson != null) {
    try {
      final decoded = jsonDecode(existing.extendedPropertiesJson!);
      if (decoded is Map) {
        ext.addAll(Map<String, dynamic>.from(decoded));
      }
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

List<String> _eventCategoriesOf(dynamic event) {
  final raw = event.extendedPropertiesJson as String?;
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

Future<void> updateHabitFromDraft(Ref ref, String id, HabitDraft draft) async {
  final sectionId = await _resolveSectionId(ref, draft.sectionId);
  final args = buildHabitArgs(draft.copyWith(sectionId: sectionId));
  final repo = ref.read(habitRepositoryProvider);
  await repo.updateHabit(
    id,
    name: args.name,
    sectionId: () => args.sectionId,
    frequency: args.frequency,
    weekdaysMask: args.weekdaysMask,
    weeklyTarget: () => args.weeklyTarget,
    intervalDays: () => args.intervalDays,
    goalType: () => args.goalType,
    goalAmount: () => args.goalAmount,
    unit: () => args.unit,
    increment: () => args.increment,
    goalDurationDays: () => args.goalDurationDays,
    startDate: args.startDate,
    reminderTime: () => args.reminderTime,
    alarmPreset: () => args.alarmPreset,
  );
}

Future<void> updateNoteFromDraft(Ref ref, String id, NoteDraft draft) async {
  final folderId = await _resolveFolderId(ref, draft.folderId);
  final args = buildNoteArgs(draft.copyWith(folderId: folderId));
  final repo = ref.read(noteRepositoryProvider);
  await repo.updateNote(
    id,
    title: args.title,
    body: () => args.body,
    folderId: () => args.folderId,
  );
  await repo.setPinned(id, args.pinned);
}

Future<void> updateCountdownFromDraft(
  Ref ref,
  String id,
  CountdownDraft draft,
) async {
  final args = buildCountdownArgs(draft);
  final repo = ref.read(countdownRepositoryProvider);
  await repo.updateCountdown(
    id,
    title: args.title,
    targetDate: () => args.targetDate,
    yearlyRepeat: args.yearlyRepeat,
    showAge: args.showAge,
    notes: () => args.notes,
    alertOffsetDays: () => args.alertOffsetDays,
    alertTimeMin: () => args.alertTimeMin,
    alarmPreset: () => args.alarmPreset,
    linkedType: () => args.linkedType,
    linkedId: () => args.linkedId,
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

class EventReadOnlyException implements Exception {
  const EventReadOnlyException();
}

class EventConflictException implements Exception {
  const EventConflictException(this.count);
  final int count;
}
