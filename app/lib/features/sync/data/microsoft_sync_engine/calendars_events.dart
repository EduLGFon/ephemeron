part of '../microsoft_sync_engine.dart';

// Two-way Microsoft Calendar push. Applies due local event outbox rows to
// Graph with the active account's token. No titles, notes, attendees, ids or
// tokens are ever logged; only status codes appear in diagnostics.

class MicrosoftEventPushResult {
  const MicrosoftEventPushResult({
    required this.pushed,
    required this.skipped,
    required this.authFailure,
    required this.followUps,
  });

  final int pushed;

  /// Local edits intentionally left for a follow-up instead of being sent.
  final int skipped;
  final bool authFailure;

  /// Short, non-sensitive descriptions of local edits that could not be
  /// represented on Graph and were deliberately left untouched locally.
  final List<String> followUps;
}

/// Microsoft Calendar writes use the existing 'event' outbox entity.
/// Google's entity filter is deliberately left untouched.
bool _isMicrosoftEntity(String entity) => entity == 'event';

class _FollowUpNeeded implements Exception {
  const _FollowUpNeeded(this.reason);
  final String reason;
}

class MicrosoftEventPushEngine {
  MicrosoftEventPushEngine(
    this._db,
    this._client,
    this.account, {
    DateTime? now,
  }) : _nowMs = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;

  final AppDatabase _db;
  final MicrosoftGraphRequestClient _client;
  final String account;
  final int _nowMs;
  final List<String> _followUps = <String>[];
  var _skipped = 0;
  bool _authFailure = false;

  static const int maxAttempts = 5;
  static const String _followUpPrefix = 'ms:event:followup:';

  Future<MicrosoftEventPushResult> pushPending() async {
    final ops =
        await (_db.select(_db.outbox)
              ..where(
                (o) =>
                    o.entity.equals('event') &
                    (o.nextTryAt.isNull() |
                        o.nextTryAt.isSmallerOrEqualValue(_nowMs)),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.createdAt)]))
            .get();
    var pushed = 0;
    for (final op in ops) {
      if (!_isMicrosoftEntity(op.entity)) continue;
      final event = await (_db.select(
        _db.events,
      )..where((e) => e.id.equals(op.entityId))).getSingleOrNull();
      if (event == null) {
        // A locally purged row has nothing left to push.
        await _removeOp(op.id);
        continue;
      }
      if (!_isOwned(event)) continue;
      final calendar = await (_db.select(
        _db.calendars,
      )..where((c) => c.id.equals(event.calendarId))).getSingleOrNull();
      final remoteCalendarId = calendar?.remoteId;
      if (calendar == null ||
          remoteCalendarId == null ||
          remoteCalendarId.isEmpty) {
        // No Graph calendar to write to. Keep local data and stop retrying a
        // request that can never be addressed.
        await _followUp(event.id, 'no remote calendar');
        await _removeOp(op.id);
        continue;
      }
      try {
        await _apply(event, remoteCalendarId, op);
        await _removeOp(op.id);
        pushed++;
      } on _FollowUpNeeded catch (e) {
        await _markDirty(event.id);
        await _followUp(event.id, e.reason);
        await _removeOp(op.id);
      } on UnsupportedRecurrenceException catch (_) {
        await _markDirty(event.id);
        await _followUp(event.id, 'unsupported recurrence');
        await _retry(op, 'unsupported recurrence');
      } on MicrosoftGraphException catch (e) {
        await _onGraphError(op, e);
      } on Exception catch (e) {
        debugPrint('[ms-sync] event push failed type=${e.runtimeType}');
        await _retry(op, 'sync failed');
      }
    }
    return MicrosoftEventPushResult(
      pushed: pushed,
      skipped: _skipped,
      authFailure: _authFailure,
      followUps: List<String>.unmodifiable(_followUps),
    );
  }

  bool _isOwned(Event event) {
    final owner = event.microsoftAccount?.trim().toLowerCase();
    return owner != null &&
        owner.isNotEmpty &&
        owner == account.trim().toLowerCase();
  }

  Future<void> _apply(Event event, String calendarId, OutboxData op) async {
    final base = '/me/calendars/${Uri.encodeComponent(calendarId)}/events';
    if (event.deletedAt != null || op.op == 'delete') {
      final remoteId = event.remoteId;
      if (event.recurringMasterId != null &&
          (remoteId == null || remoteId.isEmpty)) {
        // A local single-occurrence edit with no remote instance must not
        // turn into a delete of the whole series.
        throw const _FollowUpNeeded('occurrence without remote id');
      }
      if (remoteId != null && remoteId.isNotEmpty) {
        await _client.requestJson(
          'DELETE',
          '$base/${Uri.encodeComponent(remoteId)}',
        );
      }
      return;
    }

    final remoteId = event.remoteId;
    if (event.recurringMasterId != null &&
        (remoteId == null || remoteId.isEmpty)) {
      // A local edit of a single occurrence has no Graph instance to patch.
      // Creating one would turn the occurrence into a standalone event and
      // corrupt the series, so mirror the delete path: keep the local edit.
      throw const _FollowUpNeeded('occurrence without remote id');
    }
    final body = await _body(event);
    if (remoteId == null || remoteId.isEmpty) {
      final created = await _client.requestJson('POST', base, body: body);
      final id = created['id'] as String?;
      if (id == null || id.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed response');
      }
      await _writeRemote(event.id, id, _etagOf(created));
      return;
    }

    final path = '$base/${Uri.encodeComponent(remoteId)}';
    final updated = await _patchWithConflictRetry(path, body, event.remoteEtag);
    await _writeRemote(event.id, remoteId, _etagOf(updated));
  }

  /// PATCH with If-Match. On 412 refetch once and retry once with the fresh
  /// etag; a second 412 falls back to last-writer-wins (unconditional patch).
  Future<Map<String, dynamic>> _patchWithConflictRetry(
    String path,
    Map<String, dynamic> body,
    String? etag,
  ) async {
    try {
      return await _patch(path, body, etag: etag);
    } on MicrosoftGraphException catch (e) {
      if (e.status != 412) rethrow;
    }
    final fresh = await _client.requestJson('GET', path);
    try {
      return await _patch(path, body, etag: _etagOf(fresh));
    } on MicrosoftGraphException catch (e) {
      if (e.status != 412) rethrow;
    }
    return _patch(path, body);
  }

  Future<Map<String, dynamic>> _patch(
    String path,
    Map<String, dynamic> body, {
    String? etag,
  }) {
    return _client.requestJson(
      'PATCH',
      path,
      body: body,
      headers: etag == null || etag.isEmpty ? null : {'If-Match': etag},
    );
  }

  String? _etagOf(Map<String, dynamic> value) {
    final raw = value['@odata.etag'] ?? value['etag'];
    return raw is String && raw.isNotEmpty ? raw : null;
  }

  Future<Map<String, dynamic>> _body(Event event) async {
    final allDay = event.isAllDay;
    final start = _startOf(event);
    final end = _endOf(event, start);
    final body = <String, dynamic>{
      'subject': event.title,
      'body': {'contentType': 'text', 'content': event.notes ?? ''},
      'isAllDay': allDay,
      'start': _dateTimeValue(event, start, allDay),
      'end': _dateTimeValue(event, end, allDay, isEnd: true),
      'showAs': _showAs(event.transparency),
      'sensitivity': _sensitivity(event.visibility),
      'isReminderOn': _reminderMinutes(event) != null,
      'reminderMinutesBeforeStart': _reminderMinutes(event) ?? 0,
    };
    final location = event.location?.trim();
    if (location != null && location.isNotEmpty) {
      body['location'] = {'displayName': location};
    }
    final rrule = event.rrule;
    // Exceptions and single occurrences belong to a remote series; only the
    // local master carries the rule that Graph should receive.
    if (rrule != null && rrule.isNotEmpty && event.recurringMasterId == null) {
      body['recurrence'] = rruleToGraph(rrule, startDate: start);
    }
    if (event.recurringMasterId == null) {
      final attendees = await (_db.select(
        _db.eventAttendees,
      )..where((a) => a.eventId.equals(event.id))).get();
      if (attendees.isNotEmpty) {
        body['attendees'] = attendees
            .map(
              (a) => {
                'emailAddress': {'address': a.email},
                'type': 'required',
              },
            )
            .toList();
      }
    }
    return body;
  }

  DateTime _startOf(Event event) {
    final ms = event.startUtc;
    if (ms != null) {
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }
    final date = event.startDate;
    if (date != null) {
      return DateTime.tryParse('${date}T00:00:00Z')?.toUtc() ??
          DateTime.now().toUtc();
    }
    return DateTime.now().toUtc();
  }

  DateTime _endOf(Event event, DateTime start) {
    final ms = event.endUtc;
    if (ms != null) {
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }
    final date = event.endDate;
    if (date != null) {
      return DateTime.tryParse('${date}T00:00:00Z')?.toUtc() ??
          start.add(const Duration(hours: 1));
    }
    return start.add(const Duration(hours: 1));
  }

  Map<String, dynamic> _dateTimeValue(
    Event event,
    DateTime value,
    bool allDay, {
    bool isEnd = false,
  }) {
    final utc = value.toUtc();
    final date = isEnd ? event.endDate : event.startDate;
    final dateTime = allDay && date != null && date.length == 10
        ? date
        : '${_pad(utc.year, 4)}-${_pad(utc.month, 2)}-${_pad(utc.day, 2)}T'
              '${_pad(utc.hour, 2)}:${_pad(utc.minute, 2)}:${_pad(utc.second, 2)}';
    return {'dateTime': dateTime, 'timeZone': 'UTC'};
  }

  String _pad(int value, int width) => value.toString().padLeft(width, '0');

  String _showAs(String? transparency) => switch (transparency?.toLowerCase()) {
    'transparent' => 'free',
    'opaque' => 'busy',
    _ => 'busy',
  };

  String _sensitivity(String? visibility) =>
      switch (visibility?.toLowerCase()) {
        'private' => 'private',
        'confidential' => 'confidential',
        _ => 'normal',
      };

  int? _reminderMinutes(Event event) {
    final raw = event.reminders;
    if (raw != null && raw.isNotEmpty) {
      // Reminders are stored as a compact JSON int array, e.g. [10, 30].
      // Parse the first non-negative integer directly so no extra import is
      // needed inside this part file.
      final match = RegExp(r'-?[0-9]+').firstMatch(raw);
      if (match != null) {
        final minutes = int.tryParse(match.group(0)!);
        if (minutes != null && minutes >= 0) return minutes;
      }
    }
    return event.alarmPreset == null ? null : 0;
  }

  Future<void> _writeRemote(String eventId, String remoteId, String? etag) {
    return (_db.update(_db.events)..where((e) => e.id.equals(eventId))).write(
      EventsCompanion(
        remoteId: Value(remoteId),
        remoteEtag: Value(etag),
        dirty: const Value(false),
        updatedAt: Value(_nowMs),
      ),
    );
  }

  Future<void> _markDirty(String eventId) {
    return (_db.update(_db.events)..where((e) => e.id.equals(eventId))).write(
      const EventsCompanion(dirty: Value(true)),
    );
  }

  Future<void> _removeOp(String id) {
    return (_db.delete(_db.outbox)..where((o) => o.id.equals(id))).go();
  }

  Future<void> _followUp(String eventId, String reason) async {
    // Reason only: never log ids, titles, notes, attendees or tokens.
    debugPrint('[ms-sync] event push follow-up: $reason');
    _skipped++;
    if (_followUps.length < 20 && !_followUps.contains(reason)) {
      _followUps.add(reason);
    }
    await _db
        .into(_db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            key: '$_followUpPrefix$eventId',
            value: Value(reason),
            lastSyncAt: Value(_nowMs),
          ),
        );
  }

  Future<void> _onGraphError(OutboxData op, MicrosoftGraphException e) async {
    if (e.isUnauthorized || e.isForbidden) {
      _authFailure = true;
      await _retry(op, 'auth ${e.status}: reconnect Microsoft');
      return;
    }
    if (e.isRateLimited) {
      final wait = (e.retryAfterSec ?? 60) * 1000;
      await _scheduleRetry(op, wait, 'rate limited');
      return;
    }
    await _retry(op, 'graph ${e.status}');
  }

  Future<void> _retry(OutboxData op, String error) {
    final base = 5000 * (1 << op.attempts.clamp(0, 5));
    // Deterministic jitter keeps retries from aligning without importing
    // dart:math into a part file.
    final jitter = (op.createdAt.abs() % 1000).toInt();
    return _scheduleRetry(op, base + jitter, error);
  }

  Future<void> _scheduleRetry(OutboxData op, int waitMs, String error) {
    return (_db.update(_db.outbox)..where((o) => o.id.equals(op.id))).write(
      OutboxCompanion(
        attempts: Value(op.attempts + 1),
        nextTryAt: Value(_nowMs + waitMs),
        lastError: Value(error),
      ),
    );
  }
}

// RRULE <-> Microsoft Graph recurrence mapping.
//
// Only a documented subset is representable. Anything else throws so callers
// fail safe: a wrong recurrence must never be sent or stored as if it matched
// the user's rule. No content is logged here.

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

/// Normalized owner address from Graph, or null when Graph did not provide one.
String? _ownerEmailOf(MsCalendar c) {
  final address = c.owner?.address?.trim().toLowerCase();
  return address == null || address.isEmpty ? null : address;
}

extension on MicrosoftSyncEngine {
  String get _accountKey => account.trim().toLowerCase();

  bool _isOwnAccount(String? value) =>
      value != null && value.trim().toLowerCase() == _accountKey;

  /// A calendar is shared for reader/403 purposes when Graph flags it or when
  /// its owner differs from the active account. The owner check covers missing
  /// or false `isSharedWithMe` flags.
  bool _isSharedCalendar(MsCalendar c) {
    final owner = _ownerEmailOf(c);
    return c.isSharedWithMe || (owner != null && owner != _accountKey);
  }

  Calendar _newestCalendarRow(List<Calendar> rows) {
    rows.sort((a, b) {
      final byUpdated = b.updatedAt.compareTo(a.updatedAt);
      return byUpdated != 0 ? byUpdated : a.id.compareTo(b.id);
    });
    return rows.first;
  }

  Future<({int count, Map<String, String> idsByRemote})> _syncCalendars(
    List<MsCalendar> calendars,
    int now,
  ) async {
    final calendarIdByRemote = <String, String>{};
    var calendarCount = 0;
    for (final c in calendars) {
      final remoteId = c.id;
      if (remoteId.isEmpty) continue;
      final ownerEmail = _ownerEmailOf(c);
      final ownerDiffers = ownerEmail != null && ownerEmail != _accountKey;
      final isShared = _isSharedCalendar(c);
      final ownRow = await _ownCalendarRow(remoteId);
      Calendar? sharedRow;
      var existing = ownRow;
      // SECURITY: a shared calendar is one logical calendar readable by several
      // accounts. Prefer the row stamped with the true Graph owner, then the
      // active account's own row, and only then any shared row. Only shared
      // calendars are deduped, so unrelated accounts with identical remote ids
      // stay isolated.
      if (ownerDiffers) {
        sharedRow = await _sharedCalendarRow(
          remoteId,
          preferredOwner: ownerEmail,
        );
        existing = sharedRow ?? ownRow;
      } else if (existing == null && isShared) {
        sharedRow = await _sharedCalendarRow(remoteId);
        existing = sharedRow;
      }
      if (existing == null) {
        final id = 'mscal_${account}_$remoteId';
        await _db
            .into(_db.calendars)
            .insert(
              CalendarsCompanion.insert(
                id: id,
                remoteId: Value(remoteId),
                name: c.name.isEmpty ? remoteId : c.name,
                color: Value(c.hexColor),
                source: const Value('microsoft'),
                // A delegate's copy carries the true owner address from Graph.
                microsoftAccount: Value(ownerEmail ?? account),
                readOnly: Value(!c.canEdit),
                enabled: const Value(true),
                createdAt: now,
                updatedAt: now,
              ),
            );
        calendarIdByRemote[remoteId] = id;
        calendarCount++;
        continue;
      }
      final row = existing;
      final owner = ownerEmail ?? row.microsoftAccount ?? account;
      await (_db.update(
        _db.calendars,
      )..where((t) => t.id.equals(row.id))).write(
        CalendarsCompanion(
          name: Value(c.name.isEmpty ? row.name : c.name),
          color: Value(c.hexColor ?? row.color),
          readOnly: Value(!c.canEdit),
          dirty: const Value(false),
          updatedAt: Value(now),
          // Graph's owner wins; otherwise keep the existing owner stamp.
          microsoftAccount: ownerEmail != null
              ? Value(ownerEmail)
              : (ownRow != null ? Value(account) : const Value.absent()),
          // A remote row reappeared in a complete listing, so revive a
          // reconciliation tombstone. Only rows matched by remote id reach this
          // path; local-only rows (null remoteId) are never updated here.
          deletedAt: const Value(null),
        ),
      );
      final canPull = isShared
          ? await _claimSharedReader(remoteId, owner)
          : true;
      if (canPull) calendarIdByRemote[remoteId] = row.id;
    }
    return (count: calendarCount, idsByRemote: calendarIdByRemote);
  }

  /// Finds the active account's row for [remoteId], ignoring email case.
  Future<Calendar?> _ownCalendarRow(String remoteId) async {
    final rows =
        await (_db.select(_db.calendars)..where(
              (t) => t.source.equals('microsoft') & t.remoteId.equals(remoteId),
            ))
            .get();
    final own = rows.where((r) => _isOwnAccount(r.microsoftAccount)).toList();
    if (own.isEmpty) return null;
    return _newestCalendarRow(own);
  }

  /// Finds a live local Microsoft calendar row for [remoteId] owned by another
  /// account, used to dedupe shared calendars across accounts. Soft-deleted rows
  /// are ignored. [preferredOwner] wins when present; legacy duplicates fall
  /// back to the newest `updatedAt`, then id, for determinism.
  Future<Calendar?> _sharedCalendarRow(
    String remoteId, {
    String? preferredOwner,
  }) async {
    final rows =
        await (_db.select(_db.calendars)..where(
              (t) =>
                  t.source.equals('microsoft') &
                  t.remoteId.equals(remoteId) &
                  t.microsoftAccount.isNotNull() &
                  t.deletedAt.isNull(),
            ))
            .get();
    final shared = rows.where((r) {
      final owner = r.microsoftAccount?.trim().toLowerCase();
      return owner != null && owner.isNotEmpty && owner != _accountKey;
    }).toList();
    if (shared.isEmpty) return null;
    if (preferredOwner != null) {
      final preferred = shared
          .where(
            (r) => r.microsoftAccount!.trim().toLowerCase() == preferredOwner,
          )
          .toList();
      if (preferred.isNotEmpty) return _newestCalendarRow(preferred);
    }
    return _newestCalendarRow(shared);
  }

  /// Decides which signed-in account pulls events for a shared calendar.
  ///
  /// The owner pulls whenever it is signed in. When the owner is absent, one
  /// reader is recorded in syncState so a second account does not pull the same
  /// calendar twice. A reader that is no longer signed in can be replaced.
  /// When the caller did not provide the account list this fails open and lets
  /// the active account pull, so shared events are not stranded. Production
  /// always passes the list.
  Future<bool> _claimSharedReader(String remoteId, String owner) async {
    final signedIn = _signedInAccounts;
    if (signedIn == null) return true;
    final ownerKey = owner.trim().toLowerCase();
    if (signedIn.contains(ownerKey)) return _accountKey == ownerKey;
    final key = 'ms:cal:reader:$remoteId';
    final reader = (await _syncValue(key))?.trim().toLowerCase();
    if (reader == _accountKey) return true;
    if (reader != null && signedIn.contains(reader)) return false;
    await _setSyncValue(key, _accountKey);
    return true;
  }

  Future<String?> _syncValue(String key) async {
    final row = await (_db.select(
      _db.syncState,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _setSyncValue(String key, String value) async {
    await _db
        .into(_db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            key: key,
            value: Value(value),
            lastSyncAt: Value(DateTime.now().toUtc().millisecondsSinceEpoch),
          ),
        );
  }

  Future<int> _syncEvents(
    List<MsCalendar> calendars,
    Map<String, String> calendarIdByRemote,
  ) async {
    // Local changes go first so a pull in the same run cannot mask them.
    await _pushEvents();
    var eventCount = 0;
    for (final cal in calendars) {
      final localCalId = calendarIdByRemote[cal.id];
      if (localCalId == null) continue;
      final calRow = await (_db.select(
        _db.calendars,
      )..where((t) => t.id.equals(localCalId))).getSingleOrNull();
      // Keep events stamped with the original calendar owner so a shared
      // calendar pulled by a delegate does not duplicate them per account.
      final eventOwner = calRow?.microsoftAccount ?? account;
      late final List<MsEvent> events;
      try {
        events = await _client.calendarView(
          _windowStart,
          _windowEnd,
          calendarId: cal.id,
        );
      } on MicrosoftGraphException catch (e) {
        // One inaccessible/broken calendar must not abort the others or the
        // To Do sync. Status only: no titles, ids or notes are logged.
        if (e.isUnauthorized || (e.isForbidden && _isSharedCalendar(cal))) {
          _authFailure = true;
        }
        debugPrint('[ms-sync] calendarView failed status=${e.status}');
        continue;
      } on Exception catch (e) {
        debugPrint('[ms-sync] calendarView failed type=${e.runtimeType}');
        continue;
      }
      final remoteEventIds = {
        for (final e in events)
          if (e.id.isNotEmpty) e.id,
      };

      // Masters and single instances first, so an exception can resolve its
      // local master even when Graph returns it in another page/order.
      for (final e in events) {
        final kind = e.type?.toLowerCase();
        if (kind == 'occurrence' || kind == 'exception') continue;
        if (await _storeRemoteEvent(e, localCalId, eventOwner)) eventCount++;
      }
      // Graph exceptions are edits of an occurrence, not standalone events.
      // Ordinary occurrences are deliberately never stored as rows.
      for (final e in events) {
        if (e.type?.toLowerCase() != 'exception') continue;
        final masterRemoteId = e.seriesMasterId;
        if (masterRemoteId == null || masterRemoteId.isEmpty) continue;
        var localMasterId = await _localEventIdByRemote(
          localCalId,
          masterRemoteId,
        );
        if (localMasterId == null && _client is MicrosoftGraphRequestClient) {
          localMasterId = await _fetchAndStoreMaster(
            cal.id,
            masterRemoteId,
            localCalId,
            eventOwner,
          );
        }
        if (localMasterId == null) {
          await _recordEventFollowUp(e.id, 'series master unavailable');
          continue;
        }
        final originalStart =
            e.start?.utc?.millisecondsSinceEpoch ??
            e.end?.utc?.millisecondsSinceEpoch;
        if (await _storeRemoteEvent(
          e,
          localCalId,
          eventOwner,
          masterId: localMasterId,
          originalStartMs: originalStart,
        )) {
          eventCount++;
        }
      }
      // Reconcile only after a complete, successful fetch for this calendar.
      await _reconcileDeletedEvents(
        localCalId,
        remoteEventIds,
        DateTime.now().toUtc().millisecondsSinceEpoch,
      );
    }
    return eventCount;
  }

  /// Pushes local Microsoft event edits before this pull loop. A client used
  /// only for reads (for example a test fake) simply has nothing to push.
  Future<void> _pushEvents() async {
    final requestClient = _client;
    if (requestClient is! MicrosoftGraphRequestClient) return;
    final result = await MicrosoftEventPushEngine(
      _db,
      requestClient as MicrosoftGraphRequestClient,
      account,
    ).pushPending();
    if (result.authFailure) _authFailure = true;
    // Reasons are generic; ids and content stay out of diagnostics.
    for (final reason in result.followUps) {
      debugPrint('[ms-sync] event follow-up: $reason');
    }
  }

  Future<String?> _localEventIdByRemote(
    String localCalId,
    String remoteId,
  ) async {
    final row =
        await (_db.select(_db.events)..where(
              (t) =>
                  t.calendarId.equals(localCalId) & t.remoteId.equals(remoteId),
            ))
            .getSingleOrNull();
    return row?.id;
  }

  /// Fetches a series master that was absent from calendarView (which can
  /// return only occurrences) and stores it once.
  Future<String?> _fetchAndStoreMaster(
    String remoteCalId,
    String masterRemoteId,
    String localCalId,
    String eventOwner,
  ) async {
    try {
      final path =
          '/me/calendars/${Uri.encodeComponent(remoteCalId)}/events/'
          '${Uri.encodeComponent(masterRemoteId)}';
      final map = await (_client as MicrosoftGraphRequestClient).requestJson(
        'GET',
        path,
      );
      final master = MsEvent.fromMap(map);
      if (master.id.isEmpty) return null;
      await _storeRemoteEvent(master, localCalId, eventOwner);
      return await _localEventIdByRemote(localCalId, master.id);
    } on MicrosoftGraphException catch (e) {
      debugPrint('[ms-sync] series fetch failed status=${e.status}');
      return null;
    } on Exception catch (e) {
      debugPrint('[ms-sync] series fetch failed type=${e.runtimeType}');
      return null;
    }
  }

  /// Upserts one remote event. Returns true when a row was written.
  ///
  /// Dirty local rows are never overwritten, local-only rows are never
  /// matched, and local-only fields are preserved on update.
  Future<bool> _storeRemoteEvent(
    MsEvent e,
    String localCalId,
    String eventOwner, {
    String? masterId,
    int? originalStartMs,
  }) async {
    final remoteId = e.id;
    if (remoteId.isEmpty) return false;
    final existing =
        await (_db.select(_db.events)..where(
              (t) =>
                  t.calendarId.equals(localCalId) & t.remoteId.equals(remoteId),
            ))
            .getSingleOrNull();
    if (existing != null && existing.dirty) return false;

    String? rrule;
    final recurrence = e.recurrence;
    if (recurrence != null) {
      try {
        rrule = graphToRrule(recurrence);
      } on UnsupportedRecurrenceException {
        // Fail safe: never persist a wrong rule. Protect an existing local
        // row from reconciliation and report the limitation.
        if (existing != null) {
          await (_db.update(_db.events)..where((t) => t.id.equals(existing.id)))
              .write(const EventsCompanion(dirty: Value(true)));
        }
        await _recordEventFollowUp(remoteId, 'unsupported recurrence');
        return false;
      }
    }
    final isAllDay = e.isAllDay;
    final startUtc = e.start?.utc;
    final endUtc = e.end?.utc;
    final startDate = isAllDay && startUtc != null ? _dateStr(startUtc) : null;
    final endDate = isAllDay && endUtc != null ? _dateStr(endUtc) : null;
    final title = e.subject ?? '';
    final status = e.isCancelled ? 'cancelled' : 'confirmed';
    final location = e.location?.displayName;
    final notes = e.bodyPreview;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    if (existing == null) {
      await _db
          .into(_db.events)
          .insert(
            EventsCompanion.insert(
              id: 'msevt_${eventOwner}_$remoteId',
              calendarId: localCalId,
              title: Value(title),
              notes: Value(notes),
              location: Value(location),
              startUtc: Value(
                isAllDay ? null : startUtc?.millisecondsSinceEpoch,
              ),
              endUtc: Value(isAllDay ? null : endUtc?.millisecondsSinceEpoch),
              startDate: Value(startDate),
              endDate: Value(endDate),
              isAllDay: Value(isAllDay),
              status: Value(status),
              meetUrl: Value(e.onlineMeetingUrl),
              rrule: Value(rrule),
              recurringMasterId: Value(masterId),
              originalStart: Value(originalStartMs),
              microsoftAccount: Value(eventOwner),
              remoteId: Value(remoteId),
              dirty: const Value(false),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
      return true;
    }
    await (_db.update(
      _db.events,
    )..where((t) => t.id.equals(existing.id))).write(
      EventsCompanion(
        calendarId: Value(localCalId),
        title: Value(title),
        notes: Value(notes ?? existing.notes),
        location: Value(location ?? existing.location),
        startUtc: Value(isAllDay ? null : startUtc?.millisecondsSinceEpoch),
        endUtc: Value(isAllDay ? null : endUtc?.millisecondsSinceEpoch),
        startDate: Value(startDate),
        endDate: Value(endDate),
        isAllDay: Value(isAllDay),
        status: Value(status),
        meetUrl: Value(e.onlineMeetingUrl ?? existing.meetUrl),
        microsoftAccount: Value(eventOwner),
        remoteId: Value(remoteId),
        rrule: Value(rrule),
        recurringMasterId: Value(masterId),
        originalStart: Value(originalStartMs ?? existing.originalStart),
        dirty: const Value(false),
        // A remote row reappeared in a complete calendarView, so revive a
        // reconciliation tombstone.
        deletedAt: const Value(null),
        updatedAt: Value(nowMs),
        // Preserve local-only fields.
        alarmPreset: Value(existing.alarmPreset),
        reminders: Value(existing.reminders),
        visibility: Value(existing.visibility),
        transparency: Value(existing.transparency),
        createMeet: Value(existing.createMeet),
        colorId: Value(existing.colorId),
        tzId: Value(existing.tzId),
      ),
    );
    return true;
  }

  /// Records a durable, generic limitation note. [remoteId] is a key only;
  /// it is never printed or included in the value.
  Future<void> _recordEventFollowUp(String remoteId, String reason) async {
    await _db
        .into(_db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            key: 'ms:event:followup:$remoteId',
            value: Value(reason),
            lastSyncAt: Value(DateTime.now().toUtc().millisecondsSinceEpoch),
          ),
        );
  }
}
