// Pure parser for global-search operators. No Flutter, DB or network deps.
// Unknown operators stay in the free-text query so search never loses input.
library;

import '../../core/time/time.dart';

enum SearchDueKind { today, tomorrow, week, overdue, date }

enum SearchTaskStatus { done, open }

/// A `due:` value. Relative windows are resolved to inclusive YYYY-MM-DD
/// bounds at query time so callers can inject a clock in tests.
class SearchDueFilter {
  const SearchDueFilter(this.kind, {this.date});

  final SearchDueKind kind;
  final String? date;

  ({String? from, String? to}) range({DateTime? now}) {
    final local = now ?? DateTime.now();
    final today = DateTime(local.year, local.month, local.day);
    switch (kind) {
      case SearchDueKind.today:
        final key = dateKey(today);
        return (from: key, to: key);
      case SearchDueKind.tomorrow:
        final key = dateKey(today.add(const Duration(days: 1)));
        return (from: key, to: key);
      case SearchDueKind.week:
        return (
          from: dateKey(today),
          to: dateKey(today.add(const Duration(days: 6))),
        );
      case SearchDueKind.overdue:
        return (
          from: null,
          to: dateKey(today.subtract(const Duration(days: 1))),
        );
      case SearchDueKind.date:
        return (from: date, to: date);
    }
  }
}

/// Typed result of parsing one global-search query.
class SearchQueryFilter {
  const SearchQueryFilter({
    this.text = '',
    this.tags = const [],
    this.lists = const [],
    this.due,
    this.status,
    this.hasAttachment = false,
    this.operators = const [],
  });

  /// Remaining free text, with recognized operators removed.
  final String text;
  final List<String> tags;
  final List<String> lists;
  final SearchDueFilter? due;
  final SearchTaskStatus? status;
  final bool hasAttachment;

  /// Recognized operator tokens, in query order, for the active-filter UI.
  final List<String> operators;

  bool get hasOperators => operators.isNotEmpty;

  bool get isEmpty =>
      text.isEmpty &&
      tags.isEmpty &&
      lists.isEmpty &&
      due == null &&
      status == null &&
      !hasAttachment;
}

/// Parses [raw] into a [SearchQueryFilter]. Quoted values may contain spaces.
SearchQueryFilter parseSearchQuery(String raw) {
  final text = <String>[];
  final tags = <String>[];
  final lists = <String>[];
  final operators = <String>[];
  SearchDueFilter? due;
  SearchTaskStatus? status;
  var hasAttachment = false;

  for (final token in _tokens(raw)) {
    final colon = token.indexOf(':');
    if (colon < 1) {
      text.add(token);
      continue;
    }
    final name = token.substring(0, colon).toLowerCase();
    final value = token.substring(colon + 1);
    final lower = value.toLowerCase();
    if (name == 'tag' && value.isNotEmpty) {
      tags.add(value);
      operators.add(token);
    } else if (name == 'list' && value.isNotEmpty) {
      lists.add(value);
      operators.add(token);
    } else if (name == 'due') {
      final parsed = _parseDue(lower);
      if (parsed == null) {
        text.add(token);
      } else {
        due = parsed;
        operators.add(token);
      }
    } else if (name == 'is') {
      final parsed = switch (lower) {
        'done' => SearchTaskStatus.done,
        'open' => SearchTaskStatus.open,
        _ => null,
      };
      if (parsed == null) {
        text.add(token);
      } else {
        status = parsed;
        operators.add(token);
      }
    } else if (name == 'has' && lower == 'attachment') {
      hasAttachment = true;
      operators.add(token);
    } else {
      text.add(token);
    }
  }

  return SearchQueryFilter(
    text: text.join(' '),
    tags: List.unmodifiable(tags),
    lists: List.unmodifiable(lists),
    due: due,
    status: status,
    hasAttachment: hasAttachment,
    operators: List.unmodifiable(operators),
  );
}

SearchDueFilter? _parseDue(String value) {
  return switch (value) {
    'today' => const SearchDueFilter(SearchDueKind.today),
    'tomorrow' => const SearchDueFilter(SearchDueKind.tomorrow),
    'week' => const SearchDueFilter(SearchDueKind.week),
    'overdue' => const SearchDueFilter(SearchDueKind.overdue),
    _ => _parseDateDue(value),
  };
}

SearchDueFilter? _parseDateDue(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return SearchDueFilter(SearchDueKind.date, date: value);
}

/// Splits on whitespace while keeping quoted values inside one token and
/// dropping the quote characters themselves.
List<String> _tokens(String input) {
  final tokens = <String>[];
  final buffer = StringBuffer();
  String? quote;
  for (var i = 0; i < input.length; i++) {
    final c = input[i];
    if (quote != null) {
      if (c == quote) {
        quote = null;
      } else {
        buffer.write(c);
      }
    } else if (c == '"' || c == "'") {
      quote = c;
    } else if (c == ' ' || c == '\t' || c == '\n') {
      if (buffer.isNotEmpty) {
        tokens.add(buffer.toString());
        buffer.clear();
      }
    } else {
      buffer.write(c);
    }
  }
  if (buffer.isNotEmpty) tokens.add(buffer.toString());
  return tokens;
}
