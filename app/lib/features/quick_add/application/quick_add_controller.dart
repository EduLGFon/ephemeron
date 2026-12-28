// Riverpod state controller for the FAB quick-add pill.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/picker_memory.dart';
import '../../../domain/alarms/alarm_preset.dart';
import '../../../domain/sources/source_move.dart';
import '../../sync/application/pending_operations.dart';
import '../domain/quick_add_parser.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../../data/drift/app_database.dart' show Event;
import '../../../data/repositories/event_repository.dart' show EditScope;
import '../../countdowns/application/countdowns_providers.dart';
import '../../habits/application/habits_providers.dart';
import '../../notes/application/notes_providers.dart';
import '../../tasks/application/tasks_providers.dart';
import 'quick_add_create.dart';
import 'quick_add_draft.dart';
import 'quick_add_update.dart';
import 'quick_add_mappers.dart';
import 'quick_add_state.dart';
import 'quick_create_request.dart';

/// Clock injected by the shell so tests can make defaults deterministic.
final quickAddClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Parser locale. The shell may override this from settings later.
final quickAddLocaleProvider = Provider<String>((ref) => 'en');

final quickAddControllerProvider =
    NotifierProvider<QuickAddController, QuickAddState>(QuickAddController.new);

class NoteSaveSnapshot {
  const NoteSaveSnapshot({
    required this.noteId,
    required this.title,
    required this.body,
    required this.folderId,
    required this.pinned,
    required this.revision,
  });

  final String noteId;
  final String title;
  final String body;
  final String? folderId;
  final bool pinned;
  final int revision;
}

class QuickAddController extends Notifier<QuickAddState> {
  int _openGeneration = 0;
  int _noteSaveRevision = 0;
  final Map<String, NoteSaveSnapshot> _stagedNoteSaves = {};
  final Map<String, NoteSaveSnapshot> _failedNoteSaves = {};
  final Map<String, Object> _noteSaveErrors = {};
  final Map<String, Future<void>> _noteSaveChains = {};

  @override
  QuickAddState build() {
    final now = _now();
    return QuickAddState(
      kind: QuickAddKind.task,
      draft: TaskDraft.defaults(now),
    );
  }

  void enterEditMode() {
    if (state.entityId == null) return;
    state = state.copyWith(
      mode: QuickCreateMode.edit,
      isEdit: true,
      preferEdit: true,
    );
  }

  QuickAddKind get kind => state.kind;

  bool get canSubmit {
    if (!state.entityReady) return false;
    final draft = state.draft;
    final title = draft.title.trim();
    if (title.isNotEmpty) return true;
    // The draft can lag behind a kind switch while an entity loads; never
    // assume the draft type from the kind.
    return state.kind == QuickAddKind.note &&
        draft is NoteDraft &&
        draft.body.trim().isNotEmpty;
  }

  DateTime _now() => ref.read(quickAddClockProvider)();

  FabParser _parser() => FabParser(locale: ref.read(quickAddLocaleProvider));

  /// Opens the sheet. When [request] carries an entity id, loads that entity
  /// into the matching draft (edit mode). Otherwise applies any initial fields.
  Future<void> open([QuickCreateRequest? request]) async {
    final generation = ++_openGeneration;
    // Switching/closing never strands staged note edits: flush them under
    // their captured note id before any state change.
    if (_stagedNoteSaves.isNotEmpty) {
      unawaited(flushNoteSaves().catchError((_) {}));
    }
    final kind = request?.kind ?? state.kind;
    final loadingEntity = request?.entityId != null;
    final sameLoaded =
        loadingEntity &&
        request!.entityId == state.entityId &&
        state.loadedEntityId == request.entityId &&
        kind == state.kind;
    // Never carry a draft across a kind change or into a different entity:
    // the draft type must always match the kind, and entity B must never
    // briefly show/submit entity A's draft while loading.
    final keepDraft =
        (request == null || (loadingEntity && sameLoaded)) &&
        kind == state.kind;
    final resetDraft = keepDraft
        ? state.draft
        : QuickAddDraft.defaults(kind, _now());
    // entityId means edit unless the caller explicitly asked for detail.
    // QuickCreateRequest.mode defaults to create even when omitted.
    final mode =
        request?.entityId != null && request!.mode == QuickCreateMode.create
        ? QuickCreateMode.edit
        : request?.mode ?? QuickCreateMode.create;
    state = state.copyWith(
      kind: kind,
      draft: resetDraft,
      maximized: false,
      error: null,
      entityId: request?.entityId,
      loadedEntityId: loadingEntity
          ? (sameLoaded ? state.loadedEntityId : null)
          : null,
      loadError: null,
      occurrenceStartMs: request?.occurrenceStartMs,
      mode: mode,
      isEdit: mode == QuickCreateMode.edit,
      preferEdit: false,
      scope: request?.scope,
      plainTitle: keepDraft ? state.plainTitle : (request?.initialTitle ?? ''),
      tokens: keepDraft ? state.tokens : const <ParsedToken>[],
      userSet: keepDraft ? state.userSet : const <FabField>{},
    );
    if (request?.entityId != null) {
      final ok = await _loadEntity(
        kind,
        request!.entityId!,
        occurrenceStartMs: request.occurrenceStartMs,
        generation: generation,
        expectedEntityId: request.entityId!,
      );
      if (!ok || generation != _openGeneration) return;
      final restored = request.restoredDraft;
      if (restored is Map &&
          kind == QuickAddKind.task &&
          state.draft is TaskDraft) {
        var draft = _taskDraftFromLegacy(state.draft as TaskDraft, restored);
        if (request.parentId != null) {
          draft = draft.copyWith(parentId: request.parentId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map &&
          kind == QuickAddKind.event &&
          state.draft is EventDraft) {
        var draft = _eventDraftFromLegacy(state.draft as EventDraft, restored);
        if (request.containerId != null) {
          draft = draft.copyWith(calendarId: request.containerId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map &&
          kind == QuickAddKind.habit &&
          state.draft is HabitDraft) {
        var draft = _habitDraftFromLegacy(state.draft as HabitDraft, restored);
        if (request.containerId != null) {
          draft = draft.copyWith(sectionId: request.containerId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map &&
          kind == QuickAddKind.countdown &&
          state.draft is CountdownDraft) {
        var draft = _countdownDraftFromLegacy(
          state.draft as CountdownDraft,
          restored,
        );
        // Existing links win over caller hints.
        state = state.copyWith(draft: draft);
      }
      return;
    }
    if (request != null) {
      try {
        _applyInitial(request);
      } on RestoredDraftUnsupported {
        state = state.copyWith(
          error: 'unsupported_restored_draft',
          busy: false,
          plainTitle: '',
        );
        return;
      }
    }
  }

  Future<bool> _loadEntity(
    QuickAddKind kind,
    String id, {
    int? occurrenceStartMs,
    required int generation,
    required String expectedEntityId,
  }) async {
    bool stale() =>
        generation != _openGeneration ||
        state.entityId != expectedEntityId ||
        state.kind != kind;
    try {
      QuickAddDraft? draft;
      String? title;
      switch (kind) {
        case QuickAddKind.task:
          final task = await ref.read(taskRepositoryProvider).getTask(id);
          if (stale()) return false;
          if (task == null) {
            state = state.copyWith(loadError: 'not_found');
            return false;
          }
          final tags = await ref.read(taskRepositoryProvider).taskTagNames(id);
          if (stale()) return false;
          draft = taskToDraft(task, tags: tags);
          title = task.title;
          break;
        case QuickAddKind.event:
          final event = await ref.read(eventRepositoryProvider).getEvent(id);
          if (stale()) return false;
          if (event == null) {
            state = state.copyWith(loadError: 'not_found');
            return false;
          }
          draft = _eventDraftForOccurrence(event, occurrenceStartMs);
          title = event.title;
          break;
        case QuickAddKind.habit:
          final habit = await ref.read(habitRepositoryProvider).habitById(id);
          if (stale()) return false;
          if (habit == null) {
            state = state.copyWith(loadError: 'not_found');
            return false;
          }
          draft = habitToDraft(habit);
          title = habit.name;
          break;
        case QuickAddKind.countdown:
          final c = await ref
              .read(countdownRepositoryProvider)
              .getCountdown(id);
          if (stale()) return false;
          if (c == null) {
            state = state.copyWith(loadError: 'not_found');
            return false;
          }
          draft = countdownToDraft(c);
          title = c.title;
          break;
        case QuickAddKind.note:
          final note = await ref.read(noteRepositoryProvider).getNote(id);
          if (stale()) return false;
          if (note == null) {
            state = state.copyWith(loadError: 'not_found');
            return false;
          }
          draft = noteToDraft(note);
          title = note.title;
          break;
      }
      if (stale()) return false;
      state = state.copyWith(
        draft: draft,
        plainTitle: title,
        loadedEntityId: id,
        loadError: null,
      );
      return true;
    } catch (_) {
      if (!stale()) {
        state = state.copyWith(loadError: 'load_failed');
      }
      return false;
    }
  }

  /// Captures an immutable draft snapshot for debounced note autosave.
  void stageNoteSave(String noteId, NoteDraft draft) {
    _stagedNoteSaves[noteId] = NoteSaveSnapshot(
      noteId: noteId,
      title: draft.title,
      body: draft.body,
      folderId: draft.folderId,
      pinned: draft.pinned,
      revision: ++_noteSaveRevision,
    );
  }

  Future<void> _writeNoteSnapshot(NoteSaveSnapshot snapshot) async {
    final repo = ref.read(noteRepositoryProvider);
    await repo.updateNote(
      snapshot.noteId,
      title: snapshot.title,
      body: () => snapshot.body,
      folderId: () => snapshot.folderId,
    );
    await repo.setPinned(snapshot.noteId, snapshot.pinned);
    final failed = _failedNoteSaves[snapshot.noteId];
    if (failed != null && failed.revision <= snapshot.revision) {
      _failedNoteSaves.remove(snapshot.noteId);
    }
    _noteSaveErrors.remove(snapshot.noteId);
  }

  Future<void> _enqueueNoteSnapshot(NoteSaveSnapshot snapshot) {
    final previous = _noteSaveChains[snapshot.noteId] ?? Future<void>.value();
    final task = previous.then((_) => _writeNoteSnapshot(snapshot));
    final guarded = task.catchError((Object error, StackTrace stack) {
      final failed = _failedNoteSaves[snapshot.noteId];
      if (failed == null || failed.revision <= snapshot.revision) {
        _failedNoteSaves[snapshot.noteId] = snapshot;
      }
      _noteSaveErrors[snapshot.noteId] = error;
      throw error;
    });
    _noteSaveChains[snapshot.noteId] = guarded.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return guarded;
  }

  /// Serializes queued snapshots by note id and waits for all prior writes.
  /// Errors remain recorded per note so the UI can show retry/failed.
  Future<void> flushNoteSaves({String? noteId}) async {
    final staged = noteId == null
        ? _stagedNoteSaves.values.toList()
        : [if (_stagedNoteSaves[noteId] != null) _stagedNoteSaves[noteId]!];
    for (final snapshot in staged) {
      _stagedNoteSaves.remove(snapshot.noteId);
      await _enqueueNoteSnapshot(snapshot).catchError((_) {});
    }
    // Retry previously failed snapshots unless a newer staged snapshot will
    // supersede them.
    final failed = noteId == null
        ? _failedNoteSaves.values.toList()
        : [if (_failedNoteSaves[noteId] != null) _failedNoteSaves[noteId]!];
    for (final snapshot in failed) {
      final stagedForNote = _stagedNoteSaves[snapshot.noteId];
      if (stagedForNote != null && stagedForNote.revision > snapshot.revision) {
        continue;
      }
      _failedNoteSaves.remove(snapshot.noteId);
      await _enqueueNoteSnapshot(snapshot).catchError((_) {});
    }
    final chains = noteId == null
        ? _noteSaveChains.values.toList()
        : [if (_noteSaveChains[noteId] != null) _noteSaveChains[noteId]!];
    await Future.wait(chains);
    if (noteId != null && _noteSaveErrors[noteId] != null) {
      throw _noteSaveErrors[noteId]!;
    }
    if (noteId == null && _noteSaveErrors.isNotEmpty) {
      throw _noteSaveErrors.values.first;
    }
  }

  Future<void> flushPendingNoteSaves() => flushNoteSaves();

  TaskDraft _taskDraftFromLegacy(TaskDraft base, Object restored) {
    final d = restored is Map ? restored : const <String, dynamic>{};
    String? str(String key) => d[key] as String?;
    int? integer(String key) {
      final v = d[key];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    DateTime? parseDate(String key) {
      final v = d[key];
      if (v is DateTime) return v;
      if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
      return null;
    }

    int? parseTime(String key) {
      final v = d[key];
      if (v is num) return v.toInt();
      if (v is String && v.contains(':')) {
        final parts = v.split(':');
        if (parts.length == 2) {
          final h = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          if (h != null && m != null) return h * 60 + m;
        }
      }
      if (v is String) return int.tryParse(v);
      return null;
    }

    List<String> tags() {
      final v = d['tags'];
      if (v is List) {
        return v.map((e) => e.toString()).toList();
      }
      if (v is String) {
        return v
            .split(RegExp(r'[\s,]+'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      return base.tags;
    }

    List<int> reminders() {
      final v = d['reminders'];
      if (v is List) {
        final out = v.whereType<num>().map((e) => e.toInt()).toList();
        if (out.isNotEmpty) return out;
      }
      return base.reminderMinutes;
    }

    AlarmPreset alarmPreset() {
      final v = d['alarmPreset'];
      if (v is String) {
        return AlarmPreset.tryParse(v) ?? base.alarmPreset;
      }
      return base.alarmPreset;
    }

    return base.copyWith(
      title: str('title') ?? base.title,
      notes: str('notes') ?? base.notes,
      tags: tags(),
      parentId: d.containsKey('parentId') ? str('parentId') : base.parentId,
      listId: d.containsKey('listId') ? str('listId') : base.listId,
      priority: integer('priority') ?? base.priority,
      dueDate: d.containsKey('dueDate') ? parseDate('dueDate') : base.dueDate,
      plannedDate: d.containsKey('plannedDate')
          ? parseDate('plannedDate')
          : base.plannedDate,
      plannedStartMinute: d.containsKey('plannedStart')
          ? parseTime('plannedStart')
          : base.plannedStartMinute,
      plannedEndMinute: d.containsKey('plannedEnd')
          ? parseTime('plannedEnd')
          : base.plannedEndMinute,
      rrule: d.containsKey('rrule') ? str('rrule') : base.rrule,
      dueTimeMinute: d.containsKey('dueTime')
          ? parseTime('dueTime')
          : base.dueTimeMinute,
      pinned: d.containsKey('pinned')
          ? (d['pinned'] as bool? ?? base.pinned)
          : base.pinned,
      alarmPreset: alarmPreset(),
      reminderMinutes: reminders(),
    );
  }

  /// Draft for an event edit, shifted to the tapped occurrence instance.
  ///
  /// Mirrors the deleted old editor (`event_editor_state.dart`): editing an
  /// occurrence of a series loads the master's fields but the occurrence's
  /// time, so conflict checks and saves target the tapped instance.
  /// Exception rows already carry their own time and are left alone.
  EventDraft _eventDraftForOccurrence(Event event, int? occurrenceStartMs) {
    final draft = eventToDraft(event);
    final occMs = occurrenceStartMs;
    final isSeriesMaster =
        event.recurringMasterId == null && (event.rrule?.isNotEmpty ?? false);
    if (occMs == null || !isSeriesMaster) return draft;
    final occLocal = DateTime.fromMillisecondsSinceEpoch(
      occMs,
      isUtc: true,
    ).toLocal();
    if (draft.isAllDay) {
      final base = dateOnly(draft.date);
      final target = DateTime(occLocal.year, occLocal.month, occLocal.day);
      final shift = DateTime.utc(
        target.year,
        target.month,
        target.day,
      ).difference(DateTime.utc(base.year, base.month, base.day)).inDays;
      if (shift == 0) return draft;
      return draft.copyWith(date: addCalendarDays(base, shift));
    }
    return draft.copyWith(
      date: dateOnly(occLocal),
      startMinute: occLocal.hour * 60 + occLocal.minute,
    );
  }

  /// Legacy event draft keys, read from `event_editor_state.dart` before
  /// its deletion: title, location, notes, attendees, categories, calendarId,
  /// allDay, colorId, tzId, addMeet, reminders, alarmPreset, startMs/endMs
  /// and rrule. A stored `startMs`/`endMs` pair sets the local date, start
  /// minute and duration, matching the old editor's timed/all-day restore.
  EventDraft _eventDraftFromLegacy(EventDraft base, Object restored) {
    final d = restored is Map ? restored : const <String, dynamic>{};
    String? str(String key) {
      final v = d[key];
      if (v is String && v.isNotEmpty) return v;
      return null;
    }

    List<String> guests() {
      final v = d['attendees'];
      if (v is String) {
        return v
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      if (v is List) {
        return v
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      return base.guests;
    }

    List<String> categories() {
      final v = d['categories'];
      if (v is String) {
        return v
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      if (v is List) {
        return v
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      return base.categories;
    }

    List<int> reminders() {
      final v = d['reminders'];
      if (v is List) {
        final out = v.whereType<num>().map((e) => e.toInt()).toList();
        if (out.isNotEmpty) return out;
      }
      return base.reminderMinutes;
    }

    AlarmPreset alarmPreset() {
      final v = d['alarmPreset'];
      if (v is String) {
        return AlarmPreset.tryParse(v) ?? base.alarmPreset;
      }
      return base.alarmPreset;
    }

    DateTime? start() {
      final v = d['startMs'];
      if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
      return null;
    }

    DateTime? end() {
      final v = d['endMs'];
      if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
      return null;
    }

    final startDt = start();
    final endDt = end();
    return base.copyWith(
      title: str('title') ?? base.title,
      description: str('notes') ?? base.description,
      location: str('location') ?? base.location,
      guests: guests(),
      categories: categories(),
      calendarId: d.containsKey('calendarId')
          ? str('calendarId')
          : base.calendarId,
      isAllDay: d.containsKey('allDay')
          ? (d['allDay'] as bool? ?? base.isAllDay)
          : base.isAllDay,
      date: startDt == null ? base.date : dateOnly(startDt),
      startMinute: startDt == null
          ? base.startMinute
          : startDt.hour * 60 + startDt.minute,
      endDate: endDt == null ? null : dateOnly(endDt),
      endMinute: endDt == null ? null : endDt.hour * 60 + endDt.minute,
      rrule: d.containsKey('rrule') ? str('rrule') : base.rrule,
      timezone: d.containsKey('tzId') ? str('tzId') : base.timezone,
      colorId: d.containsKey('colorId') ? str('colorId') : base.colorId,
      createMeet: d.containsKey('addMeet')
          ? (d['addMeet'] as bool? ?? base.createMeet)
          : base.createMeet,
      reminderMinutes: reminders(),
      alarmPreset: alarmPreset(),
    );
  }

  HabitDraft _habitDraftFromLegacy(HabitDraft base, Object restored) {
    final d = restored is Map ? restored : const <String, dynamic>{};
    String? str(String key) {
      final v = d[key];
      if (v is String) return v;
      return null;
    }

    int? integer(String key) {
      final v = d[key];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    double? decimal(String key) {
      final v = d[key];
      if (v is num) return v.toDouble();
      if (v is String) {
        final trimmed = v.trim();
        if (trimmed.isEmpty) return null;
        return double.tryParse(trimmed);
      }
      return null;
    }

    DateTime? parseDate(String key) {
      final v = d[key];
      if (v is DateTime) return v;
      if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
      return null;
    }

    int? parseTime(String key) {
      final v = d[key];
      if (v is num) return v.toInt();
      if (v is String) {
        if (v.contains(':')) {
          final parts = v.split(':');
          if (parts.length == 2) {
            final h = int.tryParse(parts[0]);
            final m = int.tryParse(parts[1]);
            if (h != null && m != null) return h * 60 + m;
          }
        }
        return int.tryParse(v);
      }
      return null;
    }

    AlarmPreset alarmPreset() {
      final v = d['alarmPreset'];
      if (v is String) {
        return AlarmPreset.tryParse(v) ?? base.alarmPreset;
      }
      return base.alarmPreset;
    }

    return base.copyWith(
      name: str('name') ?? base.name,
      sectionId: d.containsKey('sectionId') ? str('sectionId') : base.sectionId,
      frequency: str('frequency') ?? base.frequency,
      weekdaysMask: d.containsKey('weekdaysMask')
          ? (integer('weekdaysMask') ?? base.weekdaysMask)
          : base.weekdaysMask,
      weeklyTarget: d.containsKey('weeklyTarget')
          ? integer('weeklyTarget')
          : base.weeklyTarget,
      intervalDays: d.containsKey('intervalDays')
          ? integer('intervalDays')
          : base.intervalDays,
      goalAmount: d.containsKey('amount') ? decimal('amount') : base.goalAmount,
      unit: d.containsKey('unit') ? str('unit') : base.unit,
      increment: d.containsKey('step') ? decimal('step') : base.increment,
      startDate: d.containsKey('startDate')
          ? (parseDate('startDate') ?? base.startDate)
          : base.startDate,
      reminderMinute: d.containsKey('reminderTime')
          ? parseTime('reminderTime')
          : base.reminderMinute,
      alarmPreset: d.containsKey('alarmPreset')
          ? alarmPreset()
          : base.alarmPreset,
    );
  }

  CountdownDraft _countdownDraftFromLegacy(
    CountdownDraft base,
    Object restored,
  ) {
    final d = restored is Map ? restored : const <String, dynamic>{};
    String? str(String key) {
      final v = d[key];
      if (v is String) return v;
      return null;
    }

    int? integer(String key) {
      final v = d[key];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    bool? boolean(String key) {
      final v = d[key];
      if (v is bool) return v;
      if (v is String) {
        if (v.toLowerCase() == 'true') return true;
        if (v.toLowerCase() == 'false') return false;
      }
      return null;
    }

    DateTime? parseDate(String key) {
      final v = d[key];
      if (v is DateTime) return v;
      if (v is String && v.isNotEmpty) {
        // dateKey YYYY-MM-DD string
        return DateTime.tryParse(v);
      }
      return null;
    }

    AlarmPreset alarmPreset() {
      final v = d['alarmPreset'];
      if (v is String) {
        return AlarmPreset.tryParse(v) ?? base.alarmPreset;
      }
      return base.alarmPreset;
    }

    final hasDate = d.containsKey('date');
    final hasAlertHour = d.containsKey('alertHour');
    final hasAlertMinute = d.containsKey('alertMinute');
    int alertTimeMinute = base.alertTimeMinute;
    if (hasAlertHour || hasAlertMinute) {
      final h = hasAlertHour
          ? (integer('alertHour') ?? base.alertTimeMinute ~/ 60)
          : base.alertTimeMinute ~/ 60;
      final m = hasAlertMinute
          ? (integer('alertMinute') ?? base.alertTimeMinute % 60)
          : base.alertTimeMinute % 60;
      alertTimeMinute = h * 60 + m;
    }

    return base.copyWith(
      title: str('title') ?? base.title,
      notes: str('notes') ?? base.notes,
      targetDate: hasDate
          ? (parseDate('date') ?? base.targetDate)
          : base.targetDate,
      yearlyRepeat: d.containsKey('yearlyRepeat')
          ? (boolean('yearlyRepeat') ?? base.yearlyRepeat)
          : base.yearlyRepeat,
      showAge: d.containsKey('showAge')
          ? (boolean('showAge') ?? base.showAge)
          : base.showAge,
      alertOffsetDays: d.containsKey('alertOffsetDays')
          ? (integer('alertOffsetDays') ?? base.alertOffsetDays)
          : base.alertOffsetDays,
      alertTimeMinute: alertTimeMinute,
      alarmPreset: d.containsKey('alarmPreset')
          ? alarmPreset()
          : base.alarmPreset,
    );
  }

  void _applyInitial(QuickCreateRequest request) {
    final restored = request.restoredDraft;
    if (restored != null) {
      if (restored is Map && state.draft is TaskDraft) {
        var draft = _taskDraftFromLegacy(state.draft as TaskDraft, restored);
        if (request.parentId != null) {
          draft = draft.copyWith(parentId: request.parentId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map && state.draft is EventDraft) {
        var draft = _eventDraftFromLegacy(state.draft as EventDraft, restored);
        if (request.containerId != null) {
          draft = draft.copyWith(calendarId: request.containerId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map && state.draft is HabitDraft) {
        var draft = _habitDraftFromLegacy(state.draft as HabitDraft, restored);
        if (request.containerId != null) {
          draft = draft.copyWith(sectionId: request.containerId);
        }
        state = state.copyWith(draft: draft);
      }
      if (restored is Map && state.draft is CountdownDraft) {
        var draft = _countdownDraftFromLegacy(
          state.draft as CountdownDraft,
          restored,
        );
        state = state.copyWith(draft: draft);
      }
      if (restored is! Map ||
          !(state.draft is TaskDraft ||
              state.draft is EventDraft ||
              state.draft is HabitDraft ||
              state.draft is CountdownDraft)) {
        throw const RestoredDraftUnsupported();
      }
    }
    // A restored draft owns its text; initial title/text come from typed
    // input and must not overwrite unsaved restored content. Explicit timing
    // (date/start/end/all-day) and container still win below.
    if (request.initialTitle != null && restored == null) {
      if (request.parseInitialTitle) {
        commitText(request.initialTitle!);
      } else {
        state = state.copyWith(
          draft: state.draft.copyWithTitle(request.initialTitle!),
          plainTitle: request.initialTitle!,
        );
      }
    }
    var draft = state.draft;
    // initialDate
    if (request.initialDate != null) {
      switch (draft) {
        case EventDraft d:
          draft = d.copyWith(date: dateOnly(request.initialDate!));
        case TaskDraft d:
          draft = d.copyWith(dueDate: dateOnly(request.initialDate!));
        case HabitDraft d:
          draft = d.copyWith(startDate: dateOnly(request.initialDate!));
        case CountdownDraft d:
          draft = d.copyWith(targetDate: dateOnly(request.initialDate!));
        case NoteDraft():
          break;
      }
    }
    // initialStart (minute of day, plus the start date when no
    // explicit initialDate was supplied)
    if (request.initialStart != null) {
      final m = request.initialStart!.hour * 60 + request.initialStart!.minute;
      switch (draft) {
        case EventDraft d:
          draft = d.copyWith(
            startMinute: m,
            date: request.initialDate == null
                ? dateOnly(request.initialStart!)
                : null,
          );
        case TaskDraft d:
          draft = d.copyWith(dueTimeMinute: m, plannedStartMinute: m);
        case HabitDraft d:
          draft = d.copyWith(reminderMinute: m);
        case CountdownDraft d:
          draft = d.copyWith(alertTimeMinute: m);
        case NoteDraft():
          break;
      }
    }
    // initialEnd
    if (request.initialEnd != null && request.initialStart != null) {
      final end = request.initialEnd!;
      final mins = end.difference(request.initialStart!).inMinutes;
      if (mins > 0) {
        switch (draft) {
          case EventDraft d:
            draft = d.copyWith(
              endDate: dateOnly(end),
              endMinute: end.hour * 60 + end.minute,
            );
          case TaskDraft d:
            draft = d.copyWith(
              plannedEndMinute: end.hour * 60 + end.minute,
              durationMin: mins,
            );
          case CountdownDraft():
          case HabitDraft():
          case NoteDraft():
            break;
        }
      }
    }
    // initialAllDay
    if (request.initialAllDay == true) {
      switch (draft) {
        case EventDraft d:
          draft = d.copyWith(isAllDay: true);
        default:
          break;
      }
    }
    // containerId
    if (request.containerId != null) {
      switch (draft) {
        case EventDraft d:
          draft = d.copyWith(calendarId: request.containerId);
        case TaskDraft d:
          draft = d.copyWith(listId: request.containerId);
        case HabitDraft d:
          draft = d.copyWith(sectionId: request.containerId);
        case NoteDraft d:
          draft = d.copyWith(folderId: request.containerId);
        case CountdownDraft():
          break;
      }
    }
    // initialText
    if (request.initialText != null && restored == null) {
      switch (draft) {
        case EventDraft d:
          draft = d.copyWith(description: request.initialText!);
        case TaskDraft d:
          draft = d.copyWith(notes: request.initialText!);
        case NoteDraft d:
          draft = d.copyWith(body: request.initialText!);
        case CountdownDraft d:
          draft = d.copyWith(notes: request.initialText!);
        case HabitDraft():
          break;
      }
    }
    // parentId/priority for tasks
    if (draft is TaskDraft && request.parentId != null) {
      draft = draft.copyWith(parentId: request.parentId);
    }
    if (draft is TaskDraft && request.priority != null) {
      draft = draft.copyWith(priority: request.priority);
    }
    // linked event for notes
    if (draft is NoteDraft &&
        request.linkedType == 'event' &&
        request.linkedId != null) {
      draft = draft.copyWith(linkedEventId: request.linkedId);
    }
    // linkedType/linkedId for countdown
    if (draft is CountdownDraft) {
      if (request.linkedType != null) {
        draft = draft.copyWith(linkedType: request.linkedType);
      }
      if (request.linkedId != null) {
        draft = draft.copyWith(linkedId: request.linkedId);
      }
    }
    // restoredDraft for note stays unsupported (mapped above for
    // task/event/habit/countdown); those requests fail with
    // RestoredDraftUnsupported before reaching this point.
    state = state.copyWith(draft: draft);
  }

  void close() {
    _openGeneration++;
    state = state.copyWith(maximized: false, error: null);
  }

  void setKind(QuickAddKind nextKind) {
    if (nextKind == state.kind) return;
    _openGeneration++;
    if (_stagedNoteSaves.isNotEmpty) {
      unawaited(flushNoteSaves().catchError((_) {}));
    }
    final old = state.draft;
    final now = _now();
    final defaults = QuickAddDraft.defaults(nextKind, now);
    final title = old.title;
    final longText = _longTextOf(old);
    final date = _dateOf(old);
    final time = _timeOf(old);
    final duration = _durationOf(old);
    final rrule = _rruleOf(old);
    final alarm = _alarmOf(old);

    final QuickAddDraft next = switch (defaults) {
      EventDraft d => d.copyWith(
        title: title,
        description: longText,
        date: date ?? d.date,
        startMinute: time ?? d.startMinute,
        durationMin: duration ?? d.durationMin,
        rrule: rrule,
        alarmPreset: alarm ?? d.alarmPreset,
      ),
      TaskDraft d => d.copyWith(
        title: title,
        notes: longText,
        dueDate: date,
        dueTimeMinute: time,
        durationMin: duration,
        rrule: rrule,
        alarmPreset: alarm ?? d.alarmPreset,
      ),
      HabitDraft d => d.copyWith(
        name: title,
        startDate: date ?? d.startDate,
        reminderMinute: time,
        frequency: _frequencyForRrule(rrule) ?? d.frequency,
        alarmPreset: alarm ?? d.alarmPreset,
      ),
      NoteDraft d => d.copyWith(title: title, body: longText),
      CountdownDraft d => d.copyWith(
        title: title,
        notes: longText,
        targetDate: date ?? d.targetDate,
        alertTimeMinute: time ?? d.alertTimeMinute,
        yearlyRepeat: rrule == 'FREQ=YEARLY',
        alarmPreset: alarm ?? d.alarmPreset,
      ),
    };

    final supported = _supportedFields(nextKind);
    final tokens = <ParsedToken>[
      for (final token in state.tokens)
        if (supported.contains(_fieldForTokenKind(token.kind)) &&
            _tokenSurvived(token, old, next, state.kind, nextKind))
          token,
    ];
    final userSet = <FabField>{
      for (final field in state.userSet)
        if (supported.contains(field) &&
            _userFieldSurvived(field, old, next, state.kind, nextKind))
          field,
    };
    state = state.copyWith(
      kind: nextKind,
      draft: next,
      plainTitle: title,
      tokens: tokens,
      userSet: userSet,
      entityId: null,
      loadedEntityId: null,
      loadError: null,
      occurrenceStartMs: null,
      mode: QuickCreateMode.create,
      isEdit: false,
      preferEdit: false,
      scope: null,
    );
  }

  void setPlainTitle(String text) {
    state = state.copyWith(
      plainTitle: text,
      draft: state.draft.copyWithTitle(text),
    );
  }

  String commitText(String text) {
    final parsed = _parser().parseAtCommit(text, now: _now());
    var draft = state.draft;
    final tokens = <ParsedToken>[...state.tokens];
    final leftovers = <String>[];
    final supported = _supportedFields(state.kind);
    for (final token in parsed.tokens) {
      final field = _fieldForTokenKind(token.kind);
      if (!supported.contains(field)) {
        leftovers.add(token.raw);
        continue;
      }
      final applied = _applyToken(draft, token);
      if (!applied.applied) {
        leftovers.add(token.raw);
        continue;
      }
      if (!state.userSet.contains(field)) draft = applied.draft;
      tokens.add(token);
    }
    var plain = parsed.plainText;
    if (leftovers.isNotEmpty) {
      plain = [plain, ...leftovers].where((s) => s.isNotEmpty).join(' ');
    }
    // Keep the whitespace that triggered a commit so typing a space after a
    // plain word inserts it instead of being swallowed by the token parser.
    final hadTrailingSpace =
        text.isNotEmpty && (text.endsWith(' ') || text.endsWith('\t'));
    plain = plain.trimRight();
    if (hadTrailingSpace) plain = '$plain ';
    state = state.copyWith(
      draft: draft.copyWithTitle(plain),
      plainTitle: plain,
      tokens: tokens,
      error: null,
    );
    return plain;
  }

  void removeToken(int index) {
    if (index < 0 || index >= state.tokens.length) return;
    _removeAt(index);
  }

  String? undoLastToken() {
    if (state.tokens.isEmpty) return null;
    final raw = state.tokens.last.raw;
    _removeAt(state.tokens.length - 1);
    return raw;
  }

  void updateDraft(
    QuickAddDraft Function(QuickAddDraft) update, {
    FabField? userField,
  }) {
    final old = state.draft;
    final next = update(old);
    var tokens = state.tokens;
    final userSet = {...state.userSet};
    if (userField != null) {
      userSet.add(userField);
      tokens = _relabelTokens(tokens, userField, next);
    }
    final plainTitle = next.title == old.title ? state.plainTitle : next.title;
    state = state.copyWith(
      draft: next,
      tokens: tokens,
      userSet: userSet,
      plainTitle: plainTitle,
    );
  }

  void setMaximized(bool value) {
    state = state.copyWith(maximized: value);
  }

  void setScope(EditScope? scope) {
    state = state.copyWith(scope: scope);
  }

  Future<void> deleteLoaded() async {
    final id = state.entityId;
    if (id == null) return;
    _stagedNoteSaves.remove(id);
    _failedNoteSaves.remove(id);
    switch (state.kind) {
      case QuickAddKind.task:
        await ref.read(pendingOperationsProvider).scheduleTaskDelete(id);
        break;
      case QuickAddKind.event:
        await ref.read(eventRepositoryProvider).deleteEvent(id);
        break;
      case QuickAddKind.habit:
        await ref.read(habitRepositoryProvider).deleteHabit(id);
        break;
      case QuickAddKind.countdown:
        await ref.read(countdownRepositoryProvider).deleteCountdown(id);
        break;
      case QuickAddKind.note:
        await ref.read(noteRepositoryProvider).trashNote(id);
        break;
    }
    close();
    clear();
    state = state.copyWith(
      entityId: null,
      occurrenceStartMs: null,
      isEdit: false,
    );
  }

  void clear() {
    _openGeneration++;
    final now = _now();
    state = state.copyWith(
      loadedEntityId: null,
      loadError: null,
      draft: QuickAddDraft.defaults(state.kind, now),
      plainTitle: '',
      tokens: const <ParsedToken>[],
      userSet: const <FabField>{},
      busy: false,
      error: null,
    );
  }

  Future<bool> submit() async {
    if (state.mode == QuickCreateMode.detail) return false;
    if (!state.entityReady) return false;
    if (state.busy || !canSubmit) return false;
    final draft = state.draft;
    final entityId = state.entityId;
    final isEdit = state.isEdit && entityId != null;
    state = state.copyWith(busy: true, error: null);
    try {
      if (isEdit && draft is NoteDraft) {
        await flushNoteSaves(noteId: entityId).catchError((_) {});
      }
      if (isEdit) {
        final editingId = entityId;
        switch (draft) {
          case EventDraft d:
            await updateEventFromDraft(
              ref,
              editingId,
              d,
              occurrenceStartMs: state.occurrenceStartMs,
              scope:
                  state.scope ??
                  (state.occurrenceStartMs != null
                      ? EditScope.single
                      : EditScope.all),
            );
          case TaskDraft d:
            await updateTaskFromDraft(ref, editingId, d);
          case HabitDraft d:
            await updateHabitFromDraft(ref, editingId, d);
          case NoteDraft d:
            await updateNoteFromDraft(ref, editingId, d);
          case CountdownDraft d:
            await updateCountdownFromDraft(ref, editingId, d);
        }
      } else {
        switch (draft) {
          case EventDraft d:
            await createEventFromDraft(ref, d);
          case TaskDraft d:
            await createTaskFromDraft(ref, d);
          case HabitDraft d:
            await createHabitFromDraft(ref, d);
          case NoteDraft d:
            await createNoteFromDraft(ref, d);
          case CountdownDraft d:
            await createCountdownFromDraft(ref, d);
        }
      }
      if (ref.mounted) {
        close();
        clear();
        state = state.copyWith(
          entityId: null,
          occurrenceStartMs: null,
          isEdit: false,
        );
      }
      return true;
    } on SourceMoveException {
      if (ref.mounted) {
        state = state.copyWith(busy: false, error: 'move_failed');
      }
      return false;
    } on EventReadOnlyException {
      if (ref.mounted) {
        state = state.copyWith(busy: false, error: 'read_only');
      }
      return false;
    } on EventConflictException {
      if (ref.mounted) {
        state = state.copyWith(busy: false, error: 'conflict');
      }
      return false;
    } on NoWritableCalendar {
      if (ref.mounted) {
        state = state.copyWith(busy: false, error: 'no_calendar');
      }
      return false;
    } catch (e) {
      final msg = e.toString();
      final code = msg.contains('Planned end must be after start')
          ? 'invalid_planned_end'
          : msg.contains('Invalid recurrence rule')
          ? 'invalid_rrule'
          : 'save_failed';
      if (ref.mounted) {
        state = state.copyWith(busy: false, error: code);
      }
      return false;
    }
  }

  void _removeAt(int index) {
    final parsed = state.tokens[index];
    final field = _fieldForTokenKind(parsed.kind);
    final tokens = <ParsedToken>[...state.tokens]..removeAt(index);
    final userSet = {...state.userSet}..remove(field);
    final draft = _resetField(state.draft, field, token: parsed);
    state = state.copyWith(draft: draft, tokens: tokens, userSet: userSet);
  }

  List<ParsedToken> _relabelTokens(
    List<ParsedToken> tokens,
    FabField field,
    QuickAddDraft draft,
  ) {
    final out = <ParsedToken>[];
    for (final token in tokens) {
      if (_fieldForTokenKind(token.kind) != field) {
        out.add(token);
        continue;
      }
      final updated = _relabelToken(token, draft);
      if (updated != null) out.add(updated);
    }
    return out;
  }

  ParsedToken? _relabelToken(ParsedToken token, QuickAddDraft draft) {
    switch (_fieldForTokenKind(token.kind)) {
      case FabField.date:
        final date = _dateOf(draft);
        if (date == null) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: formatYmd(dateOnly(date)),
          value: dateOnly(date),
        );
      case FabField.time:
        final minute = _timeOf(draft);
        if (minute == null) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: formatHhmm(minute ~/ 60, minute % 60),
          value: minute,
        );
      case FabField.duration:
        final minutes = _durationOf(draft);
        if (minutes == null) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: '${minutes}m',
          value: minutes,
        );
      case FabField.repeat:
        final rrule = _rruleOf(draft);
        if (rrule == null) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: rrule,
          value: rrule,
        );
      case FabField.priority:
        if (draft is! TaskDraft || draft.priority == 0) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: 'P${5 - draft.priority}',
          value: draft.priority,
        );
      case FabField.tag:
        if (draft is! TaskDraft || token.value is! String) return null;
        final value = token.value! as String;
        final exists = draft.tags.any(
          (tag) => tag.toLowerCase() == value.toLowerCase(),
        );
        if (!exists) return null;
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: '#$value',
          value: value,
        );
      case FabField.container:
        final value = _containerOf(draft);
        if (value == null) return null;
        final prefix =
            token.raw.isNotEmpty && (token.raw[0] == '@' || token.raw[0] == '~')
            ? token.raw[0]
            : '@';
        return ParsedToken(
          kind: token.kind,
          raw: token.raw,
          label: '$prefix$value',
          value: value,
        );
    }
  }

  QuickAddDraft _resetField(
    QuickAddDraft draft,
    FabField field, {
    ParsedToken? token,
  }) {
    final now = _now();
    switch (draft) {
      case EventDraft d:
        return switch (field) {
          FabField.date => d.copyWith(date: dateOnly(now)),
          FabField.time => d.copyWith(startMinute: nextFullHourMinute(now)),
          FabField.duration => d.copyWith(durationMin: 60),
          FabField.repeat => d.copyWith(rrule: null),
          FabField.container => d.copyWith(calendarId: null),
          _ => d,
        };
      case TaskDraft d:
        return switch (field) {
          FabField.date => d.copyWith(dueDate: null),
          FabField.time => d.copyWith(dueTimeMinute: null),
          FabField.duration => d.copyWith(durationMin: null),
          FabField.repeat => d.copyWith(rrule: null),
          FabField.priority => d.copyWith(priority: 0),
          FabField.tag => d.copyWith(tags: _removeTag(d.tags, token)),
          FabField.container => d.copyWith(listId: null),
        };
      case HabitDraft d:
        return switch (field) {
          FabField.date => d.copyWith(startDate: dateOnly(now)),
          FabField.time => d.copyWith(reminderMinute: null),
          FabField.repeat => d.copyWith(frequency: 'daily'),
          FabField.container => d.copyWith(sectionId: null),
          _ => d,
        };
      case NoteDraft d:
        return field == FabField.container ? d.copyWith(folderId: null) : d;
      case CountdownDraft d:
        return switch (field) {
          FabField.date => d.copyWith(targetDate: dateOnly(now)),
          FabField.time => d.copyWith(alertTimeMinute: 9 * 60),
          FabField.repeat => d.copyWith(yearlyRepeat: false),
          FabField.container => d.copyWith(yearlyRepeat: false),
          _ => d,
        };
    }
  }

  ({QuickAddDraft draft, bool applied}) _applyToken(
    QuickAddDraft draft,
    ParsedToken token,
  ) {
    final value = token.value;
    switch (draft) {
      case EventDraft d:
        switch (token.kind) {
          case ParsedTokenKind.date:
            if (value is! DateTime) return (draft: draft, applied: false);
            return (draft: d.copyWith(date: dateOnly(value)), applied: true);
          case ParsedTokenKind.time:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(startMinute: value), applied: true);
          case ParsedTokenKind.duration:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(durationMin: value), applied: true);
          case ParsedTokenKind.repeat:
            if (value is! String) return (draft: draft, applied: false);
            return (draft: d.copyWith(rrule: value), applied: true);
          case ParsedTokenKind.container:
            if (value is! String) return (draft: draft, applied: false);
            return (draft: d.copyWith(calendarId: value), applied: true);
          case ParsedTokenKind.priority:
          case ParsedTokenKind.tag:
            return (draft: draft, applied: false);
        }
      case TaskDraft d:
        switch (token.kind) {
          case ParsedTokenKind.date:
            if (value is! DateTime) return (draft: draft, applied: false);
            return (draft: d.copyWith(dueDate: dateOnly(value)), applied: true);
          case ParsedTokenKind.time:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(dueTimeMinute: value), applied: true);
          case ParsedTokenKind.duration:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(durationMin: value), applied: true);
          case ParsedTokenKind.repeat:
            if (value is! String) return (draft: draft, applied: false);
            return (draft: d.copyWith(rrule: value), applied: true);
          case ParsedTokenKind.priority:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(priority: value), applied: true);
          case ParsedTokenKind.tag:
            if (value is! String) return (draft: draft, applied: false);
            final tags = [...d.tags];
            if (!tags.any((tag) => tag.toLowerCase() == value.toLowerCase())) {
              tags.add(value);
            }
            return (draft: d.copyWith(tags: tags), applied: true);
          case ParsedTokenKind.container:
            if (value is! String) return (draft: draft, applied: false);
            return (draft: d.copyWith(listId: value), applied: true);
        }
      case HabitDraft d:
        switch (token.kind) {
          case ParsedTokenKind.date:
            if (value is! DateTime) return (draft: draft, applied: false);
            return (
              draft: d.copyWith(startDate: dateOnly(value)),
              applied: true,
            );
          case ParsedTokenKind.time:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(reminderMinute: value), applied: true);
          case ParsedTokenKind.repeat:
            final frequency = value is String
                ? _frequencyForRrule(value)
                : null;
            if (frequency == null) return (draft: draft, applied: false);
            return (draft: d.copyWith(frequency: frequency), applied: true);
          case ParsedTokenKind.container:
            if (value is! String) return (draft: draft, applied: false);
            return (draft: d.copyWith(sectionId: value), applied: true);
          case ParsedTokenKind.duration:
          case ParsedTokenKind.priority:
          case ParsedTokenKind.tag:
            return (draft: draft, applied: false);
        }
      case NoteDraft d:
        if (token.kind == ParsedTokenKind.container && value is String) {
          return (draft: d.copyWith(folderId: value), applied: true);
        }
        return (draft: draft, applied: false);
      case CountdownDraft d:
        switch (token.kind) {
          case ParsedTokenKind.date:
            if (value is! DateTime) return (draft: draft, applied: false);
            return (
              draft: d.copyWith(targetDate: dateOnly(value)),
              applied: true,
            );
          case ParsedTokenKind.time:
            if (value is! int) return (draft: draft, applied: false);
            return (draft: d.copyWith(alertTimeMinute: value), applied: true);
          case ParsedTokenKind.repeat:
            if (value == 'FREQ=YEARLY') {
              return (draft: d.copyWith(yearlyRepeat: true), applied: true);
            }
            return (draft: draft, applied: false);
          case ParsedTokenKind.container:
            if (value is String &&
                (value.toLowerCase() == 'yearly' ||
                    value.toLowerCase() == 'anual')) {
              return (draft: d.copyWith(yearlyRepeat: true), applied: true);
            }
            return (draft: draft, applied: false);
          case ParsedTokenKind.duration:
          case ParsedTokenKind.priority:
          case ParsedTokenKind.tag:
            return (draft: draft, applied: false);
        }
    }
  }
}

List<String> _removeTag(List<String> tags, ParsedToken? token) {
  final value = token?.value;
  if (value is! String) return const <String>[];
  return [
    for (final tag in tags)
      if (tag.toLowerCase() != value.toLowerCase()) tag,
  ];
}

FabField _fieldForTokenKind(ParsedTokenKind kind) => switch (kind) {
  ParsedTokenKind.date => FabField.date,
  ParsedTokenKind.time => FabField.time,
  ParsedTokenKind.duration => FabField.duration,
  ParsedTokenKind.repeat => FabField.repeat,
  ParsedTokenKind.priority => FabField.priority,
  ParsedTokenKind.tag => FabField.tag,
  ParsedTokenKind.container => FabField.container,
};

Set<FabField> _supportedFields(QuickAddKind kind) => switch (kind) {
  QuickAddKind.event => const <FabField>{
    FabField.date,
    FabField.time,
    FabField.duration,
    FabField.repeat,
    FabField.container,
  },
  QuickAddKind.task => const <FabField>{
    FabField.date,
    FabField.time,
    FabField.duration,
    FabField.repeat,
    FabField.priority,
    FabField.tag,
    FabField.container,
  },
  QuickAddKind.habit => const <FabField>{
    FabField.date,
    FabField.time,
    FabField.repeat,
    FabField.container,
  },
  QuickAddKind.note => const <FabField>{FabField.container},
  QuickAddKind.countdown => const <FabField>{
    FabField.date,
    FabField.time,
    FabField.repeat,
    FabField.container,
  },
};

String? _frequencyForRrule(String? rrule) => switch (rrule) {
  'FREQ=DAILY' => 'daily',
  'FREQ=WEEKDAYS' => 'weekdays',
  'FREQ=WEEKLY' => 'weekly',
  _ => null,
};

String? _rruleForFrequency(String frequency) => switch (frequency) {
  'daily' => 'FREQ=DAILY',
  'weekdays' => 'FREQ=WEEKDAYS',
  'weekly' => 'FREQ=WEEKLY',
  _ => null,
};

String _longTextOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.description,
  TaskDraft d => d.notes,
  HabitDraft() => '',
  NoteDraft d => d.body,
  CountdownDraft d => d.notes,
};

DateTime? _dateOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.date,
  TaskDraft d => d.dueDate ?? d.plannedDate,
  HabitDraft d => d.startDate,
  NoteDraft() => null,
  CountdownDraft d => d.targetDate,
};

int? _timeOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.startMinute,
  TaskDraft d => d.dueTimeMinute,
  HabitDraft d => d.reminderMinute,
  NoteDraft() => null,
  CountdownDraft d => d.alertTimeMinute,
};

int? _durationOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.durationMin,
  TaskDraft d => d.durationMin,
  HabitDraft() => null,
  NoteDraft() => null,
  CountdownDraft() => null,
};

String? _rruleOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.rrule,
  TaskDraft d => d.rrule,
  HabitDraft d => _rruleForFrequency(d.frequency),
  NoteDraft() => null,
  CountdownDraft d => d.yearlyRepeat ? 'FREQ=YEARLY' : null,
};

AlarmPreset? _alarmOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.alarmPreset,
  TaskDraft d => d.alarmPreset,
  HabitDraft d => d.alarmPreset,
  NoteDraft() => null,
  CountdownDraft d => d.alarmPreset,
};

String? _containerOf(QuickAddDraft draft) => switch (draft) {
  EventDraft d => d.calendarId,
  TaskDraft d => d.listId,
  HabitDraft d => d.sectionId,
  NoteDraft d => d.folderId,
  CountdownDraft d => d.yearlyRepeat ? 'yearly' : null,
};

bool _tokenSurvived(
  ParsedToken token,
  QuickAddDraft old,
  QuickAddDraft next,
  QuickAddKind oldKind,
  QuickAddKind nextKind,
) {
  final field = _fieldForTokenKind(token.kind);
  return switch (field) {
    FabField.date =>
      _dateOf(old) != null &&
          _dateOf(next) != null &&
          dateOnly(_dateOf(old)!) == dateOnly(_dateOf(next)!),
    FabField.time => _timeOf(old) != null && _timeOf(old) == _timeOf(next),
    FabField.duration =>
      _durationOf(old) != null && _durationOf(old) == _durationOf(next),
    FabField.repeat => _rruleOf(old) != null && _rruleOf(old) == _rruleOf(next),
    FabField.priority =>
      old is TaskDraft &&
          next is TaskDraft &&
          old.priority == next.priority &&
          old.priority != 0,
    FabField.tag =>
      next is TaskDraft &&
          token.value is String &&
          next.tags.any(
            (tag) =>
                tag.toLowerCase() == (token.value! as String).toLowerCase(),
          ),
    FabField.container =>
      oldKind == nextKind &&
          _containerOf(old) != null &&
          _containerOf(old) == _containerOf(next),
  };
}

bool _userFieldSurvived(
  FabField field,
  QuickAddDraft old,
  QuickAddDraft next,
  QuickAddKind oldKind,
  QuickAddKind nextKind,
) {
  return switch (field) {
    FabField.date =>
      _dateOf(old) != null &&
          _dateOf(next) != null &&
          dateOnly(_dateOf(old)!) == dateOnly(_dateOf(next)!),
    FabField.time => _timeOf(old) != null && _timeOf(old) == _timeOf(next),
    FabField.duration =>
      _durationOf(old) != null && _durationOf(old) == _durationOf(next),
    FabField.repeat => _rruleOf(old) != null && _rruleOf(old) == _rruleOf(next),
    FabField.priority => old is TaskDraft && next is TaskDraft,
    FabField.tag => old is TaskDraft && next is TaskDraft,
    FabField.container =>
      oldKind == nextKind &&
          _containerOf(old) != null &&
          _containerOf(old) == _containerOf(next),
  };
}

class RestoredDraftUnsupported implements Exception {
  const RestoredDraftUnsupported();
}
