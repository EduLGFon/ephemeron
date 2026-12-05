/// Token kinds recognized by the FAB quick-add parser.
enum ParsedTokenKind { date, time, duration, repeat, priority, tag, container }

/// A recognized quick-add token.
///
/// [raw] is the exact input text. [label] is the canonical localized display
/// label. [value] is:
/// - [DateTime] for [ParsedTokenKind.date] (local date at midnight),
/// - [int] minutes since midnight for [ParsedTokenKind.time],
/// - [int] minutes for [ParsedTokenKind.duration],
/// - [int] 0..4 for [ParsedTokenKind.priority],
/// - [String] canonical RRULE for [ParsedTokenKind.repeat],
/// - [String] name without prefix for tags and containers.
class ParsedToken {
  const ParsedToken({
    required this.kind,
    required this.raw,
    required this.label,
    this.value,
  });

  final ParsedTokenKind kind;
  final String raw;
  final String label;
  final Object? value;

  @override
  String toString() => 'ParsedToken($kind, "$raw", "$label", $value)';
}
