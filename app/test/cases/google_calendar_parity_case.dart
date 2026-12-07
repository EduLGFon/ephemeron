import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/mappers/google_event_mapper.dart';
import 'package:ephemeron/data/remote/google_api_client.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

Future<String> _cal(AppDatabase db) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'c1',
          remoteId: Value('cal-remote'),
          name: 'c',
          source: const Value('google'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  return 'c1';
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());

  test('eventFromGoogle maps reminders to minute offsets', () {
    final mapped = eventFromGoogle(
      {
        'id': 'g1',
        'status': 'confirmed',
        'start': {'dateTime': '2026-03-03T12:00:00Z'},
        'end': {'dateTime': '2026-03-03T13:00:00Z'},
        'reminders': {
          'useDefault': false,
          'overrides': [
            {'method': 'popup', 'minutes': 10},
            {'method': 'email', 'minutes': 30},
          ],
        },
      },
      'c1',
      'local1',
    );
    expect(mapped.companion.reminders.value, '[10,30]');
    final ext = jsonDecode(
      mapped.companion.extendedPropertiesJson.value!,
    ) as Map<String, dynamic>;
    expect(ext['reminders'], isA<Map>());
  });

  test('eventFromGoogle maps eventType and its properties', () {
    for (final type in ['workingLocation', 'outOfOffice', 'focusTime']) {
      final propKey = switch (type) {
        'workingLocation' => 'workingLocationProperties',
        'outOfOffice' => 'outOfOfficeProperties',
        _ => 'focusTimeProperties',
      };
      final mapped = eventFromGoogle(
        {
          'id': 'g1',
          'status': 'confirmed',
          'eventType': type,
          propKey: {'foo': 'bar'},
          'start': {'dateTime': '2026-03-03T12:00:00Z'},
          'end': {'dateTime': '2026-03-03T13:00:00Z'},
        },
        'c1',
        'local1',
      );
      expect(mapped.companion.eventType.value, type);
      final ext = jsonDecode(
        mapped.companion.extendedPropertiesJson.value!,
      ) as Map<String, dynamic>;
      expect(ext[propKey], {'foo': 'bar'});
    }
  });

  test('eventFromGoogle maps extendedProperties private/shared', () {
    final mapped = eventFromGoogle(
      {
        'id': 'g1',
        'status': 'confirmed',
        'extendedProperties': {
          'private': {'k': 'v'},
          'shared': {'s': 't'},
        },
        'start': {'dateTime': '2026-03-03T12:00:00Z'},
        'end': {'dateTime': '2026-03-03T13:00:00Z'},
      },
      'c1',
      'local1',
    );
    final ext = jsonDecode(
      mapped.companion.extendedPropertiesJson.value!,
    ) as Map<String, dynamic>;
    expect(ext['private'], {'k': 'v'});
    expect(ext['shared'], {'s': 't'});
  });

  test('eventFromGoogle maps guest permissions', () {
    final mapped = eventFromGoogle(
      {
        'id': 'g1',
        'status': 'confirmed',
        'guestsCanInviteOthers': true,
        'guestsCanModify': false,
        'guestsCanSeeOtherGuests': true,
        'start': {'dateTime': '2026-03-03T12:00:00Z'},
        'end': {'dateTime': '2026-03-03T13:00:00Z'},
      },
      'c1',
      'local1',
    );
    final gp = jsonDecode(
      mapped.companion.guestPermissionsJson.value!,
    ) as Map<String, dynamic>;
    expect(gp['guestsCanInviteOthers'], isTrue);
    expect(gp['guestsCanModify'], isFalse);
    expect(gp['guestsCanSeeOtherGuests'], isTrue);
  });

  test('eventFromGoogle maps organizer, source, timestamps', () {
    final mapped = eventFromGoogle(
      {
        'id': 'g1',
        'status': 'confirmed',
        'organizer': {'email': 'owner@example.com', 'self': true},
        'source': {'title': 'web', 'url': 'https://example.com'},
        'creator': {'email': 'creator@example.com'},
        'created': '2026-03-01T10:00:00Z',
        'updated': '2026-03-02T11:00:00Z',
        'start': {'dateTime': '2026-03-03T12:00:00Z'},
        'end': {'dateTime': '2026-03-03T13:00:00Z'},
      },
      'c1',
      'local1',
    );
    expect(mapped.companion.organizerJson.value, contains('owner@example.com'));
    expect(mapped.companion.sourceJson.value, contains('web'));
    expect(
      mapped.companion.createdUtc.value,
      DateTime.utc(2026, 3, 1, 10).millisecondsSinceEpoch,
    );
    expect(
      mapped.companion.updatedUtc.value,
      DateTime.utc(2026, 3, 2, 11).millisecondsSinceEpoch,
    );
    final ext = jsonDecode(
      mapped.companion.extendedPropertiesJson.value!,
    ) as Map<String, dynamic>;
    expect(ext['creator'], isA<Map>());
  });

  test('eventFromGoogle maps conferenceData entry points', () {
    final mapped = eventFromGoogle(
      {
        'id': 'g1',
        'status': 'confirmed',
        'conferenceData': {
          'entryPoints': [
            {'entryPointType': 'video', 'uri': 'https://meet.example/x'},
          ],
        },
        'start': {'dateTime': '2026-03-03T12:00:00Z'},
        'end': {'dateTime': '2026-03-03T13:00:00Z'},
      },
      'c1',
      'local1',
    );
    expect(mapped.companion.conferenceJson.value, contains('entryPoints'));
  });

  test('EXDATE/RDATE preserved through mapper and eventToGoogle', () {
    final g = {
      'id': 'g1',
      'status': 'confirmed',
      'start': {'dateTime': '2026-03-03T12:00:00Z'},
      'end': {'dateTime': '2026-03-03T13:00:00Z'},
      'recurrence': [
        'EXDATE;TZID=UTC:20260310T120000Z',
        'RRULE:FREQ=WEEKLY;COUNT=2',
        'RDATE;VALUE=DATE:20260317',
      ],
    };
    final mapped = eventFromGoogle(g, 'c1', 'local1');
    expect(mapped.companion.rrule.value, 'FREQ=WEEKLY;COUNT=2');
    final ext = jsonDecode(
      mapped.companion.extendedPropertiesJson.value!,
    ) as Map<String, dynamic>;
    expect(ext['recurrence'], isA<List>());
    final rec = ext['recurrence'] as List;
    expect(rec, contains('EXDATE;TZID=UTC:20260310T120000Z'));
    expect(rec, contains('RDATE;VALUE=DATE:20260317'));

    // Round-trip through eventToGoogle preserves the extra lines.
    final event = _eventFromMapped(mapped);
    final body = eventToGoogle(event);
    expect(body['recurrence'], isA<List>());
    final out = body['recurrence'] as List;
    expect(out, contains('RRULE:FREQ=WEEKLY;COUNT=2'));
    expect(out, contains('EXDATE;TZID=UTC:20260310T120000Z'));
    expect(out, contains('RDATE;VALUE=DATE:20260317'));
  });

  test('pull persists event attachments', () async {
    await _cal(db);
    final fake = _FakeGoogle()
      ..events = [
        {
          'id': 'g1',
          'etag': 'a',
          'summary': 'Meet',
          'status': 'confirmed',
          'start': {'dateTime': '2026-03-03T09:00:00Z'},
          'end': {'dateTime': '2026-03-03T10:00:00Z'},
          'attachments': [
            {
              'fileId': 'drive-1',
              'fileUrl': 'https://drive.example/agenda.pdf',
              'mimeType': 'application/pdf',
              'title': 'agenda.pdf',
            },
          ],
        },
      ];
    final engine = SyncEngine(db, clientFactory: () => fake);
    await engine.syncNow();
    final atts = await db.select(db.eventAttachments).get();
    expect(atts, hasLength(1));
    expect(atts.first.url, 'https://drive.example/agenda.pdf');
    expect(atts.first.mime, 'application/pdf');
    expect(atts.first.name, 'agenda.pdf');
    expect(atts.first.remoteId, 'drive-1');
  });

  test('calendar metadata pulled from calendarList', () async {
    final fake = _FakeGoogle()
      ..calendars = [
        {
          'id': 'cal-remote',
          'summary': 'c',
          'accessRole': 'owner',
          'defaultReminders': [
            {'method': 'popup', 'minutes': 10},
          ],
          'timeZone': 'Europe/Lisbon',
          'workingHours': {'days': []},
          'calendarGroup': 'group-1',
        },
      ];
    final engine = SyncEngine(db, clientFactory: () => fake);
    await engine.syncNow();
    final cal = await db.select(db.calendars).getSingle();
    expect(cal.defaultRemindersJson, contains('popup'));
    expect(cal.timeZone, 'Europe/Lisbon');
    expect(cal.workingHoursJson, contains('days'));
    expect(cal.calendarGroup, 'group-1');
  });

  test('push sends new fields in request body', () async {
    await _cal(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    const eventId = 'e1';
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: eventId,
            calendarId: 'c1',
            title: Value('Mine'),
            remoteId: Value('g1'),
            remoteEtag: Value('stale'),
            eventType: const Value('outOfOffice'),
            conferenceJson: const Value('{"entryPoints":[]}'),
            guestPermissionsJson: const Value('{"guestsCanModify":true}'),
            reminders: const Value('[10]'),
            rrule: const Value('FREQ=DAILY;COUNT=2'),
            extendedPropertiesJson: const Value(
              '{"private":{"k":"v"},"outOfOfficeProperties":{"autoDeclineMode":"declineAllConflictingInvitations"},"recurrence":["EXDATE;VALUE=DATE:20260310"]}',
            ),
            createdAt: now,
            updatedAt: now,
            dirty: const Value(true),
          ),
        );
    await db
        .into(db.eventAttachments)
        .insert(
          EventAttachmentsCompanion.insert(
            id: 'a1',
            eventId: eventId,
            url: const Value('https://drive.example/agenda.pdf'),
            mime: const Value('application/pdf'),
            name: const Value('agenda.pdf'),
            provider: const Value('google'),
            createdAt: now,
          ),
        );
    await db
        .into(db.outbox)
        .insert(
          OutboxCompanion.insert(
            id: 'op1',
            entity: 'event',
            entityId: eventId,
            op: 'update',
            createdAt: now,
          ),
        );
    final fake = _FakeGoogle();
    final engine = SyncEngine(db, clientFactory: () => fake);
    await engine.syncNow();
    final body = fake.lastPatchBody;
    expect(body, isNotNull);
    expect(body!['eventType'], 'outOfOffice');
    expect(body['outOfOfficeProperties'], isA<Map>());
    expect((body['extendedProperties'] as Map)['private'], {'k': 'v'});
    expect(body['guestsCanModify'], isTrue);
    expect(body['conferenceData'], isA<Map>());
    expect((body['reminders'] as Map)['overrides'], isA<List>());
    expect(
      ((body['reminders'] as Map)['overrides'] as List).first['minutes'],
      10,
    );
    expect(body['attachments'], isA<List>());
    expect(
      (body['attachments'] as List).first['fileUrl'],
      'https://drive.example/agenda.pdf',
    );
    expect(body['recurrence'], isA<List>());
    expect(body['recurrence'], contains('RRULE:FREQ=DAILY;COUNT=2'));
    expect(body['recurrence'], contains('EXDATE;VALUE=DATE:20260310'));
  });
}

dynamic _v(Value v) => v.present ? v.value : null;

Event _eventFromMapped(MappedEvent mapped) {
  final c = mapped.companion;
  return Event(
    id: _v(c.id)!,
    calendarId: _v(c.calendarId)!,
    title: _v(c.title) ?? '',
    notes: _v(c.notes),
    location: _v(c.location),
    startUtc: _v(c.startUtc),
    endUtc: _v(c.endUtc),
    startDate: _v(c.startDate),
    endDate: _v(c.endDate),
    isAllDay: _v(c.isAllDay) ?? false,
    tzId: _v(c.tzId),
    endTzId: _v(c.endTzId),
    rrule: _v(c.rrule),
    recurringMasterId: _v(c.recurringMasterId),
    originalStart: _v(c.originalStart),
    status: _v(c.status) ?? 'confirmed',
    colorId: _v(c.colorId),
    meetUrl: null,
    createMeet: false,
    reminders: _v(c.reminders),
    alarmPreset: _v(c.alarmPreset),
    visibility: _v(c.visibility),
    transparency: _v(c.transparency),
    createdAt: _v(c.createdAt)!,
    updatedAt: _v(c.updatedAt)!,
    deletedAt: _v(c.deletedAt),
    dirty: _v(c.dirty) ?? false,
    remoteId: _v(c.remoteId),
    remoteEtag: _v(c.remoteEtag),
    googleAccount: null,
    microsoftAccount: null,
    showAs: null,
    eventType: _v(c.eventType),
    conferenceJson: _v(c.conferenceJson),
    guestPermissionsJson: _v(c.guestPermissionsJson),
    extendedPropertiesJson: _v(c.extendedPropertiesJson),
    organizerJson: _v(c.organizerJson),
    sourceJson: _v(c.sourceJson),
    createdUtc: _v(c.createdUtc),
    updatedUtc: _v(c.updatedUtc),
  );
}

class _FakeGoogle implements GoogleApiClient {
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> instances = [];
  List<Map<String, dynamic>> calendars = [];
  List<Map<String, dynamic>> taskListsResult = [];
  Map<String, dynamic>? lastPatchBody;

  @override
  Future<List<Map<String, dynamic>>> calendarList() async => List.of(calendars);

  @override
  Future<CalendarPage> eventsList(
    String calendarId, {
    String? syncToken,
    String? timeMin,
    String? timeMax,
    bool singleEvents = false,
    bool showDeleted = true,
  }) async {
    return CalendarPage(items: List.of(events), nextSyncToken: 'tok123');
  }

  @override
  Future<Map<String, dynamic>> eventInsert(
    String calendarId,
    Map<String, dynamic> body,
  ) async => {'id': 'r1', 'etag': 'e1'};

  @override
  Future<Map<String, dynamic>> eventPatch(
    String calendarId,
    String eventId,
    Map<String, dynamic> body, {
    String? etag,
  }) async {
    lastPatchBody = body;
    return {'id': eventId, 'etag': 'e2'};
  }

  @override
  Future<Map<String, dynamic>> eventMove(
    String sourceCalendarId,
    String eventId,
    String destinationCalendarId,
  ) async => {'id': eventId, 'etag': 'moved'};

  @override
  Future<void> eventDelete(String calendarId, String eventId) async {}

  @override
  Future<List<Map<String, dynamic>>> taskLists() async =>
      List.of(taskListsResult);

  @override
  Future<Map<String, dynamic>> taskListCreate(String title) async => {
    'id': 'rl',
    'etag': 'e',
  };

  @override
  Future<Map<String, dynamic>> taskListPatch(
    String listId,
    String title,
  ) async => {'id': listId, 'etag': 'e'};

  @override
  Future<void> taskListDelete(String listId) async {}

  @override
  Future<TasksPage> tasksList(String taskListId, {String? updatedMin}) async =>
      TasksPage(items: [], nextUpdatedMin: 'now');

  @override
  Future<Map<String, dynamic>> taskInsert(
    String taskListId,
    Map<String, dynamic> body,
  ) async => {'id': 't1', 'etag': 'e1'};

  @override
  Future<Map<String, dynamic>> taskPatch(
    String taskListId,
    String taskId,
    Map<String, dynamic> body, {
    String? etag,
  }) async => {'etag': 'e2'};

  @override
  Future<Map<String, dynamic>> taskMove(
    String sourceTaskListId,
    String taskId,
    String destinationTaskListId,
  ) async => {'id': taskId, 'etag': 'moved'};

  @override
  Future<void> taskDelete(String taskListId, String taskId) async {}
}
