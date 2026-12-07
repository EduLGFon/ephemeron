import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/mappers/google_event_mapper.dart';
import 'package:ephemeron/data/remote/google_api_client.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
    // Cached conferenceData and attachments are read-only: pull stores them,
    // push must never echo them back.
    expect(body.containsKey('conferenceData'), isFalse);
    expect(body.containsKey('attachments'), isFalse);
    expect((body['reminders'] as Map)['overrides'], isA<List>());
    expect(
      ((body['reminders'] as Map)['overrides'] as List).first['minutes'],
      10,
    );
    expect(body['recurrence'], isA<List>());
    expect(body['recurrence'], contains('RRULE:FREQ=DAILY;COUNT=2'));
    expect(body['recurrence'], contains('EXDATE;VALUE=DATE:20260310'));
  });

  test(
    '410 full resync deletes attachment dependents before parent events',
    () async {
      await _cal(db);
      final fake = _FakeGoogle()
        ..events = [
          {
            'id': 'g1',
            'etag': 'a',
            'summary': 'With attachment',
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
      expect(await db.select(db.eventAttachments).getSingle(), isNotNull);

      // Incremental pull now fails with 410; the recovery path hard-deletes the
      // previously pulled event, which has an attachment FK child.
      fake.fail410OnIncremental = 1;
      await engine.syncNow();

      expect(engine.status, SyncStatus.synced);
      expect(engine.errorKind, SyncErrorKind.none);
      final events = await db.select(db.events).get();
      expect(events.map((e) => e.remoteId), ['g1']);
      final attachments = await db.select(db.eventAttachments).get();
      expect(attachments, hasLength(1));
      expect(attachments.single.eventId, events.single.id);
      final orphanRows = await db
          .customSelect(
            'SELECT a.id FROM event_attachments a '
            'LEFT JOIN events e ON e.id = a.event_id '
            'WHERE e.id IS NULL',
          )
          .get();
      expect(orphanRows, isEmpty);
    },
  );

  test(
    'clean pull preserves local values omitted by the remote event',
    () async {
      await _cal(db);
      final fake = _FakeGoogle()
        ..events = [
          {
            'id': 'g1',
            'etag': 'a',
            'summary': 'Full',
            'status': 'confirmed',
            'start': {'dateTime': '2026-03-03T09:00:00Z'},
            'end': {'dateTime': '2026-03-03T10:00:00Z'},
            'reminders': {
              'useDefault': false,
              'overrides': [
                {'method': 'popup', 'minutes': 10},
              ],
            },
            'extendedProperties': {
              'private': {'remote': 'yes'},
            },
            'attachments': [
              {
                'fileId': 'drive-1',
                'fileUrl': 'https://drive.example/agenda.pdf',
              },
            ],
          },
        ];
      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();
      final eventId = (await db.select(db.events).getSingle()).id;
      await (db.update(db.events)..where((e) => e.id.equals(eventId))).write(
        EventsCompanion(
          reminders: const Value('[42]'),
          alarmPreset: const Value('notification'),
          extendedPropertiesJson: const Value('{"private":{"local":"keep"}}'),
        ),
      );

      // A later pull has none of these fields. Absent means "keep local".
      fake.events = [
        {
          'id': 'g1',
          'etag': 'b',
          'summary': 'Changed',
          'status': 'confirmed',
          'start': {'dateTime': '2026-03-03T09:00:00Z'},
          'end': {'dateTime': '2026-03-03T10:00:00Z'},
        },
      ];
      await engine.syncNow();

      final row = await (db.select(
        db.events,
      )..where((e) => e.remoteId.equals('g1'))).getSingle();
      expect(row.title, 'Changed');
      expect(row.reminders, '[42]');
      expect(row.alarmPreset, 'notification');
      expect(row.extendedPropertiesJson, '{"private":{"local":"keep"}}');
      expect(await db.select(db.eventAttachments).get(), hasLength(1));
    },
  );

  test(
    'cancelled exception keeps local reminders and inherits master fields',
    () async {
      await _cal(db);
      final master = {
        'id': 'm1',
        'etag': 'a',
        'summary': 'Master',
        'status': 'confirmed',
        'start': {'dateTime': '2026-03-02T09:00:00Z'},
        'end': {'dateTime': '2026-03-02T10:00:00Z'},
        'recurrence': ['RRULE:FREQ=DAILY;COUNT=5'],
        'location': 'Room 1',
        'hangoutLink': 'https://meet.google.com/abc-defg-hij',
        'visibility': 'public',
        'transparency': 'opaque',
      };
      final exception = {
        'id': 'ex1',
        'etag': 'b',
        'summary': 'Instance',
        'status': 'confirmed',
        'recurringEventId': 'm1',
        'originalStartTime': {'dateTime': '2026-03-03T09:00:00Z'},
        'start': {'dateTime': '2026-03-03T11:00:00Z'},
        'end': {'dateTime': '2026-03-03T12:00:00Z'},
      };
      final fake = _FakeGoogle()..events = [master, exception];
      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();
      await (db.update(
        db.events,
      )..where((e) => e.remoteId.equals('ex1'))).write(
        const EventsCompanion(
          reminders: Value('[7]'),
          alarmPreset: Value('alarm'),
        ),
      );

      fake.events = [
        master,
        {
          ...exception,
          'etag': 'c',
          'status': 'cancelled',
          'start': null,
          'end': null,
        },
      ];
      await engine.syncNow();

      final row = await (db.select(
        db.events,
      )..where((e) => e.remoteId.equals('ex1'))).getSingle();
      expect(row.status, 'cancelled');
      expect(row.location, 'Room 1');
      expect(row.meetUrl, 'https://meet.google.com/abc-defg-hij');
      expect(row.visibility, 'public');
      expect(row.transparency, 'opaque');
      expect(row.reminders, '[7]');
      expect(row.alarmPreset, 'alarm');
    },
  );

  test('dirty local event is not overwritten by pull', () async {
    await _cal(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.syncState)
        .insert(
          SyncStateCompanion.insert(
            key: 'cal:v2:c1:token',
            value: const Value('seed-token'),
            lastSyncAt: Value(now),
          ),
        );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: 'local-1',
            calendarId: 'c1',
            remoteId: const Value('g1'),
            title: const Value('Mine'),
            dirty: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final fake = _FakeGoogle()
      ..events = [
        {
          'id': 'g1',
          'etag': 'b',
          'summary': 'Remote',
          'status': 'confirmed',
          'start': {'dateTime': '2026-03-03T09:00:00Z'},
          'end': {'dateTime': '2026-03-03T10:00:00Z'},
        },
      ];
    final engine = SyncEngine(db, clientFactory: () => fake);
    await engine.syncNow();
    final row = await (db.select(
      db.events,
    )..where((e) => e.remoteId.equals('g1'))).getSingle();
    expect(row.title, 'Mine');
    expect(row.dirty, isTrue);
  });

  test('calendar metadata removals clear stale local values', () async {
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
    final seeded = await db.select(db.calendars).getSingle();
    expect(seeded.calendarGroup, 'group-1');

    fake.calendars = [
      {'id': 'cal-remote', 'summary': 'c', 'accessRole': 'owner'},
    ];
    await engine.syncNow();
    final updated = await db.select(db.calendars).getSingle();
    expect(updated.defaultRemindersJson, isNull);
    expect(updated.timeZone, isNull);
    expect(updated.workingHoursJson, isNull);
    expect(updated.calendarGroup, isNull);
  });

  test('Meet creation pushes only a fresh createRequest', () async {
    await _cal(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: 'e-meet',
            calendarId: 'c1',
            title: const Value('Meet'),
            remoteId: const Value('g-meet'),
            remoteEtag: const Value('stale'),
            createMeet: const Value(true),
            conferenceJson: const Value(
              '{"conferenceId":"old","entryPoints":[{"entryPointType":"video","uri":"https://old.example"}]}',
            ),
            dirty: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.outbox)
        .insert(
          OutboxCompanion.insert(
            id: 'op-meet',
            entity: 'event',
            entityId: 'e-meet',
            op: 'update',
            createdAt: now,
          ),
        );
    final beforePush = await db.select(db.events).getSingle();
    final fake = _FakeGoogle();
    final engine = SyncEngine(db, clientFactory: () => fake);
    await engine.syncNow();

    final body = fake.lastPatchBody;
    expect(body, isNotNull);
    final conference = body!['conferenceData'] as Map;
    expect(conference.containsKey('entryPoints'), isFalse);
    expect(conference.containsKey('conferenceId'), isFalse);
    final request = conference['createRequest'] as Map;
    expect(request['conferenceSolutionKey'], {'type': 'hangoutsMeet'});
    expect(request['requestId'], isA<String>());
    expect(request['requestId'], isNot('e-meet'));

    // The same local event serialized again gets a new id so retries do not
    // collide with a previous Meet request.
    final secondRequest =
        (eventToGoogle(beforePush)['conferenceData'] as Map)['createRequest']
            as Map;
    expect(secondRequest['requestId'], isNot(request['requestId']));
  });

  test('conferenceDataVersion is sent only with a createRequest', () async {
    final recorder = _RecordingHttpClient();
    final client = HttpGoogleApiClient(
      accessToken: () async => 'token',
      httpClient: recorder,
    );
    const createRequest = {
      'createRequest': {
        'requestId': 'fresh',
        'conferenceSolutionKey': {'type': 'hangoutsMeet'},
      },
    };
    await client.eventInsert('cal', {'summary': 'plain'});
    expect(recorder.lastQuery?['conferenceDataVersion'], isNull);
    await client.eventInsert('cal', {'conferenceData': createRequest});
    expect(recorder.lastQuery?['conferenceDataVersion'], '1');
    await client.eventPatch('cal', 'ev', {'summary': 'plain'});
    expect(recorder.lastQuery?['conferenceDataVersion'], isNull);
    await client.eventPatch('cal', 'ev', {'conferenceData': createRequest});
    expect(recorder.lastQuery?['conferenceDataVersion'], '1');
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

class _RecordingHttpClient extends http.BaseClient {
  Map<String, String>? lastQuery;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastQuery = request.url.queryParameters;
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"id":"x","etag":"e"}')),
      200,
      request: request,
    );
  }
}

class _FakeGoogle implements GoogleApiClient {
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> instances = [];
  List<Map<String, dynamic>> calendars = [];
  List<Map<String, dynamic>> taskListsResult = [];
  Map<String, dynamic>? lastPatchBody;
  Map<String, dynamic>? lastInsertBody;
  int fail410OnIncremental = 0;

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
    if (syncToken != null && fail410OnIncremental > 0) {
      fail410OnIncremental--;
      throw GoogleApiException(410, 'gone');
    }
    return CalendarPage(items: List.of(events), nextSyncToken: 'tok123');
  }

  @override
  Future<Map<String, dynamic>> eventInsert(
    String calendarId,
    Map<String, dynamic> body,
  ) async {
    lastInsertBody = body;
    return {'id': 'r1', 'etag': 'e1'};
  }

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
