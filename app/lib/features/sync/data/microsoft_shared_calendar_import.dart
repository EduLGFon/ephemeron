// Manual import of another user's shared Microsoft calendars.
//
// Lists `/users/{owner}/calendars` (requires the Calendars.Read.Shared grant)
// and imports the selected calendars plus a bounded event window. Imported
// rows are stamped with the Graph owner address and `shared=true` so the
// own-account pull and deletion reconciliation leave them alone.
//
// Errors never include the owner address: failures are classified by status
// only (401/403 auth, 404 not found) and transient 429/5xx failures reuse
// the typed retry inside the Graph client.
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../../data/drift/app_database.dart';
import '../../../domain/microsoft/microsoft_graph_models.dart';
import 'microsoft_graph_client.dart';

enum SharedCalendarImportFailure { auth, notFound }

class SharedCalendarImportException implements Exception {
  SharedCalendarImportException(this.kind);

  final SharedCalendarImportFailure kind;

  @override
  String toString() => 'SharedCalendarImportException($kind)';
}

class SharedCalendarImportResult {
  const SharedCalendarImportResult({
    required this.calendars,
    required this.events,
  });

  final int calendars;
  final int events;
}

/// Imports calendars shared by another Microsoft account.
class MicrosoftSharedCalendarImport {
  const MicrosoftSharedCalendarImport._();

  static const int defaultWindowPastDays = 30;
  static const int defaultWindowFutureDays = 90;
  static const int _maxPages = 50;

  static const String _calendarSelect =
      'id,name,color,hexColor,isDefaultCalendar,isSharedWithMe,canEdit,owner';
  static const String _eventSelect =
      'id,subject,bodyPreview,start,end,isAllDay,location,showAs,isCancelled,'
      'seriesMasterId,type,recurrence,onlineMeetingUrl,attendees,organizer,'
      'lastModifiedDateTime';

  /// Matches the own-account pull: Graph returns start/end converted to UTC
  /// and labelled `timeZone: UTC`, so the wall-clock maps to the right
  /// instant without a Windows-timezone database on the client.
  static const Map<String, String> utcPreferHeader = {
    'Prefer': 'outlook.timezone="UTC"',
  };

  /// Normalized owner address used for stamps and stable local ids.
  static String normalizeOwner(String owner) => owner.trim().toLowerCase();

  /// Stable local id for an imported shared calendar. The `msscal_` prefix
  /// never collides with own-account ids (`mscal_<account>_<remoteId>`).
  static String localCalendarId(String owner, String remoteId) =>
      'msscal_${normalizeOwner(owner)}_$remoteId';

  static DateTime defaultWindowStart(DateTime nowUtc) =>
      nowUtc.toUtc().subtract(const Duration(days: defaultWindowPastDays));

  static DateTime defaultWindowEnd(DateTime nowUtc) =>
      nowUtc.toUtc().add(const Duration(days: defaultWindowFutureDays));

  /// Lists the calendars owned by [owner] via `/users/{owner}/calendars`.
  ///
  /// When [activeAccount] matches [owner] (case-insensitive trim) the lookup
  /// is a self-import and returns an empty list without a Graph call, so the
  /// screen can never stamp an own-account calendar `shared`.
  ///
  /// Throws [SharedCalendarImportException] with [SharedCalendarImportFailure.auth]
  /// on 401/403 and [SharedCalendarImportFailure.notFound] on 404. Other
  /// failures propagate as [MicrosoftGraphException] after the client's
  /// bounded retry.
  /// True when [owner] is the signed-in account (case-insensitive trim).
  /// Self-import would stamp an own-account row `shared`, so callers must
  /// validate first; [importCalendars] and [listOwnerCalendars] no-op.
  static bool isSelfImport(String owner, String? activeAccount) {
    if (activeAccount == null) return false;
    final active = normalizeOwner(activeAccount);
    if (active.isEmpty) return false;
    return normalizeOwner(owner) == active;
  }

  static Future<List<MsCalendar>> listOwnerCalendars(
    MicrosoftGraphRequestClient client,
    String owner, {
    String? nextLink,
    String? activeAccount,
  }) async {
    final normalized = normalizeOwner(owner);
    if (normalized.isEmpty) {
      throw ArgumentError('owner must not be empty');
    }
    if (isSelfImport(normalized, activeAccount)) {
      return const [];
    }
    final initial =
        nextLink ??
        '/users/${Uri.encodeComponent(normalized)}/calendars'
            '?\$select=${Uri.encodeComponent(_calendarSelect)}';
    return _paginateCalendars(client, initial);
  }

  /// Imports [selected] calendars owned by [owner] plus their events inside
  /// the bounded window. Re-import matches existing rows by remote id and
  /// updates them; it never creates duplicates. When [activeAccount] matches
  /// [owner] the import is a self-import and returns an empty result without
  /// writing any rows.
  static Future<SharedCalendarImportResult> importCalendars({
    required AppDatabase db,
    required MicrosoftGraphRequestClient client,
    required String owner,
    required List<MsCalendar> selected,
    DateTime? windowStart,
    DateTime? windowEnd,
    String? activeAccount,
  }) async {
    final normalized = normalizeOwner(owner);
    if (normalized.isEmpty) {
      throw ArgumentError('owner must not be empty');
    }
    // Self-import guard: never stamp an own-account row shared. Returns an
    // empty result without touching the database.
    if (isSelfImport(normalized, activeAccount)) {
      return const SharedCalendarImportResult(calendars: 0, events: 0);
    }
    final now = DateTime.now().toUtc();
    final start = (windowStart ?? defaultWindowStart(now)).toUtc();
    final end = (windowEnd ?? defaultWindowEnd(now)).toUtc();
    final nowMs = now.millisecondsSinceEpoch;

    var calendarCount = 0;
    var eventCount = 0;
    for (final calendar in selected) {
      final remoteId = calendar.id;
      if (remoteId.isEmpty) continue;
      final localId = await _upsertCalendar(
        db,
        calendar,
        owner: normalized,
        localId: localCalendarId(normalized, remoteId),
        nowMs: nowMs,
      );
      calendarCount++;
      eventCount += await _importEvents(
        db,
        client,
        owner: normalized,
        remoteId: remoteId,
        localCalendarId: localId,
        windowStart: start,
        windowEnd: end,
      );
    }
    return SharedCalendarImportResult(
      calendars: calendarCount,
      events: eventCount,
    );
  }

  static Future<List<MsCalendar>> _paginateCalendars(
    MicrosoftGraphRequestClient client,
    String initial,
  ) async {
    final all = <MsCalendar>[];
    String? next = initial;
    var pages = 0;
    while (next != null && pages < _maxPages) {
      final body = await _get(client, next);
      final value = body['value'];
      if (value is List) {
        all.addAll(
          value.whereType<Map<String, dynamic>>().map(MsCalendar.fromMap),
        );
      }
      final link = body['@odata.nextLink'];
      next = link is String && link.isNotEmpty ? link : null;
      pages++;
    }
    if (next != null) {
      throw MicrosoftGraphException(0, 'pagination limit reached');
    }
    return all;
  }

  static Future<List<MsEvent>> _paginateEvents(
    MicrosoftGraphRequestClient client,
    String initial, {
    Map<String, String>? headers,
  }) async {
    final all = <MsEvent>[];
    String? next = initial;
    var pages = 0;
    while (next != null && pages < _maxPages) {
      final body = await _get(client, next, headers: headers);
      final value = body['value'];
      if (value is List) {
        all.addAll(
          value.whereType<Map<String, dynamic>>().map(MsEvent.fromMap),
        );
      }
      final link = body['@odata.nextLink'];
      next = link is String && link.isNotEmpty ? link : null;
      pages++;
    }
    if (next != null) {
      throw MicrosoftGraphException(0, 'pagination limit reached');
    }
    return all;
  }

  static Future<Map<String, dynamic>> _get(
    MicrosoftGraphRequestClient client,
    String path, {
    Map<String, String>? headers,
  }) async {
    try {
      return await client.requestJson('GET', path, headers: headers);
    } on MicrosoftGraphException catch (e) {
      // Status only: never include the owner address in errors or logs.
      debugPrint('[ms-shared-import] request failed status=${e.status}');
      if (e.isUnauthorized || e.isForbidden) {
        throw SharedCalendarImportException(SharedCalendarImportFailure.auth);
      }
      if (e.isNotFound) {
        throw SharedCalendarImportException(
          SharedCalendarImportFailure.notFound,
        );
      }
      rethrow;
    }
  }

  /// Inserts or updates the local row for a shared calendar. Matches by
  /// remote id plus owner so a re-import (or a row first pulled by the
  /// own-account sync) updates instead of duplicating.
  static Future<String> _upsertCalendar(
    AppDatabase db,
    MsCalendar calendar, {
    required String owner,
    required String localId,
    required int nowMs,
  }) async {
    final existing = await _findCalendar(db, calendar.id, owner);
    if (existing == null) {
      await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              id: localId,
              remoteId: Value(calendar.id),
              name: calendar.name.isEmpty ? calendar.id : calendar.name,
              color: Value(calendar.hexColor),
              source: const Value('microsoft'),
              microsoftAccount: Value(owner),
              readOnly: Value(!calendar.canEdit),
              shared: const Value(true),
              enabled: const Value(true),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      // insertOrIgnore keeps the run idempotent when the stable id already
      // exists with a different owner stamp; read back the winning row.
      final after = await _findCalendar(db, calendar.id, owner);
      return after?.id ?? localId;
    }
    await (db.update(
      db.calendars,
    )..where((t) => t.id.equals(existing.id))).write(
      CalendarsCompanion(
        name: Value(calendar.name.isEmpty ? existing.name : calendar.name),
        color: Value(calendar.hexColor ?? existing.color),
        readOnly: Value(!calendar.canEdit),
        shared: const Value(true),
        microsoftAccount: Value(owner),
        dirty: const Value(false),
        deletedAt: const Value(null),
        updatedAt: Value(nowMs),
      ),
    );
    return existing.id;
  }

  static Future<Calendar?> _findCalendar(
    AppDatabase db,
    String remoteId,
    String owner,
  ) async {
    final rows =
        await (db.select(db.calendars)..where(
              (t) =>
                  t.source.equals('microsoft') &
                  t.remoteId.equals(remoteId) &
                  t.deletedAt.isNull(),
            ))
            .get();
    final owned = rows
        .where(
          (r) =>
              r.microsoftAccount != null &&
              r.microsoftAccount!.trim().toLowerCase() == owner,
        )
        .toList();
    if (owned.isEmpty) return null;
    owned.sort(
      (a, b) => b.updatedAt != a.updatedAt
          ? b.updatedAt.compareTo(a.updatedAt)
          : a.id.compareTo(b.id),
    );
    return owned.first;
  }

  static Future<int> _importEvents(
    AppDatabase db,
    MicrosoftGraphRequestClient client, {
    required String owner,
    required String remoteId,
    required String localCalendarId,
    required DateTime windowStart,
    required DateTime windowEnd,
  }) async {
    final path =
        '/users/${Uri.encodeComponent(owner)}/calendars/'
        '${Uri.encodeComponent(remoteId)}/calendarView'
        '?startDateTime=${Uri.encodeComponent(windowStart.toIso8601String())}'
        '&endDateTime=${Uri.encodeComponent(windowEnd.toIso8601String())}'
        '&\$select=${Uri.encodeComponent(_eventSelect)}';
    final events = await _paginateEvents(
      client,
      path,
      headers: utcPreferHeader,
    );
    var count = 0;
    for (final event in events) {
      final eventRemoteId = event.id;
      if (eventRemoteId.isEmpty) continue;
      await _upsertEvent(
        db,
        event,
        owner: owner,
        localCalendarId: localCalendarId,
      );
      count++;
    }
    return count;
  }

  static Future<void> _upsertEvent(
    AppDatabase db,
    MsEvent event, {
    required String owner,
    required String localCalendarId,
  }) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final isAllDay = event.isAllDay;
    final startUtc = event.start?.utc;
    final endUtc = event.end?.utc;
    final startDate = isAllDay && startUtc != null ? _dateStr(startUtc) : null;
    final endDate = isAllDay && endUtc != null ? _dateStr(endUtc) : null;
    final status = event.isCancelled ? 'cancelled' : 'confirmed';
    final existing =
        await (db.select(db.events)..where(
              (t) =>
                  t.calendarId.equals(localCalendarId) &
                  t.remoteId.equals(event.id),
            ))
            .getSingleOrNull();
    if (existing == null) {
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              id: 'msevt_shared_${owner}_${event.id}',
              calendarId: localCalendarId,
              title: Value(event.subject ?? ''),
              notes: Value(event.bodyPreview),
              location: Value(event.location?.displayName),
              startUtc: Value(
                isAllDay ? null : startUtc?.millisecondsSinceEpoch,
              ),
              endUtc: Value(isAllDay ? null : endUtc?.millisecondsSinceEpoch),
              startDate: Value(startDate),
              endDate: Value(endDate),
              isAllDay: Value(isAllDay),
              status: Value(status),
              meetUrl: Value(event.onlineMeetingUrl),
              microsoftAccount: Value(owner),
              remoteId: Value(event.id),
              dirty: const Value(false),
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      return;
    }
    await (db.update(db.events)..where((t) => t.id.equals(existing.id))).write(
      EventsCompanion(
        calendarId: Value(localCalendarId),
        title: Value(event.subject ?? ''),
        notes: Value(event.bodyPreview ?? existing.notes),
        location: Value(event.location?.displayName ?? existing.location),
        startUtc: Value(isAllDay ? null : startUtc?.millisecondsSinceEpoch),
        endUtc: Value(isAllDay ? null : endUtc?.millisecondsSinceEpoch),
        startDate: Value(startDate),
        endDate: Value(endDate),
        isAllDay: Value(isAllDay),
        status: Value(status),
        meetUrl: Value(event.onlineMeetingUrl ?? existing.meetUrl),
        microsoftAccount: Value(owner),
        remoteId: Value(event.id),
        dirty: const Value(false),
        deletedAt: const Value(null),
        updatedAt: Value(nowMs),
        alarmPreset: Value(existing.alarmPreset),
        reminders: Value(existing.reminders),
        visibility: Value(existing.visibility),
        createMeet: Value(existing.createMeet),
        colorId: Value(existing.colorId),
      ),
    );
  }

  static String _dateStr(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
