// Opens the FAB quick-add pill as the task edit/create surface. Call sites
// only have a BuildContext, so these helpers resolve the provider container
// and set the typed request; PillShell listens and opens the pill.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/event_repository.dart' show EditScope;
import '../application/quick_add_draft.dart' show QuickAddKind;
import '../application/quick_create_request.dart';
import 'quick_add_pill.dart' show quickCreateRequestProvider;

void _open(BuildContext context, QuickCreateRequest request) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(quickCreateRequestProvider.notifier).state = request;
}

/// Opens the pill in task edit mode for [taskId].
void openQuickAddTaskEditContext(
  BuildContext context, {
  required String taskId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.task,
      entityId: taskId,
      mode: QuickCreateMode.edit,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in task create mode, optionally as a subtask of [parentId].
void openQuickAddTaskCreateContext(
  BuildContext context, {
  String? parentId,
  String? containerId,
  String? initialTitle,
  DateTime? initialDate,
  DateTime? initialStart,
  DateTime? initialEnd,
  String? initialText,
  int? priority,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.task,
      parentId: parentId,
      containerId: containerId,
      initialTitle: initialTitle,
      initialDate: initialDate,
      initialStart: initialStart,
      initialEnd: initialEnd,
      initialText: initialText,
      priority: priority,
      mode: QuickCreateMode.create,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in event edit mode for [eventId].
///
/// [occurrenceStartMs] targets a single occurrence of a recurring series,
/// mirroring the old editor's occurrence edit path; [scope] preselects the
/// scope selector (the submit default is single for an occurrence, all for
/// a series).
void openQuickAddEventEditContext(
  BuildContext context, {
  required String eventId,
  int? occurrenceStartMs,
  EditScope? scope,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.event,
      entityId: eventId,
      occurrenceStartMs: occurrenceStartMs,
      mode: QuickCreateMode.edit,
      scope: scope,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in event create mode with an optional initial slot.
///
/// [initialDate] is the local day; [initialStart]/[initialEnd] carry the
/// timed slot (minute-of-day and duration are derived); [initialAllDay]
/// starts an all-day draft; [containerId] preselects the calendar.
void openQuickAddEventCreateContext(
  BuildContext context, {
  String? initialTitle,
  DateTime? initialDate,
  DateTime? initialStart,
  DateTime? initialEnd,
  bool? initialAllDay,
  String? initialText,
  Object? restoredDraft,
  String? containerId,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.event,
      initialTitle: initialTitle,
      initialDate: initialDate,
      initialStart: initialStart,
      initialEnd: initialEnd,
      initialAllDay: initialAllDay,
      initialText: initialText,
      containerId: containerId,
      mode: QuickCreateMode.create,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in habit edit mode for [habitId].
void openQuickAddHabitEditContext(
  BuildContext context, {
  required String habitId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.habit,
      entityId: habitId,
      mode: QuickCreateMode.edit,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in habit create mode with an optional initial day/section.
void openQuickAddHabitCreateContext(
  BuildContext context, {
  DateTime? initialDate,
  String? containerId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.habit,
      initialDate: initialDate,
      containerId: containerId,
      mode: QuickCreateMode.create,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in countdown edit mode for [countdownId].
void openQuickAddCountdownEditContext(
  BuildContext context, {
  required String countdownId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.countdown,
      entityId: countdownId,
      mode: QuickCreateMode.edit,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in countdown create mode with optional preseed.
void openQuickAddCountdownCreateContext(
  BuildContext context, {
  String? initialTitle,
  DateTime? initialDate,
  String? linkedType,
  String? linkedId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.countdown,
      initialTitle: initialTitle,
      initialDate: initialDate,
      linkedType: linkedType,
      linkedId: linkedId,
      mode: QuickCreateMode.create,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in note edit mode for [noteId].
void openQuickAddNoteEditContext(
  BuildContext context, {
  required String noteId,
  String? linkedEventId,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.note,
      entityId: noteId,
      mode: QuickCreateMode.edit,
      linkedType: linkedEventId == null ? null : 'event',
      linkedId: linkedEventId,
    ),
  );
}

/// Opens the habit detail/action pane, optionally for one day.
void openQuickAddHabitDetailContext(
  BuildContext context, {
  required String habitId,
  int? occurrenceStartMs,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.habit,
      entityId: habitId,
      occurrenceStartMs: occurrenceStartMs,
      mode: QuickCreateMode.detail,
    ),
  );
}

/// Opens the note detail/action pane.
void openQuickAddNoteDetailContext(
  BuildContext context, {
  required String noteId,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.note,
      entityId: noteId,
      mode: QuickCreateMode.detail,
    ),
  );
}

/// Opens the countdown detail/action pane.
void openQuickAddCountdownDetailContext(
  BuildContext context, {
  required String countdownId,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.countdown,
      entityId: countdownId,
      mode: QuickCreateMode.detail,
    ),
  );
}

/// Opens the pill in detail/action mode for an existing entity.
void openQuickAddDetailContext(
  BuildContext context, {
  required QuickAddKind kind,
  required String entityId,
  int? occurrenceStartMs,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: kind,
      entityId: entityId,
      occurrenceStartMs: occurrenceStartMs,
      mode: QuickCreateMode.detail,
    ),
  );
}
