// Google Calendar event <-> Drift mapper. Local-only fields are never
// overwritten by remote data; last-writer-wins applies to shared fields.
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/ids/ids.dart';
import '../../core/time/time.dart';
import '../../data/drift/app_database.dart';
import '../../domain/recurrence/recurrence_rule.dart';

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
    notes = notes.substring(0, 8000);
  }
  String? rrule;
  final rec = g['recurrence'] as List?;
  if (rec != null) {
    for (final line in rec) {
      if (line is String && line.startsWith('RRULE:')) {
        rrule = line.substring('RRULE:'.length);
        break;
      }
    }
  }
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final originalStart = originalStartMsFromGoogle(g);

  // Reminders. Absent remote field => Value.absent() so local values survive.
  String? remindersLocal;
  Value<String?> remindersValue = const Value.absent();
  final rem = g['reminders'];
  if (g.containsKey('reminders')) {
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
      final useDefault = rem['useDefault'] == true;
      // Explicit empty overrides mean "no reminders" -> '[]', not local defaults.
      remindersLocal = useDefault ? null : jsonEncode(minutes);
      remindersValue = Value(remindersLocal);
    } else {
      remindersValue = const Value(null);
    }
  }

  // Extended properties merge. Absent remote field => Value.absent().
  final extended = <String, dynamic>{};
  var hasExtendedInput = false;
  final ep = g['extendedProperties'];
  if (g.containsKey('extendedProperties')) {
    hasExtendedInput = true;
    if (ep is Map) {
      if (ep['private'] is Map) extended['private'] = ep['private'];
      if (ep['shared'] is Map) extended['shared'] = ep['shared'];
    }
  }
  for (final key in const [
    'workingLocationProperties',
    'outOfOfficeProperties',
    'focusTimeProperties',
  ]) {
    if (g.containsKey(key)) {
      hasExtendedInput = true;
      if (g[key] is Map) extended[key] = g[key];
    }
  }
  if (g.containsKey('creator')) {
    hasExtendedInput = true;
    if (g['creator'] is Map) extended['creator'] = g['creator'];
  }
  if (g.containsKey('reminders')) {
    hasExtendedInput = true;
    if (rem is Map) extended['reminders'] = rem;
  }
  if (g.containsKey('recurrence')) {
    hasExtendedInput = true;
    if (rec is List) extended['recurrence'] = rec;
  }
  final extendedJson = extended.isEmpty ? null : jsonEncode(extended);
  final Value<String?> extendedValue = hasExtendedInput
      ? Value(extendedJson)
      : const Value.absent();

  // Guest permissions.
  final guestPerms = <String, dynamic>{};
  var hasGuestPerms = false;
  for (final key in const [
    'guestsCanInviteOthers',
    'guestsCanModify',
    'guestsCanSeeOtherGuests',
  ]) {
    if (g.containsKey(key)) {
      hasGuestPerms = true;
      guestPerms[key] = g[key];
    }
  }
  final guestPermissionsJson = guestPerms.isEmpty
      ? null
      : jsonEncode(guestPerms);
  final Value<String?> guestPermissionsValue = hasGuestPerms
      ? Value(guestPermissionsJson)
      : const Value.absent();

  final organizerJson = g['organizer'] is Map
      ? jsonEncode(g['organizer'])
      : null;
  final sourceJson = g['source'] is Map ? jsonEncode(g['source']) : null;
  final conferenceJson = g['conferenceData'] is Map
      ? jsonEncode(g['conferenceData'])
      : null;

  final Value<String?> organizerValue = g.containsKey('organizer')
      ? Value(organizerJson)
      : const Value.absent();
  final Value<String?> sourceValue = g.containsKey('source')
      ? Value(sourceJson)
      : const Value.absent();
  final Value<String?> conferenceValue = g.containsKey('conferenceData')
      ? Value(conferenceJson)
      : const Value.absent();

  return MappedEvent(
    companion: EventsCompanion(
      id: Value(localId),
      calendarId: Value(calendarId),
      title: g.containsKey('summary')
          ? Value((g['summary'] as String?) ?? '')
          : const Value.absent(),
      notes: g.containsKey('description') ? Value(notes) : const Value.absent(),
      location: g.containsKey('location')
          ? Value(g['location'] as String?)
          : const Value.absent(),
      startUtc: g.containsKey('start') ? Value(startUtc) : const Value.absent(),
      endUtc: g.containsKey('end') ? Value(endUtc) : const Value.absent(),
      startDate: g.containsKey('start')
          ? Value(startDate)
          : const Value.absent(),
      endDate: g.containsKey('end') ? Value(endDate) : const Value.absent(),
      isAllDay: g.containsKey('start') ? Value(isAllDay) : const Value.absent(),
      tzId: g.containsKey('start')
          ? Value(start['timeZone'] as String?)
          : const Value.absent(),
      endTzId: g.containsKey('end')
          ? Value(end['timeZone'] as String?)
          : const Value.absent(),
      rrule: g.containsKey('recurrence') ? Value(rrule) : const Value.absent(),
      recurringMasterId: Value(recurringMasterLocalId),
      originalStart: Value(originalStart),
      status: Value((g['status'] as String?) ?? 'confirmed'),
      transparency: g.containsKey('transparency')
          ? Value(g['transparency'] as String?)
          : const Value.absent(),
      visibility: g.containsKey('visibility')
          ? Value(g['visibility'] as String?)
          : const Value.absent(),
      colorId: g.containsKey('colorId')
          ? Value(g['colorId'] as String?)
          : const Value.absent(),
      remoteId: Value(g['id'] as String?),
      remoteEtag: Value(g['etag'] as String?),
      dirty: const Value(false),
      createdAt: Value(now),
      updatedAt: Value(now),
      eventType: g.containsKey('eventType')
          ? Value(g['eventType'] as String?)
          : const Value.absent(),
      conferenceJson: conferenceValue,
      guestPermissionsJson: guestPermissionsValue,
      extendedPropertiesJson: extendedValue,
      organizerJson: organizerValue,
      sourceJson: sourceValue,
      createdUtc: g.containsKey('created')
          ? Value(_parseUtcMs(g['created']))
          : const Value.absent(),
      updatedUtc: g.containsKey('updated')
          ? Value(_parseUtcMs(g['updated']))
          : const Value.absent(),
      reminders: remindersValue,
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
    // Google only accepts a createRequest here. The cached conferenceData is
    // read-only (entryPoints/conferenceId come from the remote), so it is
    // pulled but never replayed. A fresh requestId avoids claiming an earlier
    // Meet request on a retry.
    if (e.createMeet)
      'conferenceData': {
        'createRequest': {
          'requestId': newId(),
          'conferenceSolutionKey': {'type': 'hangoutsMeet'},
        },
      },
  };

  Map<String, dynamic>? ext;
  if (e.extendedPropertiesJson != null &&
      e.extendedPropertiesJson!.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(e.extendedPropertiesJson!);
      if (decoded is Map<String, dynamic>) ext = decoded;
    } catch (_) {}
  }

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

  final ep = <String, dynamic>{};
  if (ext?['private'] is Map) ep['private'] = ext!['private'];
  if (ext?['shared'] is Map) ep['shared'] = ext!['shared'];
  if (ep.isNotEmpty) body['extendedProperties'] = ep;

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

  Map<String, dynamic>? rem;
  // Live local reminders win over cached remote JSON from the last pull.
  // Previously ext['reminders'] shadowed local edits and prevented clearing.
  if (e.reminders != null && e.reminders!.trim().isNotEmpty) {
    final minutes = _parseReminderMinutes(e.reminders);
    rem = {
      'useDefault': false,
      'overrides': minutes
          .map((m) => {'method': 'popup', 'minutes': m})
          .toList(),
    };
  } else if (ext?['reminders'] is Map) {
    rem = Map<String, dynamic>.from(ext!['reminders'] as Map);
  }
  if (rem != null) body['reminders'] = rem;

  final recurrence = <String>[];
  if (e.rrule != null && e.rrule!.isNotEmpty) {
    recurrence.add('RRULE:${toRfcRrule(e.rrule!)}');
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
