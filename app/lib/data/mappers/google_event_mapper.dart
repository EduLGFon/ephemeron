// Google Calendar event <-> Drift mapper. Local-only fields are never
// overwritten by remote data; last-writer-wins applies to shared fields.
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/time/time.dart';
import '../../data/drift/app_database.dart';

class MappedEvent {
  MappedEvent({required this.companion, required this.remoteEtag});
  final EventsCompanion companion;
  final String? remoteEtag;
}

/// Parses Google's `originalStartTime` (timed `dateTime` or all-day `date`)
/// into UTC epoch milliseconds. Returns null for missing or malformed values.
int? originalStartMsFromGoogle(Map<String, dynamic> g) {
  final ost = g['originalStartTime'];
  if (ost is! Map) return null;
  final dt = ost['dateTime'];
  if (dt is String) {
    return DateTime.tryParse(dt)?.toUtc().millisecondsSinceEpoch;
  }
  final d = ost['date'];
  if (d is! String) return null;
  final p = d.split('-');
  if (p.length != 3) return null;
  final y = int.tryParse(p[0]);
  final m = int.tryParse(p[1]);
  final day = int.tryParse(p[2]);
  if (y == null ||
      m == null ||
      day == null ||
      m < 1 ||
      m > 12 ||
      day < 1 ||
      day > 31) {
    return null;
  }
  final parsed = DateTime.utc(y, m, day);
  if (parsed.year != y || parsed.month != m || parsed.day != day) return null;
  return parsed.millisecondsSinceEpoch;
}

int? _parseUtcMs(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toUtc().millisecondsSinceEpoch;
}

MappedEvent eventFromGoogle(
  Map<String, dynamic> g,
  String calendarId,
  String localId, {
  String? recurringMasterLocalId,
}) {
  final start = g['start'] as Map? ?? {};
  final end = g['end'] as Map? ?? {};
  final isAllDay = start['date'] != null;
  int? startUtc;
  int? endUtc;
  String? startDate;
  String? endDate;
  if (isAllDay) {
    // Google all-day end.date is EXCLUSIVE; store it unchanged.
    startDate = start['date'] as String?;
    endDate = end['date'] as String?;
  } else {
    final s = start['dateTime'] as String?;
    final e = end['dateTime'] as String?;
    if (s != null) {
      startUtc = DateTime.parse(s).toUtc().millisecondsSinceEpoch;
    }
    if (e != null) {
      endUtc = DateTime.parse(e).toUtc().millisecondsSinceEpoch;
    }
  }
  String? notes = g['description'] as String?;
  if (notes != null && notes.length > 8000) {
    // Remainder stays local-only until notes overflow lands (Phase 7).
    notes = notes.substring(0, 8000);
  }
  String? rrule;
  final rec = g['recurrence'] as List?;
  if (rec != null) {
    // Google may list EXDATE/RDATE lines before the RRULE; take the first
    // RRULE line instead of blindly reading the first element.
    for (final line in rec) {
      if (line is String && line.startsWith('RRULE:')) {
        rrule = line.substring('RRULE:'.length);
        break;
      }
    }
  }
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final originalStart = originalStartMsFromGoogle(g);

  // Reminders: keep the local minute-offset array shape for alarm scheduling,
  // and preserve the full Google reminders object (useDefault + overrides with
  // method) inside extendedPropertiesJson so method/useDefault round-trip.
  String? remindersLocal;
  final rem = g['reminders'];
  if (rem is Map) {
    final overrides = rem['overrides'] as List?;
    final minutes = <int>[];
    if (overrides != null) {
      for (final o in overrides) {
        if (o is Map) {
          final m = o['minutes'];
          if (m is int) {
            minutes.add(m);
          } else if (m is num) {
            minutes.add(m.toInt());
          }
        }
      }
    }
    if (minutes.isNotEmpty) {
      remindersLocal = jsonEncode(minutes);
    }
  }

  // Extended properties: merge Google's private/shared with the eventType
  // properties and other read-only payloads we do not model as columns.
  // eventType properties live here (extendedPropertiesJson) as sibling keys,
  // because the v20 schema has no dedicated column for them.
  final extended = <String, dynamic>{};
  final ep = g['extendedProperties'];
  if (ep is Map) {
    if (ep['private'] is Map) extended['private'] = ep['private'];
    if (ep['shared'] is Map) extended['shared'] = ep['shared'];
  }
  for (final key in const [
    'workingLocationProperties',
    'outOfOfficeProperties',
    'focusTimeProperties',
  ]) {
    if (g[key] is Map) extended[key] = g[key];
  }
  if (g['creator'] is Map) extended['creator'] = g['creator'];
  if (rem is Map) extended['reminders'] = rem;
  if (rec is List) extended['recurrence'] = rec;
  final extendedJson = extended.isEmpty ? null : jsonEncode(extended);

  // Guest permissions.
  final guestPerms = <String, dynamic>{};
  for (final key in const [
    'guestsCanInviteOthers',
    'guestsCanModify',
    'guestsCanSeeOtherGuests',
  ]) {
    if (g.containsKey(key)) guestPerms[key] = g[key];
  }
  final guestPermissionsJson = guestPerms.isEmpty
      ? null
      : jsonEncode(guestPerms);

  final organizerJson = g['organizer'] is Map
      ? jsonEncode(g['organizer'])
      : null;
  final sourceJson = g['source'] is Map ? jsonEncode(g['source']) : null;
  final conferenceJson = g['conferenceData'] is Map
      ? jsonEncode(g['conferenceData'])
      : null;

  return MappedEvent(
    companion: EventsCompanion(
      id: Value(localId),
      calendarId: Value(calendarId),
      title: Value((g['summary'] as String?) ?? ''),
      notes: Value(notes),
      location: Value(g['location'] as String?),
      startUtc: Value(startUtc),
      endUtc: Value(endUtc),
      startDate: Value(startDate),
      endDate: Value(endDate),
      isAllDay: Value(isAllDay),
      tzId: Value(start['timeZone'] as String?),
      endTzId: Value(end['timeZone'] as String?),
      rrule: Value(rrule),
      recurringMasterId: Value(recurringMasterLocalId),
      originalStart: Value(originalStart),
      status: Value((g['status'] as String?) ?? 'confirmed'),
      transparency: Value(g['transparency'] as String?),
      visibility: Value(g['visibility'] as String?),
      colorId: Value(g['colorId'] as String?),
      remoteId: Value(g['id'] as String?),
      remoteEtag: Value(g['etag'] as String?),
      dirty: const Value(false),
      createdAt: Value(now),
      updatedAt: Value(now),
      eventType: Value(g['eventType'] as String?),
      conferenceJson: Value(conferenceJson),
      guestPermissionsJson: Value(guestPermissionsJson),
      extendedPropertiesJson: Value(extendedJson),
      organizerJson: Value(organizerJson),
      sourceJson: Value(sourceJson),
      createdUtc: Value(_parseUtcMs(g['created'])),
      updatedUtc: Value(_parseUtcMs(g['updated'])),
      reminders: Value(remindersLocal),
    ),
    remoteEtag: g['etag'] as String?,
  );
}

Map<String, dynamic> eventToGoogle(Event e) {
  final body = <String, dynamic>{
    'summary': e.title,
    if (e.notes != null) 'description': e.notes,
    if (e.location != null) 'location': e.location,
    'status': e.status,
    if (e.transparency != null) 'transparency': e.transparency,
    if (e.isAllDay)
      'start': {'date': e.startDate}
    else
      'start': {
        'dateTime': e.startUtc == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                e.startUtc!,
                isUtc: true,
              ).toIso8601String(),
        if (e.tzId != null) 'timeZone': e.tzId,
      },
    if (e.isAllDay)
      'end': {'date': _exclusiveAllDayEnd(e)}
    else
      'end': {
        'dateTime': e.endUtc == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                e.endUtc!,
                isUtc: true,
              ).toIso8601String(),
        if ((e.endTzId ?? e.tzId) != null) 'timeZone': e.endTzId ?? e.tzId,
      },
    if (e.colorId != null) 'colorId': e.colorId,
    if (e.createMeet)
      'conferenceData': {
        'createRequest': {
          'requestId': e.id,
          'conferenceSolutionKey': {'type': 'hangoutsMeet'},
        },
      },
  };

  // extendedPropertiesJson is the merged store: split back out into the
  // Google-shaped fields on write.
  Map<String, dynamic>? ext;
  if (e.extendedPropertiesJson != null &&
      e.extendedPropertiesJson!.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(e.extendedPropertiesJson!);
      if (decoded is Map<String, dynamic>) ext = decoded;
    } catch (_) {}
  }

  // eventType + its properties.
  if (e.eventType != null && e.eventType!.isNotEmpty) {
    body['eventType'] = e.eventType;
  }
  for (final key in const [
    'workingLocationProperties',
    'outOfOfficeProperties',
    'focusTimeProperties',
  ]) {
    final v = ext?[key];
    if (v is Map) body[key] = v;
  }

  // extendedProperties (private + shared only).
  final ep = <String, dynamic>{};
  if (ext?['private'] is Map) ep['private'] = ext!['private'];
  if (ext?['shared'] is Map) ep['shared'] = ext!['shared'];
  if (ep.isNotEmpty) body['extendedProperties'] = ep;

  // guest permissions.
  if (e.guestPermissionsJson != null &&
      e.guestPermissionsJson!.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(e.guestPermissionsJson!);
      if (decoded is Map) {
        for (final key in const [
          'guestsCanInviteOthers',
          'guestsCanModify',
          'guestsCanSeeOtherGuests',
        ]) {
          if (decoded.containsKey(key)) body[key] = decoded[key];
        }
      }
    } catch (_) {}
  }

  // conference data (non-Meet entry points).
  if (!e.createMeet &&
      e.conferenceJson != null &&
      e.conferenceJson!.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(e.conferenceJson!);
      if (decoded is Map<String, dynamic>) {
        body['conferenceData'] = decoded;
      }
    } catch (_) {}
  }

  // reminders.
  Map<String, dynamic>? rem;
  if (ext?['reminders'] is Map) {
    rem = Map<String, dynamic>.from(ext!['reminders'] as Map);
  } else if (e.reminders != null && e.reminders!.trim().isNotEmpty) {
    final minutes = _parseReminderMinutes(e.reminders);
    rem = {
      'useDefault': false,
      'overrides': minutes
          .map((m) => {'method': 'popup', 'minutes': m})
          .toList(),
    };
  }
  if (rem != null) body['reminders'] = rem;

  // recurrence (RRULE + preserved EXDATE/RDATE lines).
  final recurrence = <String>[];
  if (e.rrule != null && e.rrule!.isNotEmpty) {
    recurrence.add('RRULE:${e.rrule}');
  }
  final recLines = ext?['recurrence'];
  if (recLines is List) {
    for (final line in recLines) {
      if (line is String && !line.startsWith('RRULE:')) {
        recurrence.add(line);
      }
    }
  }
  if (recurrence.isNotEmpty) body['recurrence'] = recurrence;

  return body;
}

List<int> _parseReminderMinutes(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final t = raw.trim();
    List<dynamic> list;
    if (t.startsWith('[')) {
      list = jsonDecode(t) as List<dynamic>;
    } else {
      list = t.split(',');
    }
    final out = <int>{};
    for (final e in list) {
      final v = e is int ? e : int.tryParse('$e'.trim());
      if (v != null && v >= 0) out.add(v);
    }
    return out.toList()..sort();
  } catch (_) {
    return const [];
  }
}

/// Ensures an all-day event's end date is EXCLUSIVE (Google-style) when
/// serializing to the Calendar API. Legacy rows with end==start become a
/// single day.
String? _exclusiveAllDayEnd(Event e) {
  final start = e.startDate;
  var end = e.endDate ?? start;
  if (start != null && (end == null || end.compareTo(start) <= 0)) {
    final p = start.split('-');
    final d = DateTime.utc(
      int.parse(p[0]),
      int.parse(p[1]),
      int.parse(p[2]),
    ).add(const Duration(days: 1));
    end = dateKey(d);
  }
  return end;
}
