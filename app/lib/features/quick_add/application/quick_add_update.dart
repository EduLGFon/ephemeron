import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/event_repository.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../countdowns/application/countdowns_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../notes/application/notes_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import 'quick_add_create.dart';
import 'quick_add_draft.dart';

Future<void> updateTaskFromDraft(Ref ref, String id, TaskDraft draft) async {
  final listId = await _resolveTaskListId(ref, draft.listId);
  final args = buildTaskArgs(draft.copyWith(listId: listId));
  final repo = ref.read(taskRepositoryProvider);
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
    listId: args.listId,
    pinned: args.pinned,
    alarmPreset: () => args.alarmPreset,
    reminders: () => args.reminders,
  );
  await repo.setTaskTags(id, args.tags);
}

Future<void> updateEventFromDraft(
  Ref ref,
  String id,
  EventDraft draft, {
  int? occurrenceStartMs,
}) async {
  final repo = ref.read(eventRepositoryProvider);
  final event = await repo.getEvent(id);
  if (event == null) return;
  final calendarId = draft.calendarId ?? event.calendarId;
  final args = buildEventArgs(draft, calendarId: calendarId);
  final originalStart = occurrenceStartMs != null
      ? DateTime.fromMillisecondsSinceEpoch(occurrenceStartMs, isUtc: true)
      : (event.startUtc != null
            ? DateTime.fromMillisecondsSinceEpoch(event.startUtc!, isUtc: true)
            : DateTime.now());
  await repo.editOccurrence(
    id,
    originalStart,
    scope: EditScope.all,
    title: args.title,
    startUtc: args.startUtc,
    endUtc: args.endUtc,
    startDate: args.startDate,
    endDate: args.endDate,
    location: args.location,
    notes: () => args.notes,
    colorId: args.colorId,
    tzId: args.tzId,
    createMeet: args.createMeet,
    rrule: () => args.rrule,
    reminders: () => args.reminders,
    alarmPreset: () => args.alarmPreset,
  );
  if (args.guests.isNotEmpty) await repo.setAttendees(id, args.guests);
  if (calendarId != event.calendarId) {
    await repo.moveEventToCalendar(id, calendarId);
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
  final folders = await ref.read(foldersProvider(null).future);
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
