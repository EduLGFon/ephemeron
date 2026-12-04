// Two-way Microsoft Calendar push. Applies due local event outbox rows to
// Graph with the active account's token. No titles, notes, attendees, ids or
// tokens are ever logged; only status codes appear in diagnostics.
part of '../microsoft_sync_engine.dart';

class MicrosoftEventPushResult {
  const MicrosoftEventPushResult({
    required this.pushed,
    required this.authFailure,
    required this.followUps,
  });

  final int pushed;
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

    final body = await _body(event);
    final remoteId = event.remoteId;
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
