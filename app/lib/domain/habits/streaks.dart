// Habit streak engine. Pure Dart.
// Skip/vacation days never break a streak; weekly-target streaks count weeks.
import 'date_key.dart';

class HabitSpec {
  HabitSpec({
    required this.frequency,
    this.weekdaysMask = 0,
    this.weeklyTarget = 0,
    this.intervalDays = 0,
    this.startDate,
  });
  final String frequency;
  final int weekdaysMask;
  final int weeklyTarget;
  final int intervalDays;
  final String? startDate;
}

DateTime _addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

int _dayDiff(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

bool isHabitScheduled(HabitSpec spec, DateTime day) {
  final start = spec.startDate == null ? null : parseKey(spec.startDate!);
  if (start != null && day.isBefore(start)) return false;
  switch (spec.frequency) {
    case 'weekdays':
      return (spec.weekdaysMask & (1 << ((day.weekday - 1) % 7))) != 0;
    case 'interval':
      if (spec.intervalDays < 1 || start == null) return true;
      return _dayDiff(start, day) % spec.intervalDays == 0;
    case 'weekly':
      // Weekly-target habits are available every day so the user can log
      // any day of the week.
      return true;
    default:
      return true;
  }
}

int currentStreak(
  HabitSpec spec,
  String todayKey,
  bool Function(String dayKey) isDone,
  bool Function(String dayKey) isSkipped,
) {
  if (spec.frequency == 'weekly') {
    return _weeklyStreak(spec, todayKey, isDone, isSkipped);
  }
  // A weekday habit with no selected days is never scheduled; without this
  // guard the unscheduled-day skip loop below never terminates.
  if (spec.frequency == 'weekdays' && (spec.weekdaysMask & 0x7f) == 0) {
    return 0;
  }
  var streak = 0;
  var cur = parseKey(todayKey);
  final start = spec.startDate == null ? null : parseKey(spec.startDate!);
  while (true) {
    if (start != null && cur.isBefore(start)) break;
    if (!isHabitScheduled(spec, cur)) {
      cur = _addDays(cur, -1);
      continue;
    }
    final key = habitDateKey(cur);
    if (isDone(key)) {
      streak++;
      cur = _addDays(cur, -1);
      continue;
    }
    if (isSkipped(key)) {
      cur = _addDays(cur, -1);
      continue;
    }
    // Today is still in progress: keep the run ending yesterday until the
    // day is completed or ends without a log. Only today gets this grace.
    if (key == todayKey) {
      cur = _addDays(cur, -1);
      continue;
    }
    break;
  }
  return streak;
}

int bestStreak(
  HabitSpec spec,
  String todayKey,
  bool Function(String dayKey) isDone,
  bool Function(String dayKey) isSkipped,
) {
  if (spec.frequency == 'weekly') {
    return _bestWeekly(spec, todayKey, isDone, isSkipped);
  }
  var best = 0, run = 0;
  var cur = spec.startDate == null
      ? _addDays(parseKey(todayKey), -400)
      : parseKey(spec.startDate!);
  final end = parseKey(todayKey);
  while (!cur.isAfter(end)) {
    if (!isHabitScheduled(spec, cur)) {
      cur = _addDays(cur, 1);
      continue;
    }
    final key = habitDateKey(cur);
    if (isDone(key)) {
      run++;
      if (run > best) best = run;
    } else if (isSkipped(key)) {
      // Skipped days bridge the run without extending it.
    } else {
      run = 0;
    }
    cur = _addDays(cur, 1);
  }
  return best;
}

DateTime _mondayOf(DateTime d) =>
    DateTime(d.year, d.month, d.day - ((d.weekday - DateTime.monday) % 7));

int _weeklyStreak(
  HabitSpec spec,
  String todayKey,
  bool Function(String) isDone,
  bool Function(String) isSkipped,
) {
  final target = spec.weeklyTarget < 1 ? 1 : spec.weeklyTarget;
  int weekDone(DateTime monday) {
    var done = 0;
    for (var i = 0; i < 7; i++) {
      if (isDone(habitDateKey(_addDays(monday, i)))) done++;
    }
    return done;
  }

  var streak = 0;
  var monday = _mondayOf(parseKey(todayKey));
  // An in-progress week below target does not break the streak.
  if (weekDone(monday) < target) {
    monday = _addDays(monday, -7);
  }
  while (true) {
    if (weekDone(monday) >= target) {
      streak++;
      monday = _addDays(monday, -7);
      continue;
    }
    break;
  }
  return streak;
}

int _bestWeekly(
  HabitSpec spec,
  String todayKey,
  bool Function(String) isDone,
  bool Function(String) isSkipped,
) {
  final target = spec.weeklyTarget < 1 ? 1 : spec.weeklyTarget;
  final end = parseKey(todayKey);
  var monday = _addDays(_mondayOf(end), -7 * 104);
  final counts = <String, int>{};
  var cur = monday;
  while (!cur.isAfter(end)) {
    final wk = habitDateKey(_mondayOf(cur));
    if (isDone(habitDateKey(cur))) counts[wk] = (counts[wk] ?? 0) + 1;
    cur = _addDays(cur, 1);
  }
  var best = 0, run = 0;
  cur = monday;
  while (!cur.isAfter(end)) {
    if ((counts[habitDateKey(cur)] ?? 0) >= target) {
      run++;
      if (run > best) best = run;
    } else {
      run = 0;
    }
    cur = _addDays(cur, 7);
  }
  return best;
}
