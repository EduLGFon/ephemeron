// Microsoft Calendar parity: body/categories/attachments/reminders/showAs/
// online meetings/attendees/timestamps. Uses in-memory Drift + fake Graph.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/outbox_helper.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

class Call {
  const Call(this.method, this.path, this.body, this.headers);
  final String method;
  final String path;
  final Map<String, dynamic>? body;
  final Map<String, String>? headers;
}

class FakeGraph implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  List<MsCalendar> calendars = [];
  List<MsEvent> eventsByCalendarDefault = [];
  Map<String, List<MsEvent>> eventsByCalendar = {};
  List<MsTodoList> lists = [];
  Map<String, List<MsTodoTask>> tasksByList = {};
  final List<Call> calls = [];
  Map<String, Map<String, dynamic>> getResponses = {};
  Map<String, dynamic> createResponse = {'id': 'r1', '@odata.etag': 'W/1'};

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');
  @override
  Future<List<MsCalendar>> listCalendars() async => calendars;
  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => eventsByCalendar[calendarId] ?? eventsByCalendarDefault;
  @override
  Future<List<MsTodoList>> listTodoLists() async => lists;
  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async =>
      tasksByList[listId] ?? [];
  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    calls.add(Call(method, path, body, headers));
    if (method == 'GET') {
      return getResponses[path] ?? {'id': 'r1', '@odata.etag': 'W/fresh'};
    }
    return method == 'POST' ? createResponse : <String, dynamic>{};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async => '';
}

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

MsDateTimeTimeZone _dt(String value) =>
    MsDateTimeTimeZone(dateTime: value, timeZone: 'UTC');

Future<String> _calendar(
  AppDatabase db, {
  String remoteId = 'c1',
  String account = 'a@x',
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final id = 'cal_$remoteId';
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: id,
          remoteId: Value(remoteId),
          name: 'Work',
          source: const Value('microsoft'),
          microsoftAccount: Value(account),
          createdAt: now,
          updatedAt: now,
        ),
      );
  return id;
}

Future<String> _event(
  AppDatabase db,
  String calendarId, {
  String account = 'a@x',
  bool createMeet = false,
  String? meetUrl,
  String? reminders,
  String? showAs,
  String? extendedPropertiesJson,
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final id = 'evt_$now';
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: calendarId,
          title: const Value('Local'),
          notes: const Value('Body text'),
          startUtc: Value(DateTime.utc(2026, 1, 1, 10).millisecondsSinceEpoch),
          endUtc: Value(DateTime.utc(2026, 1, 1, 11).millisecondsSinceEpoch),
          createMeet: Value(createMeet),
          meetUrl: Value(meetUrl),
          reminders: Value(reminders),
          showAs: Value(showAs),
          extendedPropertiesJson: Value(extendedPropertiesJson),
          dirty: const Value(true),
          microsoftAccount: Value(account),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await enqueueOutbox(db, entity: 'event', entityId: id, op: 'create');
  return id;
}

void main() {
  test('pull stores full body html/text, categories, attachments, reminder, showAs, meeting, attendees, timestamps', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Briefing',
            bodyPreview: 'preview',
            body: const MsItemBody(
              contentType: 'html',
              content: '<p>Hello</p>',
            ),
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            showAs: 'workingElsewhere',
            onlineMeetingUrl: 'https://teams.example/join/1',
            onlineMeetingProvider: 'teamsForBusiness',
            onlineMeeting: const MsOnlineMeetingInfo(
              joinUrl: 'https://teams.example/join/1',
            ),
            categories: const ['Project', 'Blue'],
            isReminderOn: true,
            reminderMinutesBeforeStart: 15,
            createdDateTime: DateTime.utc(2026, 2, 1, 8),
            lastModifiedDateTime: DateTime.utc(2026, 2, 20, 9),
            attendees: const [
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Alice',
                  address: 'alice@example.com',
                ),
                type: 'required',
                status: MsAttendeeStatus(response: 'accepted'),
              ),
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Bob',
                  address: 'bob@example.com',
                ),
                type: 'optional',
                status: MsAttendeeStatus(response: 'none'),
              ),
            ],
            attachments: const [
              MsEventAttachment(
                id: 'a1',
                name: 'agenda.pdf',
                contentType: 'application/pdf',
                size: 123,
              ),
            ],
          ),
          MsEvent(
            id: 'e2',
            subject: 'OOF',
            body: const MsItemBody(contentType: 'text', content: 'Plain body'),
            start: _dt('2026-03-02T10:00:00'),
            end: _dt('2026-03-02T11:00:00'),
            showAs: 'oof',
            isReminderOn: false,
          ),
        ],
      };

    await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();

    final rows = await db.select(db.events).get();
    final e1 = rows.firstWhere((e) => e.remoteId == 'e1');
    expect(e1.notes, '<p>Hello</p>');
    expect(e1.showAs, 'workingElsewhere');
    expect(e1.meetUrl, 'https://teams.example/join/1');
    expect(e1.reminders, '[15]');
    expect(e1.createdUtc, DateTime.utc(2026, 2, 1, 8).millisecondsSinceEpoch);
    expect(e1.updatedUtc, DateTime.utc(2026, 2, 20, 9).millisecondsSinceEpoch);
    // body content type stored in extendedPropertiesJson (ms namespace) per plan.
    expect(e1.extendedPropertiesJson, contains('bodyContentType'));
    expect(e1.extendedPropertiesJson, contains('html'));
    expect(e1.extendedPropertiesJson, contains('Project'));
    expect(e1.extendedPropertiesJson, contains('teamsForBusiness'));

    final attendees =
        await (db.select(db.eventAttendees)
              ..where((a) => a.eventId.equals(e1.id))
              ..orderBy([(a) => OrderingTerm.asc(a.email)]))
            .get();
    expect(attendees, hasLength(2));
    expect(attendees[0].email, 'alice@example.com');
    expect(attendees[0].rsvp, 'accepted');
    expect(attendees[0].isOrganizer, false);
    expect(attendees[1].email, 'bob@example.com');
    expect(attendees[1].rsvp, 'none');

    final atts = await db.select(db.eventAttachments).get();
    expect(atts, hasLength(1));
    expect(atts.single.remoteId, 'a1');
    expect(atts.single.name, 'agenda.pdf');
    expect(atts.single.mime, 'application/pdf');
    expect(atts.single.size, 123);
    expect(atts.single.provider, 'microsoft');
    expect(atts.single.url, isNull); // reference only, no binary

    final e2 = rows.firstWhere((e) => e.remoteId == 'e2');
    expect(e2.notes, 'Plain body');
    expect(e2.showAs, 'oof');
    expect(e2.reminders, isNull);
  });

  test('push sends body contentType, categories, reminder, showAs, Teams meeting provider, attendee name', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final id = await _event(
      db,
      calId,
      createMeet: true,
      reminders: '[10]',
      showAs: 'oof',
      extendedPropertiesJson: '{"ms":{"bodyContentType":"html","categories":["A","B"],"onlineMeetingProvider":"teamsForBusiness","isReminderOn":true}}',
    );
    // add attendee row
    await db
        .into(db.eventAttendees)
        .insert(
          EventAttendeesCompanion.insert(
            id: 'att1',
            eventId: id,
            email: 'alice@example.com',
            name: const Value('Alice'),
            rsvp: const Value('accepted'),
            isOrganizer: const Value(false),
            isSelf: const Value(false),
          ),
        );

    final fake = FakeGraph();
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.pushed, 1);
    final body = fake.calls
        .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
        .body!;
    expect(body['body'], {'contentType': 'html', 'content': 'Body text'});
    expect(body['categories'], ['A', 'B']);
    expect(body['isReminderOn'], true);
    expect(body['reminderMinutesBeforeStart'], 10);
    expect(body['showAs'], 'oof');
    // D7: create Teams meeting by default when online meeting is set.
    expect(body['isOnlineMeeting'], true);
    expect(body['onlineMeetingProvider'], 'teamsForBusiness');
    final attendees = (body['attendees'] as List).cast<Map<String, dynamic>>();
    expect(attendees, hasLength(1));
    expect(
      (attendees[0]['emailAddress'] as Map)['address'],
      'alice@example.com',
    );
    expect((attendees[0]['emailAddress'] as Map)['name'], 'Alice');
    expect(attendees[0]['type'], 'required');
  });

  test(
    'push preserves existing join URL by keeping online meeting provider',
    () async {
      final db = _db();
      addTearDown(db.close);
      final calId = await _calendar(db);
      await _event(
        db,
        calId,
        createMeet: false,
        meetUrl: 'https://teams.example/existing',
        extendedPropertiesJson:
            '{"ms":{"onlineMeetingProvider":"teamsForBusiness"}}',
      );
      final fake = FakeGraph();
      await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
      final body = fake.calls
          .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
          .body!;
      expect(body['isOnlineMeeting'], true);
      expect(body['onlineMeetingProvider'], 'teamsForBusiness');
    },
  );

  test(
    'model parses attendee type/status.response and online meeting fields',
    () {
      final e = MsEvent.fromMap({
        'id': 'e1',
        'subject': 's',
        'showAs': 'workingElsewhere',
        'onlineMeetingProvider': 'teamsForBusiness',
        'onlineMeeting': {'joinUrl': 'https://teams.example/j'},
        'attendees': [
          {
            'emailAddress': {'address': 'a@x', 'name': 'A'},
            'type': 'optional',
            'status': {
              'response': 'tentativelyAccepted',
              'time': '2026-01-01T00:00:00Z',
            },
          },
        ],
        'createdDateTime': '2026-01-01T00:00:00Z',
        'lastModifiedDateTime': '2026-01-02T00:00:00Z',
        'categories': ['C1'],
        'isReminderOn': true,
        'reminderMinutesBeforeStart': 30,
        'body': {'contentType': 'text', 'content': 'hi'},
        'attachments': [
          {
            'id': 'att1',
            'name': 'f.txt',
            'contentType': 'text/plain',
            'size': 1,
          },
        ],
      });
      expect(e.showAs, 'workingElsewhere');
      expect(e.onlineMeetingProvider, 'teamsForBusiness');
      expect(e.onlineMeeting?.joinUrl, 'https://teams.example/j');
      expect(e.attendees.single.type, 'optional');
      expect(e.attendees.single.status?.response, 'tentativelyAccepted');
      expect(e.createdDateTime, DateTime.utc(2026, 1, 1));
      expect(e.lastModifiedDateTime, DateTime.utc(2026, 1, 2));
      expect(e.categories, ['C1']);
      expect(e.isReminderOn, true);
      expect(e.reminderMinutesBeforeStart, 30);
      expect(e.body?.contentType, 'text');
      expect(e.body?.content, 'hi');
      expect(e.attachments.single.name, 'f.txt');
    },
  );

  test(
    'push preserves canonical workingElsewhere showAs from pulled event',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeGraph()
        ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
        ..eventsByCalendar = {
          'c1': [
            MsEvent(
              id: 'e1',
              subject: 'Remote',
              start: _dt('2026-03-01T10:00:00'),
              end: _dt('2026-03-01T11:00:00'),
              showAs: 'workingElsewhere',
            ),
          ],
        };

      await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
      final row = (await db.select(db.events).get()).single;
      expect(row.showAs, 'workingElsewhere');

      // Mark dirty and push back; showAs must keep canonical Graph casing.
      await (db.update(db.events)..where((t) => t.id.equals(row.id))).write(
        const EventsCompanion(dirty: Value(true)),
      );
      await enqueueOutbox(db, entity: 'event', entityId: row.id, op: 'update');

      final pusher = FakeGraph();
      final result = await MicrosoftEventPushEngine(
        db,
        pusher,
        'a@x',
      ).pushPending();
      expect(result.pushed, 1);
      final body = pusher.calls
          .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
          .body!;
      expect(body['showAs'], 'workingElsewhere');
    },
  );

  test('pull with isReminderOn true then clear reminders locally pushes isReminderOn false', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Reminded',
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            isReminderOn: true,
            reminderMinutesBeforeStart: 15,
          ),
        ],
      };

    await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
    final row = (await db.select(db.events).get()).single;
    expect(row.reminders, '[15]');

    // Local clear: user removed the reminder.
    await (db.update(db.events)..where((t) => t.id.equals(row.id))).write(
      const EventsCompanion(reminders: Value(null), dirty: Value(true)),
    );
    await enqueueOutbox(db, entity: 'event', entityId: row.id, op: 'update');

    final pusher = FakeGraph();
    await MicrosoftEventPushEngine(db, pusher, 'a@x').pushPending();
    final body = pusher.calls
        .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
        .body!;
    expect(body['isReminderOn'], false);
  });

  test(
    'pull with reminders then add locally pushes isReminderOn true and minutes',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeGraph()
        ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
        ..eventsByCalendar = {
          'c1': [
            MsEvent(
              id: 'e1',
              subject: 'No reminder',
              start: _dt('2026-03-01T10:00:00'),
              end: _dt('2026-03-01T11:00:00'),
              isReminderOn: false,
            ),
          ],
        };

      await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
      final row = (await db.select(db.events).get()).single;
      expect(row.reminders, isNull);

      // Local add: user set a reminder.
      await (db.update(db.events)..where((t) => t.id.equals(row.id))).write(
        const EventsCompanion(reminders: Value('[30]'), dirty: Value(true)),
      );
      await enqueueOutbox(db, entity: 'event', entityId: row.id, op: 'update');

      final pusher = FakeGraph();
      await MicrosoftEventPushEngine(db, pusher, 'a@x').pushPending();
      final body = pusher.calls
          .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
          .body!;
      expect(body['isReminderOn'], true);
      expect(body['reminderMinutesBeforeStart'], 30);
    },
  );

  test('repeated pull is idempotent for attendees and attachments', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Meeting',
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            attendees: const [
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Alice',
                  address: 'alice@example.com',
                ),
              ),
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Bob',
                  address: 'bob@example.com',
                ),
              ),
            ],
            attachments: const [
              MsEventAttachment(id: 'a1', name: 'agenda.pdf'),
            ],
          ),
        ],
      };

    final engine = MicrosoftSyncEngine(db, fake, 'a@x');
    await engine.syncNow();
    await engine.syncNow();

    final rows = await db.select(db.events).get();
    expect(rows, hasLength(1));
    final eventId = rows.single.id;
    final attendees = await (db.select(
      db.eventAttendees,
    )..where((a) => a.eventId.equals(eventId))).get();
    expect(attendees, hasLength(2));
    final atts = await (db.select(
      db.eventAttachments,
    )..where((a) => a.eventId.equals(eventId))).get();
    expect(atts, hasLength(1));
  });

  test(
    'remote removal of all attendees and attachments clears local rows',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeGraph()
        ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
        ..eventsByCalendar = {
          'c1': [
            MsEvent(
              id: 'e1',
              subject: 'Meeting',
              start: _dt('2026-03-01T10:00:00'),
              end: _dt('2026-03-01T11:00:00'),
              attendees: const [
                MsAttendee(
                  emailAddress: MsEmailAddress(
                    name: 'Alice',
                    address: 'alice@example.com',
                  ),
                ),
              ],
              attachments: const [
                MsEventAttachment(id: 'a1', name: 'agenda.pdf'),
              ],
            ),
          ],
        };

      final engine = MicrosoftSyncEngine(db, fake, 'a@x');
      await engine.syncNow();

      final eventId = (await db.select(db.events).get()).single.id;
      expect(
        await (db.select(
          db.eventAttendees,
        )..where((a) => a.eventId.equals(eventId))).get(),
        hasLength(1),
      );
      expect(
        await (db.select(
          db.eventAttachments,
        )..where((a) => a.eventId.equals(eventId))).get(),
        hasLength(1),
      );

      // Remote now reports the event with no attendees/attachments.
      fake.eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Meeting',
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            attendees: const [],
            attachments: const [],
          ),
        ],
      };
      await engine.syncNow();

      expect(
        await (db.select(
          db.eventAttendees,
        )..where((a) => a.eventId.equals(eventId))).get(),
        isEmpty,
      );
      expect(
        await (db.select(
          db.eventAttachments,
        )..where((a) => a.eventId.equals(eventId))).get(),
        isEmpty,
      );
    },
  );

  test('pull omitting attachments/categories/reminders/body preserves stored values', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Briefing',
            body: const MsItemBody(
              contentType: 'html',
              content: '<p>Hello</p>',
            ),
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            categories: const ['Project'],
            isReminderOn: true,
            reminderMinutesBeforeStart: 15,
            onlineMeetingProvider: 'teamsForBusiness',
            attendees: const [
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Alice',
                  address: 'alice@example.com',
                ),
              ),
            ],
            attachments: const [
              MsEventAttachment(id: 'a1', name: 'agenda.pdf'),
            ],
          ),
        ],
      };

    final engine = MicrosoftSyncEngine(db, fake, 'a@x');
    await engine.syncNow();

    final before = (await db.select(db.events).get()).single;
    expect(before.extendedPropertiesJson, contains('Project'));
    expect(before.extendedPropertiesJson, contains('html'));
    expect(before.extendedPropertiesJson, contains('teamsForBusiness'));
    expect(before.reminders, '[15]');
    expect(
      await (db.select(
        db.eventAttachments,
      )..where((a) => a.eventId.equals(before.id))).get(),
      hasLength(1),
    );

    // Real $select shape: fields omitted entirely (not present as empty).
    fake.eventsByCalendar = {
      'c1': [
        MsEvent.fromMap({
          'id': 'e1',
          'subject': 'Briefing updated',
          'start': {'dateTime': '2026-03-01T10:00:00', 'timeZone': 'UTC'},
          'end': {'dateTime': '2026-03-01T11:00:00', 'timeZone': 'UTC'},
          'type': 'singleInstance',
          'isCancelled': false,
          'isAllDay': false,
        }),
      ],
    };
    await engine.syncNow();

    final after = (await db.select(db.events).get()).single;
    expect(after.title, 'Briefing updated');
    expect(after.reminders, '[15]');
    expect(after.extendedPropertiesJson, contains('Project'));
    expect(after.extendedPropertiesJson, contains('html'));
    expect(after.extendedPropertiesJson, contains('teamsForBusiness'));
    final atts = await (db.select(
      db.eventAttachments,
    )..where((a) => a.eventId.equals(after.id))).get();
    expect(atts, hasLength(1));
    expect(atts.single.name, 'agenda.pdf');
    final attendees = await (db.select(
      db.eventAttendees,
    )..where((a) => a.eventId.equals(after.id))).get();
    expect(attendees, hasLength(1));
  });

  test('pull explicitly including empty attachments/categories and null reminders clears them', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Briefing',
            body: const MsItemBody(contentType: 'html', content: '<p>x</p>'),
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            categories: const ['Project'],
            isReminderOn: true,
            reminderMinutesBeforeStart: 15,
            onlineMeetingProvider: 'teamsForBusiness',
            attachments: const [
              MsEventAttachment(id: 'a1', name: 'agenda.pdf'),
            ],
          ),
        ],
      };

    final engine = MicrosoftSyncEngine(db, fake, 'a@x');
    await engine.syncNow();

    // Explicitly present but empty/null: should clear.
    fake.eventsByCalendar = {
      'c1': [
        MsEvent.fromMap({
          'id': 'e1',
          'subject': 'Briefing',
          'start': {'dateTime': '2026-03-01T10:00:00', 'timeZone': 'UTC'},
          'end': {'dateTime': '2026-03-01T11:00:00', 'timeZone': 'UTC'},
          'type': 'singleInstance',
          'isCancelled': false,
          'isAllDay': false,
          'body': {'contentType': '', 'content': ''},
          'categories': <String>[],
          'attachments': <Map<String, dynamic>>[],
          'isReminderOn': null,
          'reminderMinutesBeforeStart': null,
          'onlineMeetingProvider': null,
        }),
      ],
    };
    await engine.syncNow();

    final after = (await db.select(db.events).get()).single;
    expect(after.reminders, isNull);
    final ext = after.extendedPropertiesJson ?? '';
    expect(ext.contains('Project'), isFalse);
    expect(ext.contains('bodyContentType'), isFalse);
    expect(ext.contains('teamsForBusiness'), isFalse);
    final atts = await (db.select(
      db.eventAttachments,
    )..where((a) => a.eventId.equals(after.id))).get();
    expect(atts, isEmpty);
  });

  test(
    'push sends explicit empty attendees and categories when cleared locally',
    () async {
      final db = _db();
      addTearDown(db.close);
      final calId = await _calendar(db);
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      final id = 'evt_clear';
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              id: id,
              calendarId: calId,
              title: const Value('Local'),
              notes: const Value('Body'),
              startUtc: Value(
                DateTime.utc(2026, 1, 1, 10).millisecondsSinceEpoch,
              ),
              endUtc: Value(
                DateTime.utc(2026, 1, 1, 11).millisecondsSinceEpoch,
              ),
              extendedPropertiesJson: const Value('{"ms":{"categories":[]}}'),
              dirty: const Value(true),
              microsoftAccount: const Value('a@x'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await enqueueOutbox(db, entity: 'event', entityId: id, op: 'update');

      final fake = FakeGraph();
      await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
      final body = fake.calls
          .lastWhere((c) => c.method == 'PATCH' || c.method == 'POST')
          .body!;
      expect(body['attendees'], isEmpty);
      expect(body['categories'], isEmpty);
    },
  );

  test('pull marks attendee as isSelf when email matches account', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'e1',
            subject: 'Meeting',
            start: _dt('2026-03-01T10:00:00'),
            end: _dt('2026-03-01T11:00:00'),
            attendees: const [
              MsAttendee(
                emailAddress: MsEmailAddress(name: 'Me', address: 'A@X'),
                type: 'required',
              ),
              MsAttendee(
                emailAddress: MsEmailAddress(
                  name: 'Other',
                  address: 'other@example.com',
                ),
                type: 'required',
              ),
            ],
          ),
        ],
      };

    await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
    final rows = await (db.select(
      db.eventAttendees,
    )..orderBy([(a) => OrderingTerm.asc(a.email)])).get();
    expect(rows, hasLength(2));
    final me = rows.firstWhere((r) => r.email.toLowerCase() == 'a@x');
    final other = rows.firstWhere((r) => r.email == 'other@example.com');
    expect(me.isSelf, true);
    expect(other.isSelf, false);
  });
}
