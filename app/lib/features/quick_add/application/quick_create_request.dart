// Typed open request for the FAB quick-add pill.
import 'quick_add_draft.dart';
import '../../../data/repositories/event_repository.dart' show EditScope;

enum QuickCreateMode { create, edit, detail }

class QuickCreateRequest {
  const QuickCreateRequest({
    this.kind,
    this.entityId,
    this.occurrenceStartMs,
    this.parentId,
    this.linkedType,
    this.linkedId,
    this.initialTitle,
    this.initialDate,
    this.initialStart,
    this.initialEnd,
    this.initialAllDay,
    this.containerId,
    this.initialText,
    this.priority,
    this.parseInitialTitle = false,
    this.restoredDraft,
    this.mode = QuickCreateMode.create,
    this.scope,
  });

  final QuickAddKind? kind;
  final String? entityId;
  final int? occurrenceStartMs;
  final String? parentId;
  final String? linkedType;
  final String? linkedId;
  final String? initialTitle;
  final DateTime? initialDate;
  final DateTime? initialStart;
  final DateTime? initialEnd;
  final bool? initialAllDay;
  final String? containerId;
  final String? initialText;
  final int? priority;
  final bool parseInitialTitle;
  final Object? restoredDraft;
  final QuickCreateMode mode;
  final EditScope? scope;
}
