// Immutable state for the FAB quick-add pill. UI-independent.
import '../domain/parsed_token.dart';
import 'quick_add_draft.dart';
import 'quick_create_request.dart' show QuickCreateMode;
import '../../../data/repositories/event_repository.dart' show EditScope;

const Object _unset = Object();

class QuickAddState {
  const QuickAddState({
    required this.kind,
    required this.draft,
    this.plainTitle = '',
    this.tokens = const <ParsedToken>[],
    this.userSet = const <FabField>{},
    this.maximized = false,
    this.busy = false,
    this.error,
    this.entityId,
    this.loadedEntityId,
    this.loadError,
    this.occurrenceStartMs,
    this.isEdit = false,
    this.mode = QuickCreateMode.create,
    this.scope,
    this.preferEdit = false,
  });

  final QuickAddKind kind;
  final QuickAddDraft draft;

  /// Editable text only; committed tokens live in [tokens].
  final String plainTitle;
  final List<ParsedToken> tokens;

  /// Fields changed by hand; parsed tokens never override them.
  final Set<FabField> userSet;
  final bool maximized;
  final bool busy;

  /// Error key for the UI to localize ('save_failed' | 'no_calendar').
  final String? error;

  /// Loaded entity id when editing an existing item.
  final String? entityId;

  /// Entity id whose data is currently loaded into [draft]. Null while an
  /// entity load is in flight, so stale drafts cannot be submitted.
  final String? loadedEntityId;

  /// Explicit load failure key; submit/autosave stay disabled until reload.
  final String? loadError;

  final int? occurrenceStartMs;
  final bool isEdit;
  final QuickCreateMode mode;
  final EditScope? scope;

  /// Set when entering edit from a detail pane so editors start in edit view.
  final bool preferEdit;

  bool get entityReady =>
      entityId == null || (loadedEntityId == entityId && loadError == null);

  QuickAddState copyWith({
    QuickAddKind? kind,
    QuickAddDraft? draft,
    String? plainTitle,
    List<ParsedToken>? tokens,
    Set<FabField>? userSet,
    bool? maximized,
    bool? busy,
    Object? error = _unset,
    Object? entityId = _unset,
    Object? loadedEntityId = _unset,
    Object? loadError = _unset,
    Object? occurrenceStartMs = _unset,
    bool? isEdit,
    QuickCreateMode? mode,
    Object? scope = _unset,
    bool? preferEdit,
  }) {
    return QuickAddState(
      kind: kind ?? this.kind,
      draft: draft ?? this.draft,
      plainTitle: plainTitle ?? this.plainTitle,
      tokens: tokens ?? this.tokens,
      userSet: userSet ?? this.userSet,
      maximized: maximized ?? this.maximized,
      busy: busy ?? this.busy,
      error: identical(error, _unset) ? this.error : error as String?,
      entityId: identical(entityId, _unset)
          ? this.entityId
          : entityId as String?,
      loadedEntityId: identical(loadedEntityId, _unset)
          ? this.loadedEntityId
          : loadedEntityId as String?,
      loadError: identical(loadError, _unset)
          ? this.loadError
          : loadError as String?,
      occurrenceStartMs: identical(occurrenceStartMs, _unset)
          ? this.occurrenceStartMs
          : occurrenceStartMs as int?,
      isEdit: isEdit ?? this.isEdit,
      mode: mode ?? this.mode,
      scope: identical(scope, _unset) ? this.scope : scope as EditScope?,
      preferEdit: preferEdit ?? this.preferEdit,
    );
  }
}
