part of '../recurrence_rule.dart';

bool _matchesDay(
  tz.TZDateTime d,
  tz.TZDateTime start,
  RecurrenceRule rule,
  int wkstDart,
) {
  switch (rule.freq) {
    case 'DAILY':
      if (!_commonDayLimitsMatch(d, rule)) return false;
      if (rule.byDay.isNotEmpty &&
          !_weekdayRuleMatches(d, rule.byDay, ordinals: false)) {
        return false;
      }
      final dayDiff = _calendarDayDiff(start, d);
      return dayDiff >= 0 && dayDiff % rule.interval == 0;
    case 'WEEKDAYS':
      if (d.weekday < DateTime.monday || d.weekday > DateTime.friday) {
        return false;
      }
      if (!_commonDayLimitsMatch(d, rule)) return false;
      if (rule.byDay.isNotEmpty &&
          !_weekdayRuleMatches(d, rule.byDay, ordinals: false)) {
        return false;
      }
      final anchor = _firstWeekdayOnOrAfter(start);
      final weekdayDiff = _weekdaySerial(d) - _weekdaySerial(anchor);
      return weekdayDiff >= 0 && weekdayDiff % rule.interval == 0;
    case 'WEEKLY':
      if (!_commonDayLimitsMatch(d, rule)) return false;
      if (rule.byDay.isEmpty) {
        if (d.weekday != start.weekday) return false;
      } else if (!_weekdayRuleMatches(d, rule.byDay, ordinals: false)) {
        return false;
      }
      final startWeek = _weekStart(start, wkstDart);
      final dWeek = _weekStart(d, wkstDart);
      final weekDiff = _calendarDayDiff(startWeek, dWeek) ~/ 7;
      return weekDiff >= 0 && weekDiff % rule.interval == 0;
    case 'MONTHLY':
      final startMonthIndex = start.year * 12 + start.month;
      final dMonthIndex = d.year * 12 + d.month;
      final monthDiff = dMonthIndex - startMonthIndex;
      if (monthDiff < 0 || monthDiff % rule.interval != 0) return false;
      if (rule.byMonth.isNotEmpty && !rule.byMonth.contains(d.month)) {
        return false;
      }
      return _monthDayMatches(d, rule, start.day);
    case 'YEARLY':
      final yearDiff = d.year - start.year;
      if (yearDiff < 0 || yearDiff % rule.interval != 0) return false;
      if (rule.byMonth.isNotEmpty && !rule.byMonth.contains(d.month)) {
        return false;
      }
      if (rule.byMonth.isEmpty && d.month != start.month) return false;
      final effectiveStartDay =
          (start.month == 2 && start.day == 29 && !_isLeap(d.year))
          ? 28
          : start.day;
      return _monthDayMatches(d, rule, effectiveStartDay);
    default:
      return false;
  }
}

tz.TZDateTime _firstWeekdayOnOrAfter(tz.TZDateTime start) {
  var d = DateTime.utc(start.year, start.month, start.day);
  while (d.weekday > DateTime.friday) {
    d = DateTime.utc(d.year, d.month, d.day + 1);
  }
  return tz.TZDateTime(start.location, d.year, d.month, d.day);
}

// Serial index of a Monday-Friday date in the Mon-Fri sequence (2024-01-01 is
// a Monday reference; calendar day math keeps it DST independent).
int _weekdaySerial(tz.TZDateTime d) {
  final days = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(2024, 1, 1)).inDays;
  return (days / 7).floor() * 5 + (d.weekday - 1);
}

int _calendarDayDiff(tz.TZDateTime from, tz.TZDateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

bool _commonDayLimitsMatch(tz.TZDateTime d, RecurrenceRule rule) {
  if (rule.byMonth.isNotEmpty && !rule.byMonth.contains(d.month)) return false;
  if (rule.byMonthDay.isNotEmpty &&
      !_monthDayNumberMatches(d, rule.byMonthDay)) {
    return false;
  }
  return true;
}

int _weekdayFromEntry(String e) {
  final letters = e.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
  return _weekdays[letters] ?? DateTime.monday;
}

int _ordinalFromEntry(String e) {
  final m = RegExp(r'^(-?\d+)').firstMatch(e);
  if (m == null) return 0;
  return int.tryParse(m.group(1)!) ?? 0;
}

tz.TZDateTime _weekStart(tz.TZDateTime d, int wkstDart) {
  final diff = (d.weekday - wkstDart + 7) % 7;
  final day = DateTime.utc(d.year, d.month, d.day - diff);
  return tz.TZDateTime(d.location, day.year, day.month, day.day);
}

int _weekdayFromWkst(String wkst) {
  return _weekdays[wkst.toUpperCase()] ?? DateTime.monday;
}

bool _monthDayNumberMatches(tz.TZDateTime d, List<int> monthDays) {
  final lastDay = DateTime(d.year, d.month + 1, 0).day;
  for (final md in monthDays) {
    final target = md < 0 ? lastDay + md + 1 : md;
    if (d.day == target) return true;
  }
  return false;
}

bool _weekdayRuleMatches(
  tz.TZDateTime d,
  List<String> entries, {
  bool ordinals = true,
}) {
  for (final e in entries) {
    if (d.weekday != _weekdayFromEntry(e)) continue;
    final hasOrdinal = RegExp(r'^-?\d+').hasMatch(e);
    if (!hasOrdinal || !ordinals) return true;
    if (_isNthWeekdayOfMonth(d, _ordinalFromEntry(e))) return true;
  }
  return false;
}

bool _monthDayMatches(tz.TZDateTime d, RecurrenceRule rule, int startDay) {
  final hasMonthDays = rule.byMonthDay.isNotEmpty;
  final hasWeekdays = rule.byDay.isNotEmpty;
  if (!hasMonthDays && !hasWeekdays) {
    if (startDay > DateTime(d.year, d.month + 1, 0).day) return false;
    return d.day == startDay;
  }
  return (hasMonthDays && _monthDayNumberMatches(d, rule.byMonthDay)) ||
      (hasWeekdays && _weekdayRuleMatches(d, rule.byDay));
}

bool _isNthWeekdayOfMonth(tz.TZDateTime d, int ord) {
  if (ord > 0) {
    final first = _firstWeekdayOfMonth(d.year, d.month, d.weekday);
    final targetDay = first + (ord - 1) * 7;
    if (targetDay > DateTime(d.year, d.month + 1, 0).day) return false;
    return d.day == targetDay;
  } else if (ord < 0) {
    final last = _lastWeekdayOfMonth(d.year, d.month, d.weekday);
    final targetDay = last + (ord + 1) * 7;
    if (targetDay < 1) return false;
    return d.day == targetDay;
  }
  return false;
}

bool _isLeap(int y) => (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);

int _firstWeekdayOfMonth(int year, int month, int weekday) {
  int day = 1;
  while (DateTime(year, month, day).weekday != weekday) {
    day++;
  }
  return day;
}

int _lastWeekdayOfMonth(int year, int month, int weekday) {
  int day = DateTime(year, month + 1, 0).day;
  while (DateTime(year, month, day).weekday != weekday) {
    day--;
  }
  return day;
}
