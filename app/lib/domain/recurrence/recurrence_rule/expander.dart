part of '../recurrence_rule.dart';

List<DateTime> expandOccurrences({
  required DateTime startUtc,
  required String rrule,
  String? tzId,
  bool allDay = false,
  DateTime? rangeStartUtc,
  DateTime? rangeEndUtc,
  Set<int> exdateUtcMs = const {},
  Set<String> exdateDateKeys = const {},
  List<DateTime> rdatesUtc = const [],
  int cap = 1000,
}) {
  _ensureTz();
  final loc = _safeLocation(tzId);
  final start = tz.TZDateTime.from(startUtc.toUtc(), loc);
  final rule = RecurrenceRule.parse(rrule, allDay: allDay);
  final wkstDart = _weekdayFromWkst(rule.wkst);

  bool excluded(tz.TZDateTime occ) {
    if (allDay) {
      final key =
          '${occ.year.toString().padLeft(4, '0')}-${occ.month.toString().padLeft(2, '0')}-${occ.day.toString().padLeft(2, '0')}';
      return exdateDateKeys.contains(key);
    }
    return exdateUtcMs.contains(occ.toUtc().millisecondsSinceEpoch);
  }

  final results = <tz.TZDateTime>[];

  DateTime? untilInstant;
  String? untilKey;
  if (rule.untilUtc != null) {
    untilInstant = rule.untilUtc!.toUtc();
  } else if (rule.untilDate != null) {
    untilKey = rule.untilDate!;
  }

  bool pastUntil(tz.TZDateTime cursor) {
    if (untilInstant != null) {
      final occ = allDay
          ? tz.TZDateTime(loc, cursor.year, cursor.month, cursor.day)
          : tz.TZDateTime(
              loc,
              cursor.year,
              cursor.month,
              cursor.day,
              start.hour,
              start.minute,
              start.second,
              start.millisecond,
            );
      return occ.toUtc().isAfter(untilInstant);
    }
    if (untilKey != null) {
      final key =
          '${cursor.year.toString().padLeft(4, '0')}-${cursor.month.toString().padLeft(2, '0')}-${cursor.day.toString().padLeft(2, '0')}';
      return key.compareTo(untilKey) > 0;
    }
    return false;
  }

  tz.TZDateTime occurrenceOn(tz.TZDateTime day) => allDay
      ? tz.TZDateTime(loc, day.year, day.month, day.day)
      : tz.TZDateTime(
          loc,
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
          start.second,
          start.millisecond,
        );

  bool occurrencePastUntil(tz.TZDateTime occ) {
    if (untilInstant != null) {
      return occ.toUtc().isAfter(untilInstant);
    }
    if (untilKey != null) {
      final key =
          '${occ.year.toString().padLeft(4, '0')}-${occ.month.toString().padLeft(2, '0')}-${occ.day.toString().padLeft(2, '0')}';
      return key.compareTo(untilKey) > 0;
    }
    return false;
  }

  final startDateOnly = tz.TZDateTime(loc, start.year, start.month, start.day);
  var cursor = startDateOnly;
  int safety = 0;
  final maxSafety = 366 * 200;
  int matched = 0;

  // BYSETPOS selects occurrences inside each frequency period, so process
  // period by period instead of day by day. Period bounds stay calendar-based
  // (not 24h durations) so DST transitions cannot skip or duplicate a period.
  if (rule.bySetPos.isNotEmpty) {
    bool isSupportedFrequency(String freq) =>
        freq == 'DAILY' ||
        freq == 'WEEKDAYS' ||
        freq == 'WEEKLY' ||
        freq == 'MONTHLY' ||
        freq == 'YEARLY';
    if (isSupportedFrequency(rule.freq)) {
      tz.TZDateTime periodStart;
      int maxPeriods;
      switch (rule.freq) {
        case 'WEEKLY':
          periodStart = _weekStart(startDateOnly, wkstDart);
          maxPeriods = 52 * 200;
        case 'MONTHLY':
          periodStart = tz.TZDateTime(loc, start.year, start.month);
          maxPeriods = 12 * 200;
        case 'YEARLY':
          periodStart = tz.TZDateTime(loc, start.year);
          maxPeriods = 200;
        default:
          periodStart = startDateOnly;
          maxPeriods = 366 * 200;
      }
      var periodSafety = 0;
      var countReached = false;
      while (results.length < cap &&
          periodSafety < maxPeriods &&
          !countReached) {
        periodSafety++;
        if (periodStart.isAfter(startDateOnly) && pastUntil(periodStart)) {
          break;
        }
        if (rangeEndUtc != null) {
          final periodInstant = occurrenceOn(periodStart).toUtc();
          if (periodInstant.isAfter(rangeEndUtc.toUtc())) break;
        }
        final periodEnd = switch (rule.freq) {
          'WEEKLY' => tz.TZDateTime(
            loc,
            periodStart.year,
            periodStart.month,
            periodStart.day + 7,
          ),
          'MONTHLY' => tz.TZDateTime(
            loc,
            periodStart.year,
            periodStart.month + 1,
          ),
          'YEARLY' => tz.TZDateTime(loc, periodStart.year + 1),
          _ => tz.TZDateTime(
            loc,
            periodStart.year,
            periodStart.month,
            periodStart.day + 1,
          ),
        };
        final periodCandidates = <tz.TZDateTime>[];
        for (
          var day = periodStart;
          day.isBefore(periodEnd);
          day = tz.TZDateTime(loc, day.year, day.month, day.day + 1)
        ) {
          if (_calendarDayDiff(startDateOnly, day) < 0) continue;
          if (!_matchesDay(day, start, rule, wkstDart)) continue;
          periodCandidates.add(occurrenceOn(day));
        }
        periodCandidates.sort((a, b) => a.compareTo(b));
        final selected = <tz.TZDateTime>[];
        final selectedKeys = <int>{};
        for (final pos in rule.bySetPos) {
          if (pos == 0 || periodCandidates.isEmpty) continue;
          final index = pos > 0 ? pos - 1 : periodCandidates.length + pos;
          if (index < 0 || index >= periodCandidates.length) continue;
          final occ = periodCandidates[index];
          if (selectedKeys.add(occ.toUtc().millisecondsSinceEpoch)) {
            selected.add(occ);
          }
        }
        selected.sort((a, b) => a.compareTo(b));
        for (final occ in selected) {
          if (rule.count != null && matched >= rule.count!) {
            countReached = true;
            break;
          }
          if (occurrencePastUntil(occ)) {
            countReached = true;
            break;
          }
          matched++;
          if (rangeStartUtc != null &&
              occ.toUtc().isBefore(rangeStartUtc.toUtc())) {
            continue;
          }
          if (rangeEndUtc != null && occ.toUtc().isAfter(rangeEndUtc.toUtc())) {
            countReached = true;
            break;
          }
          if (excluded(occ)) continue;
          results.add(occ);
        }
        periodStart = periodEnd;
      }
      for (final rd in rdatesUtc) {
        final occ = tz.TZDateTime.from(rd.toUtc(), loc);
        if (untilInstant != null && occ.toUtc().isAfter(untilInstant)) continue;
        if (untilKey != null) {
          final key =
              '${occ.year.toString().padLeft(4, '0')}-${occ.month.toString().padLeft(2, '0')}-${occ.day.toString().padLeft(2, '0')}';
          if (key.compareTo(untilKey) > 0) continue;
        }
        if (rangeStartUtc != null &&
            occ.toUtc().isBefore(rangeStartUtc.toUtc())) {
          continue;
        }
        if (rangeEndUtc != null && occ.toUtc().isAfter(rangeEndUtc.toUtc())) {
          continue;
        }
        if (excluded(occ)) continue;
        if (!results.any(
          (r) =>
              r.toUtc().millisecondsSinceEpoch ==
              occ.toUtc().millisecondsSinceEpoch,
        )) {
          results.add(occ);
        }
      }
      results.sort((a, b) => a.compareTo(b));
      if (results.length > cap) {
        results.removeRange(cap, results.length);
      }
      return results.map((e) => e.toUtc()).toList();
    }
  }

  while (results.length < cap && safety < maxSafety) {
    safety++;
    if (rule.count != null && matched >= rule.count!) break;
    if (pastUntil(cursor)) break;
    if (rangeEndUtc != null) {
      final cursorInstant = allDay
          ? tz.TZDateTime(loc, cursor.year, cursor.month, cursor.day).toUtc()
          : tz.TZDateTime(
              loc,
              cursor.year,
              cursor.month,
              cursor.day,
              start.hour,
              start.minute,
              start.second,
              start.millisecond,
            ).toUtc();
      if (cursorInstant.isAfter(rangeEndUtc.toUtc())) break;
    }

    if (_matchesDay(cursor, start, rule, wkstDart)) {
      matched++;
      final occ = allDay
          ? tz.TZDateTime(loc, cursor.year, cursor.month, cursor.day)
          : tz.TZDateTime(
              loc,
              cursor.year,
              cursor.month,
              cursor.day,
              start.hour,
              start.minute,
              start.second,
              start.millisecond,
            );
      bool inRange = true;
      if (rangeStartUtc != null) {
        if (occ.toUtc().isBefore(rangeStartUtc.toUtc())) inRange = false;
      }
      if (inRange && !excluded(occ)) {
        results.add(occ);
      }
    }

    cursor = tz.TZDateTime(loc, cursor.year, cursor.month, cursor.day + 1);
  }

  for (final rd in rdatesUtc) {
    final occ = tz.TZDateTime.from(rd.toUtc(), loc);
    if (untilInstant != null && occ.toUtc().isAfter(untilInstant)) continue;
    if (untilKey != null) {
      final key =
          '${occ.year.toString().padLeft(4, '0')}-${occ.month.toString().padLeft(2, '0')}-${occ.day.toString().padLeft(2, '0')}';
      if (key.compareTo(untilKey) > 0) continue;
    }
    if (rangeStartUtc != null && occ.toUtc().isBefore(rangeStartUtc.toUtc())) {
      continue;
    }
    if (rangeEndUtc != null && occ.toUtc().isAfter(rangeEndUtc.toUtc())) {
      continue;
    }
    if (excluded(occ)) continue;
    if (!results.any(
      (r) =>
          r.toUtc().millisecondsSinceEpoch ==
          occ.toUtc().millisecondsSinceEpoch,
    )) {
      results.add(occ);
    }
  }

  results.sort((a, b) => a.compareTo(b));
  if (results.length > cap) {
    results.removeRange(cap, results.length);
  }

  return results.map((e) => e.toUtc()).toList();
}
