// Pure-Dart quick-add token parser for the FAB pill. No Flutter imports.
//
// `parseAtCommit` consumes tokens only from the end of the text, repeatedly,
// and returns the untouched remainder. `scan` reports every token with its
// exact source span for in-place highlighting. Matching is case-insensitive
// and only happens at whitespace boundaries, so a token never matches inside
// a word.
//
// Locale support: English (`en`) and Brazilian Portuguese (`pt`).
import 'parsed_token.dart';

export 'parsed_token.dart';

const Map<String, int> _enWeekdays = <String, int>{
  'monday': DateTime.monday,
  'mon': DateTime.monday,
  'tuesday': DateTime.tuesday,
  'tues': DateTime.tuesday,
  'tue': DateTime.tuesday,
  'wednesday': DateTime.wednesday,
  'weds': DateTime.wednesday,
  'wed': DateTime.wednesday,
  'thursday': DateTime.thursday,
  'thurs': DateTime.thursday,
  'thur': DateTime.thursday,
  'thu': DateTime.thursday,
  'friday': DateTime.friday,
  'fri': DateTime.friday,
  'saturday': DateTime.saturday,
  'sat': DateTime.saturday,
  'sunday': DateTime.sunday,
  'sun': DateTime.sunday,
};

const Map<String, int> _ptWeekdays = <String, int>{
  'segunda-feira': DateTime.monday,
  'segunda feira': DateTime.monday,
  'segunda': DateTime.monday,
  'seg': DateTime.monday,
  'terça-feira': DateTime.tuesday,
  'terca-feira': DateTime.tuesday,
  'terça feira': DateTime.tuesday,
  'terca feira': DateTime.tuesday,
  'terça': DateTime.tuesday,
  'terca': DateTime.tuesday,
  'ter': DateTime.tuesday,
  'quarta-feira': DateTime.wednesday,
  'quarta feira': DateTime.wednesday,
  'quarta': DateTime.wednesday,
  'qua': DateTime.wednesday,
  'quinta-feira': DateTime.thursday,
  'quinta feira': DateTime.thursday,
  'quinta': DateTime.thursday,
  'qui': DateTime.thursday,
  'sexta-feira': DateTime.friday,
  'sexta feira': DateTime.friday,
  'sexta': DateTime.friday,
  'sex': DateTime.friday,
  'sábado': DateTime.saturday,
  'sabado': DateTime.saturday,
  'sáb': DateTime.saturday,
  'sab': DateTime.saturday,
  'domingo': DateTime.sunday,
  'dom': DateTime.sunday,
};

const Map<int, String> _enWeekdayLabels = <int, String>{
  DateTime.monday: 'Monday',
  DateTime.tuesday: 'Tuesday',
  DateTime.wednesday: 'Wednesday',
  DateTime.thursday: 'Thursday',
  DateTime.friday: 'Friday',
  DateTime.saturday: 'Saturday',
  DateTime.sunday: 'Sunday',
};

const Map<int, String> _ptWeekdayLabels = <int, String>{
  DateTime.monday: 'segunda',
  DateTime.tuesday: 'terça',
  DateTime.wednesday: 'quarta',
  DateTime.thursday: 'quinta',
  DateTime.friday: 'sexta',
  DateTime.saturday: 'sábado',
  DateTime.sunday: 'domingo',
};

const Map<String, String> _enRepeatRrules = <String, String>{
  'every day': 'FREQ=DAILY',
  'daily': 'FREQ=DAILY',
  'every weekday': 'FREQ=WEEKDAYS',
  'weekdays': 'FREQ=WEEKDAYS',
  'every week': 'FREQ=WEEKLY',
  'weekly': 'FREQ=WEEKLY',
  'every month': 'FREQ=MONTHLY',
  'monthly': 'FREQ=MONTHLY',
  'every year': 'FREQ=YEARLY',
  'yearly': 'FREQ=YEARLY',
  'annually': 'FREQ=YEARLY',
};

const Map<String, String> _ptRepeatRrules = <String, String>{
  'todos os dias': 'FREQ=DAILY',
  'todo dia': 'FREQ=DAILY',
  'diariamente': 'FREQ=DAILY',
  'diário': 'FREQ=DAILY',
  'diario': 'FREQ=DAILY',
  'dias úteis': 'FREQ=WEEKDAYS',
  'dias uteis': 'FREQ=WEEKDAYS',
  'semanalmente': 'FREQ=WEEKLY',
  'semanal': 'FREQ=WEEKLY',
  'mensalmente': 'FREQ=MONTHLY',
  'mensal': 'FREQ=MONTHLY',
  'anualmente': 'FREQ=YEARLY',
  'anual': 'FREQ=YEARLY',
};

const Map<String, String> _enRepeatLabels = <String, String>{
  'FREQ=DAILY': 'Daily',
  'FREQ=WEEKDAYS': 'Weekdays',
  'FREQ=WEEKLY': 'Weekly',
  'FREQ=MONTHLY': 'Monthly',
  'FREQ=YEARLY': 'Yearly',
};

const Map<String, String> _ptRepeatLabels = <String, String>{
  'FREQ=DAILY': 'Diário',
  'FREQ=WEEKDAYS': 'Dias úteis',
  'FREQ=WEEKLY': 'Semanal',
  'FREQ=MONTHLY': 'Mensal',
  'FREQ=YEARLY': 'Anual',
};

final RegExp _colonTimeRe = RegExp(r'(\d{1,2}):(\d{2})');
final RegExp _hourTimeRe = RegExp(
  r'(\d{1,2})\s?h(\d{2})?',
  caseSensitive: false,
);
final RegExp _amPmRe = RegExp(
  r'(\d{1,2})(?::(\d{2}))?\s?(am|pm)',
  caseSensitive: false,
);
final RegExp _forHoursRe = RegExp(
  r'(?:for|por)\s+(\d+)\s?h(\d{2})?',
  caseSensitive: false,
);
final RegExp _forMinutesRe = RegExp(
  r'(?:for|por)\s+(\d+)\s*min(?:s|utes?|utos?)?',
  caseSensitive: false,
);
final RegExp _bareMinutesRe = RegExp(
  r'(\d+)\s*min(?:s|utes?|utos?)?',
  caseSensitive: false,
);
final RegExp _priorityRe = RegExp(
  r'(?:-p([1-4])|!([1-4]))',
  caseSensitive: false,
);
final RegExp _tagRe = RegExp(
  r'#(?:"([^"]+)"|([\p{L}\p{N}_-]+))',
  caseSensitive: false,
  unicode: true,
);
final RegExp _containerRe = RegExp(
  r'[@~](?:"([^"]+)"|([\p{L}\p{N}_-]+))',
  caseSensitive: false,
  unicode: true,
);

/// A token matched at a concrete source span.
class FabTokenHit {
  const FabTokenHit({
    required this.start,
    required this.end,
    required this.token,
  });

  final int start;
  final int end;
  final ParsedToken token;
}

/// Result of [FabParser.parseAtCommit].
class FabParseResult {
  const FabParseResult({required this.plainText, required this.tokens});

  final String plainText;
  final List<ParsedToken> tokens;
}

/// Locale-pluggable quick-add parser.
///
/// Ambiguity rule for `Nh` / `NhMM` without am/pm or a colon: bare `1h` and
/// `1hMM` are the one-hour duration shorthand (the contract's duration
/// examples); every other bare hour is a time of day, matching the app's
/// existing quick-add convention where `9h` means 09:00. A leading
/// `for`/`por` always forces a duration.
class FabParser {
  const FabParser({this.locale = 'en'});

  final String locale;

  /// Consumes recognized tokens at the end of [text] and returns the
  /// remaining plain text plus tokens in textual order.
  FabParseResult parseAtCommit(String text, {required DateTime now}) {
    final engine = _Engine(locale: locale, now: now);
    var working = _trimRight(text);
    final reversed = <ParsedToken>[];
    while (working.isNotEmpty) {
      final hits = engine.scan(working);
      if (hits.isEmpty) break;
      final last = hits.last;
      if (last.end != working.length) break;
      reversed.add(last.token);
      working = _trimRight(working.substring(0, last.start));
    }
    return FabParseResult(
      plainText: working,
      tokens: reversed.reversed.toList(),
    );
  }

  /// Returns non-overlapping token hits anywhere in [text], with exact source
  /// spans for in-place highlighting.
  List<FabTokenHit> scan(String text, {required DateTime now}) =>
      _Engine(locale: locale, now: now).scan(text);
}

class _Hit {
  const _Hit(this.start, this.end, this.token);

  final int start;
  final int end;
  final ParsedToken token;
}

class _Engine {
  _Engine({required String locale, required this.now})
    : isPt = locale.toLowerCase().startsWith('pt') {
    final weekdays = isPt ? _ptWeekdays : _enWeekdays;
    final weekdayNames = weekdays.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final weekdayAlternation = weekdayNames.map(RegExp.escape).join('|');
    _weekdayRe = RegExp(
      '($weekdayAlternation)',
      caseSensitive: false,
      unicode: true,
    );
    _nextWeekdayRe = RegExp(
      isPt
          ? 'pr[óo]xim[oa]\\s+($weekdayAlternation)'
          : 'next\\s+($weekdayAlternation)',
      caseSensitive: false,
      unicode: true,
    );
    final repeats = isPt ? _ptRepeatRrules : _enRepeatRrules;
    final repeatPhrases = repeats.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final repeatAlternation = repeatPhrases.map(RegExp.escape).join('|');
    _repeatRe = RegExp(
      '($repeatAlternation)',
      caseSensitive: false,
      unicode: true,
    );
    _todayRe = RegExp(
      isPt ? 'hoje' : 'today',
      caseSensitive: false,
      unicode: true,
    );
    _tomorrowRe = RegExp(
      isPt ? 'amanh[ãa]' : 'tomorrow',
      caseSensitive: false,
      unicode: true,
    );
    _inDaysRe = RegExp(
      isPt ? 'em\\s+(\\d+)\\s+dias?' : 'in\\s+(\\d+)\\s+days?',
      caseSensitive: false,
      unicode: true,
    );
  }

  final DateTime now;
  final bool isPt;

  late final RegExp _weekdayRe;
  late final RegExp _nextWeekdayRe;
  late final RegExp _repeatRe;
  late final RegExp _todayRe;
  late final RegExp _tomorrowRe;
  late final RegExp _inDaysRe;

  List<FabTokenHit> scan(String text) {
    final hits = <FabTokenHit>[];
    var index = 0;
    while (index < text.length) {
      if (index > 0 && !_isWhitespace(text.codeUnitAt(index - 1))) {
        index++;
        continue;
      }
      final hit = _matchAt(text, index);
      if (hit == null) {
        index++;
        continue;
      }
      hits.add(FabTokenHit(start: hit.start, end: hit.end, token: hit.token));
      index = hit.end;
    }
    return hits;
  }

  _Hit? _matchAt(String text, int start) {
    _Hit? best;

    void consider(RegExp pattern, _Hit? Function(Match match) build) {
      final match = pattern.matchAsPrefix(text, start);
      if (match == null || match.end <= start) return;
      if (!_hasEndBoundary(text, match.end)) return;
      final hit = build(match);
      if (hit == null) return;
      if (best == null || hit.end > best!.end) best = hit;
    }

    consider(_nextWeekdayRe, _buildNextWeekday);
    consider(_inDaysRe, _buildInDays);
    consider(_todayRe, _buildToday);
    consider(_tomorrowRe, _buildTomorrow);
    consider(_repeatRe, _buildRepeat);
    consider(_forHoursRe, _buildForHours);
    consider(_forMinutesRe, _buildForMinutes);
    consider(_colonTimeRe, _buildColonTime);
    consider(_amPmRe, _buildAmPm);
    consider(_hourTimeRe, _buildHourTime);
    consider(_bareMinutesRe, _buildBareMinutes);
    consider(_priorityRe, _buildPriority);
    consider(_tagRe, _buildTag);
    consider(_containerRe, _buildContainer);
    consider(_weekdayRe, _buildWeekday);
    return best;
  }

  int? _weekdayByName(String? name) {
    if (name == null) return null;
    return (isPt ? _ptWeekdays : _enWeekdays)[name.toLowerCase()];
  }

  DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  String _weekdayLabel(int weekday) =>
      (isPt ? _ptWeekdayLabels : _enWeekdayLabels)[weekday]!;

  String _nextWeekdayLabel(int weekday) {
    final name = _weekdayLabel(weekday);
    if (!isPt) return 'Next $name';
    final masculine =
        weekday == DateTime.saturday || weekday == DateTime.sunday;
    return '${masculine ? 'Próximo' : 'Próxima'} $name';
  }

  _Hit _dateToken(Match match, String label, DateTime value) => _hit(
    match,
    ParsedToken(
      kind: ParsedTokenKind.date,
      raw: match[0]!,
      label: label,
      value: value,
    ),
  );

  _Hit? _buildToday(Match match) =>
      _dateToken(match, isPt ? 'Hoje' : 'Today', _dateOnly(now));

  _Hit? _buildTomorrow(Match match) {
    final base = _dateOnly(now);
    return _dateToken(
      match,
      isPt ? 'Amanhã' : 'Tomorrow',
      DateTime(base.year, base.month, base.day + 1),
    );
  }

  _Hit? _buildWeekday(Match match) {
    final weekday = _weekdayByName(match[1]);
    if (weekday == null) return null;
    final base = _dateOnly(now);
    final delta = (weekday - base.weekday) % 7;
    return _dateToken(
      match,
      _weekdayLabel(weekday),
      DateTime(base.year, base.month, base.day + delta),
    );
  }

  _Hit? _buildNextWeekday(Match match) {
    final weekday = _weekdayByName(match[1]);
    if (weekday == null) return null;
    final base = _dateOnly(now);
    var delta = (weekday - base.weekday) % 7;
    if (delta == 0) delta = 7;
    return _dateToken(
      match,
      _nextWeekdayLabel(weekday),
      DateTime(base.year, base.month, base.day + delta),
    );
  }

  _Hit? _buildInDays(Match match) {
    final days = _smallInt(match[1]);
    if (days == null) return null;
    final base = _dateOnly(now);
    final label = isPt
        ? (days == 1 ? 'Em 1 dia' : 'Em $days dias')
        : (days == 1 ? 'In 1 day' : 'In $days days');
    return _dateToken(
      match,
      label,
      DateTime(base.year, base.month, base.day + days),
    );
  }

  _Hit? _buildRepeat(Match match) {
    final phrase = match[1]!.toLowerCase();
    final rrule = (isPt ? _ptRepeatRrules : _enRepeatRrules)[phrase];
    if (rrule == null) return null;
    final label = (isPt ? _ptRepeatLabels : _enRepeatLabels)[rrule]!;
    return _hit(
      match,
      ParsedToken(
        kind: ParsedTokenKind.repeat,
        raw: match[0]!,
        label: label,
        value: rrule,
      ),
    );
  }

  _Hit _timeToken(Match match, int minutes) => _hit(
    match,
    ParsedToken(
      kind: ParsedTokenKind.time,
      raw: match[0]!,
      label: _timeLabel(minutes),
      value: minutes,
    ),
  );

  _Hit? _buildColonTime(Match match) {
    final hour = _smallInt(match[1], max: 23);
    final minute = _smallInt(match[2], max: 59);
    if (hour == null || minute == null) return null;
    return _timeToken(match, hour * 60 + minute);
  }

  _Hit? _buildAmPm(Match match) {
    final hour12 = _smallInt(match[1], max: 12);
    final minute = match[2] == null ? 0 : _smallInt(match[2], max: 59);
    if (hour12 == null || hour12 < 1 || minute == null) return null;
    final pm = match[3]!.toLowerCase() == 'pm';
    var hour = hour12 % 12;
    if (pm) hour += 12;
    return _timeToken(match, hour * 60 + minute);
  }

  _Hit? _buildHourTime(Match match) {
    final hour = _smallInt(match[1], max: 23);
    final minute = match[2] == null ? 0 : _smallInt(match[2], max: 59);
    if (hour == null || minute == null) return null;
    if (hour == 1) return _durationToken(match, 60 + minute);
    return _timeToken(match, hour * 60 + minute);
  }

  _Hit? _buildForHours(Match match) {
    final hours = _smallInt(match[1], max: 1666);
    final minutes = match[2] == null ? 0 : _smallInt(match[2], max: 59);
    if (hours == null || minutes == null) return null;
    return _durationToken(match, hours * 60 + minutes);
  }

  _Hit? _buildForMinutes(Match match) {
    final minutes = _smallInt(match[1], max: 100000);
    if (minutes == null) return null;
    return _durationToken(match, minutes);
  }

  _Hit? _buildBareMinutes(Match match) {
    final minutes = _smallInt(match[1], max: 100000);
    if (minutes == null) return null;
    return _durationToken(match, minutes);
  }

  _Hit _durationToken(Match match, int minutes) => _hit(
    match,
    ParsedToken(
      kind: ParsedTokenKind.duration,
      raw: match[0]!,
      label: _durationLabel(minutes),
      value: minutes,
    ),
  );

  _Hit? _buildPriority(Match match) {
    final digit = int.parse(match[1] ?? match[2]!);
    return _hit(
      match,
      ParsedToken(
        kind: ParsedTokenKind.priority,
        raw: match[0]!,
        label: 'P$digit',
        value: 5 - digit,
      ),
    );
  }

  _Hit? _buildTag(Match match) {
    final name = (match[1] ?? match[2]!).toLowerCase();
    return _hit(
      match,
      ParsedToken(
        kind: ParsedTokenKind.tag,
        raw: match[0]!,
        label: '#$name',
        value: name,
      ),
    );
  }

  _Hit? _buildContainer(Match match) {
    final name = match[1] ?? match[2]!;
    final prefix = match[0]![0];
    return _hit(
      match,
      ParsedToken(
        kind: ParsedTokenKind.container,
        raw: match[0]!,
        label: '$prefix$name',
        value: name,
      ),
    );
  }

  _Hit _hit(Match match, ParsedToken token) =>
      _Hit(match.start, match.end, token);

  String _timeLabel(int minutes) {
    final hour = (minutes ~/ 60).toString().padLeft(2, '0');
    final minute = (minutes % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _durationLabel(int minutes) {
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (rest == 0) return '$hours h';
    return '$hours h $rest min';
  }
}

int? _smallInt(String? raw, {int max = 10000}) {
  final value = int.tryParse(raw ?? '');
  if (value == null || value < 0 || value > max) return null;
  return value;
}

bool _hasEndBoundary(String text, int end) =>
    end >= text.length || _isWhitespace(text.codeUnitAt(end));

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 ||
    (codeUnit >= 0x09 && codeUnit <= 0x0D) ||
    codeUnit == 0xA0 ||
    (codeUnit >= 0x2000 && codeUnit <= 0x200A) ||
    codeUnit == 0x2028 ||
    codeUnit == 0x2029 ||
    codeUnit == 0x202F ||
    codeUnit == 0x205F ||
    codeUnit == 0x3000;

String _trimRight(String value) {
  var end = value.length;
  while (end > 0 && _isWhitespace(value.codeUnitAt(end - 1))) {
    end--;
  }
  return end == value.length ? value : value.substring(0, end);
}
