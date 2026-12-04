// RRULE <-> Microsoft Graph recurrence mapping.
//
// Only a documented subset is representable. Anything else throws so callers
// fail safe: a wrong recurrence must never be sent or stored as if it matched
// the user's rule. No content is logged here.
part of '../microsoft_sync_engine.dart';

/// A rule or Graph recurrence that cannot be mapped losslessly.
class UnsupportedRecurrenceException implements Exception {
  const UnsupportedRecurrenceException(this.reason);

  final String reason;

  @override
  String toString() => 'UnsupportedRecurrenceException($reason)';
}

const List<String> _rfcDays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const List<String> _graphDays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
const List<String> _months = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];

Map<String, String> _parts(String rrule) {
  final out = <String, String>{};
  for (final part in rrule.split(';')) {
    final at = part.indexOf('=');
    if (at <= 0) continue;
    out[part.substring(0, at).toUpperCase()] = part.substring(at + 1);
  }
  return out;
}

int? _intOf(String? value) {
  if (value == null || value.isEmpty) return null;
  return int.tryParse(value);
}

String _pad(int value, int width) => value.toString().padLeft(width, '0');

String _dateOnly(String value) {
  final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length < 8) {
    throw const UnsupportedRecurrenceException('invalid UNTIL');
  }
  return '${digits.substring(0, 4)}-${digits.substring(4, 6)}-${digits.substring(6, 8)}';
}

String _graphDay(String rfcDay) {
  final index = _rfcDays.indexOf(rfcDay.toUpperCase());
  if (index < 0) {
    throw UnsupportedRecurrenceException('BYDAY $rfcDay');
  }
  return _graphDays[index];
}

String _rfcDay(String graphDay) {
  final index = _graphDays.indexOf(graphDay.toLowerCase());
  if (index < 0) {
    throw UnsupportedRecurrenceException('daysOfWeek $graphDay');
  }
  return _rfcDays[index];
}

String? _wkstToGraph(String? wkst) {
  if (wkst == null) return null;
  return _graphDay(wkst);
}

int _monthNumber(String? name) {
  if (name == null) throw const UnsupportedRecurrenceException('month');
  final index = _months.indexOf(name.toLowerCase());
  if (index < 0) {
    throw UnsupportedRecurrenceException('month $name');
  }
  return index + 1;
}

({String index, String day})? _ordinalDay(List<String> byDay) {
  if (byDay.length != 1) return null;
  final token = byDay.single.trim().toUpperCase();
  final match = RegExp(r'^([+-]?\d+)?([A-Z]{2})$').firstMatch(token);
  if (match == null) {
    throw UnsupportedRecurrenceException('BYDAY $token');
  }
  final rawIndex = match.group(1);
  if (rawIndex == null) return null;
  final value = int.tryParse(rawIndex);
  if (value == null || value == 0 || value.abs() > 4) {
    throw UnsupportedRecurrenceException('BYDAY ordinal $token');
  }
  final index = value == -1
      ? 'last'
      : switch (value) {
          1 => 'first',
          2 => 'second',
          3 => 'third',
          4 => 'fourth',
          _ => throw UnsupportedRecurrenceException('BYDAY ordinal $token'),
        };
  return (index: index, day: match.group(2)!);
}

String _ordinalToken(String? index, String day) {
  final value = switch (index?.toLowerCase()) {
    'first' => '1',
    'second' => '2',
    'third' => '3',
    'fourth' => '4',
    'last' => '-1',
    _ => throw UnsupportedRecurrenceException('index ${index ?? ''}'),
  };
  return '$value$day';
}

int _absoluteDay(int raw) {
  // Graph has no relative-day-of-month pattern. A negative BYMONTHDAY
  // (for example the last day) cannot be sent without changing the rule.
  if (raw < 1 || raw > 31) {
    throw UnsupportedRecurrenceException('BYMONTHDAY $raw');
  }
  return raw;
}

/// Converts an RRULE into a Graph `recurrence` value.
///
/// [startDate] supplies the implied day/month for rules that omit
/// BYMONTHDAY/BYMONTH, because Graph requires explicit absolute values.
Map<String, dynamic> rruleToGraph(String rrule, {required DateTime startDate}) {
  final parts = _parts(rrule);
  final freq = parts['FREQ']?.toUpperCase();
  final interval = _intOf(parts['INTERVAL']) ?? 1;
  if (interval < 1) {
    throw const UnsupportedRecurrenceException('INTERVAL');
  }
  final byDay = (parts['BYDAY'] ?? '')
      .split(',')
      .where((d) => d.isNotEmpty)
      .toList();
  final byMonthDay = _intOf(parts['BYMONTHDAY']);
  final byMonth = _intOf(parts['BYMONTH']);
  final count = _intOf(parts['COUNT']);
  final until = parts['UNTIL'];
  if (count != null && count < 1) {
    throw const UnsupportedRecurrenceException('COUNT');
  }

  late final Map<String, dynamic> pattern;
  switch (freq) {
    case 'DAILY':
      // A daily pattern has no BYDAY in Graph. A subset of weekdays cannot be
      // represented without changing the meaning, so it is rejected.
      if (byDay.isNotEmpty && byDay.length != 7) {
        throw const UnsupportedRecurrenceException('daily BYDAY');
      }
      pattern = {'type': 'daily', 'interval': interval};
    case 'WEEKLY':
      final days = byDay.isEmpty
          ? [_rfcDays[startDate.toUtc().weekday - 1]]
          : byDay.map(_graphDay).toList();
      pattern = {'type': 'weekly', 'interval': interval, 'daysOfWeek': days};
      final wkst = _wkstToGraph(parts['WKST']);
      if (wkst != null) pattern['firstDayOfWeek'] = wkst;
    case 'MONTHLY':
      final ordinal = _ordinalDay(byDay);
      if (ordinal != null) {
        pattern = {
          'type': 'relativeMonthly',
          'interval': interval,
          'daysOfWeek': [_graphDay(ordinal.day)],
          'index': ordinal.index,
        };
      } else if (byMonthDay != null) {
        pattern = {
          'type': 'absoluteMonthly',
          'interval': interval,
          'dayOfMonth': _absoluteDay(byMonthDay),
        };
      } else if (byDay.isNotEmpty) {
        throw const UnsupportedRecurrenceException(
          'monthly BYDAY without ordinal',
        );
      } else {
        pattern = {
          'type': 'absoluteMonthly',
          'interval': interval,
          'dayOfMonth': startDate.toUtc().day,
        };
      }
    case 'YEARLY':
      final month = byMonth ?? startDate.toUtc().month;
      if (month < 1 || month > 12) {
        throw UnsupportedRecurrenceException('BYMONTH $month');
      }
      final monthName = _months[month - 1];
      final ordinal = _ordinalDay(byDay);
      if (ordinal != null) {
        pattern = {
          'type': 'relativeYearly',
          'interval': interval,
          'month': monthName,
          'daysOfWeek': [_graphDay(ordinal.day)],
          'index': ordinal.index,
        };
      } else if (byMonthDay != null) {
        pattern = {
          'type': 'absoluteYearly',
          'interval': interval,
          'month': monthName,
          'dayOfMonth': _absoluteDay(byMonthDay),
        };
      } else if (byDay.isNotEmpty) {
        throw const UnsupportedRecurrenceException(
          'yearly BYDAY without ordinal',
        );
      } else {
        pattern = {
          'type': 'absoluteYearly',
          'interval': interval,
          'month': monthName,
          'dayOfMonth': startDate.toUtc().day,
        };
      }
    default:
      throw UnsupportedRecurrenceException('FREQ ${freq ?? ''}');
  }

  late final Map<String, dynamic> range;
  if (count != null) {
    range = {'type': 'numbered', 'numberOfOccurrences': count};
  } else if (until != null && until.isNotEmpty) {
    range = {'type': 'endDate', 'endDate': _dateOnly(until)};
  } else {
    range = {'type': 'noEnd'};
  }
  return {'pattern': pattern, 'range': range};
}

/// Converts a Graph recurrence into an RRULE supported by the local engine.
///
/// Returns null when Graph did not supply a pattern. Unknown patterns throw.
String? graphToRrule(MsRecurrence? recurrence) {
  final pattern = recurrence?.pattern;
  if (pattern == null) return null;
  final type = pattern.type?.toLowerCase();
  final interval = pattern.interval ?? 1;
  if (interval < 1) {
    throw const UnsupportedRecurrenceException('interval');
  }
  final parts = <String>[];
  switch (type) {
    case 'daily':
      parts.add('FREQ=DAILY');
    case 'weekly':
      parts.add('FREQ=WEEKLY');
      if (pattern.daysOfWeek.isNotEmpty) {
        parts.add('BYDAY=${pattern.daysOfWeek.map(_rfcDay).join(',')}');
      }
      if (pattern.firstDayOfWeek != null) {
        parts.add('WKST=${_rfcDay(pattern.firstDayOfWeek!)}');
      }
    case 'absolutemonthly':
      parts.add('FREQ=MONTHLY');
      if (pattern.dayOfMonth == null) {
        throw const UnsupportedRecurrenceException('dayOfMonth');
      }
      parts.add('BYMONTHDAY=${pattern.dayOfMonth}');
    case 'relativemonthly':
      parts.add('FREQ=MONTHLY');
      if (pattern.daysOfWeek.isEmpty) {
        throw const UnsupportedRecurrenceException('daysOfWeek');
      }
      parts.add(
        'BYDAY=${_ordinalToken(pattern.index, _rfcDay(pattern.daysOfWeek.first))}',
      );
    case 'absoluteyearly':
      parts.add('FREQ=YEARLY');
      parts.add('BYMONTH=${_monthNumber(pattern.month)}');
      if (pattern.dayOfMonth == null) {
        throw const UnsupportedRecurrenceException('dayOfMonth');
      }
      parts.add('BYMONTHDAY=${pattern.dayOfMonth}');
    case 'relativeyearly':
      parts.add('FREQ=YEARLY');
      parts.add('BYMONTH=${_monthNumber(pattern.month)}');
      if (pattern.daysOfWeek.isEmpty) {
        throw const UnsupportedRecurrenceException('daysOfWeek');
      }
      parts.add(
        'BYDAY=${_ordinalToken(pattern.index, _rfcDay(pattern.daysOfWeek.first))}',
      );
    default:
      throw UnsupportedRecurrenceException('Graph type ${type ?? ''}');
  }
  if (interval != 1) parts.insert(1, 'INTERVAL=$interval');
  final range = recurrence!.range;
  switch (range?.type?.toLowerCase()) {
    case 'numbered':
      if (range!.numberOfOccurrences == null) {
        throw const UnsupportedRecurrenceException('numberOfOccurrences');
      }
      parts.add('COUNT=${range.numberOfOccurrences}');
    case 'endDate':
      final end = range!.endDate;
      if (end == null) throw const UnsupportedRecurrenceException('endDate');
      parts.add('UNTIL=${_dateOnly(end).replaceAll('-', '')}');
    case null:
    case 'noend':
    case 'no_end':
      break;
    default:
      throw UnsupportedRecurrenceException('range ${range!.type}');
  }
  return parts.join(';');
}

/// Parses a raw Graph `recurrence` value from requestJson into the domain type.
MsRecurrence recurrenceFromMap(Object? value) => value is Map<String, dynamic>
    ? MsRecurrence.fromMap(value)
    : const MsRecurrence();

String formatGraphDate(DateTime utc) =>
    '${_pad(utc.year, 4)}-${_pad(utc.month, 2)}-${_pad(utc.day, 2)}';
