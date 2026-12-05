// Immutable state for the FAB quick-add pill. UI-independent.
import '../domain/parsed_token.dart';
import 'quick_add_draft.dart';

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

  QuickAddState copyWith({
    QuickAddKind? kind,
    QuickAddDraft? draft,
    String? plainTitle,
    List<ParsedToken>? tokens,
    Set<FabField>? userSet,
    bool? maximized,
    bool? busy,
    Object? error = _unset,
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
    );
  }
}
