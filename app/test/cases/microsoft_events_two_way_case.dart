// Two-way Microsoft Calendar sync: push, recurrence, exceptions and account
// stamping. Uses an in-memory Drift DB and a fake Graph client; no network.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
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
  int conflictsBeforeSuccess = 0;
  bool failCreateWithAuth = false;
  bool failCreateWithRateLimit = false;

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
    if (method == 'POST' && failCreateWithAuth) {
      throw MicrosoftGraphException(401, 'unauthorized');
    }
    if (method == 'POST' && failCreateWithRateLimit) {
      throw MicrosoftGraphException(429, 'throttled', retryAfterSec: 2);
    }
    if (method == 'PATCH') {
      final patches = calls.where((c) => c.method == 'PATCH').length;
      if (patches <= conflictsBeforeSuccess) {
        throw MicrosoftGraphException(412, 'precondition failed');
      }
      return {'id': 'r1', '@odata.etag': 'W/$patches-updated'};
    }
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
  bool readOnly = false,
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
          readOnly: Value(readOnly),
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
  String title = 'Local',
  String? rrule,
  String? remoteId,
  String? etag,
  String op = 'create',
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final id = 'evt_${remoteId ?? op}_$now';
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: calendarId,
          title: Value(title),
          notes: const Value('Notes'),
          location: const Value('Room 1'),
          startUtc: Value(DateTime.utc(2026, 1, 1, 10).millisecondsSinceEpoch),
          endUtc: Value(DateTime.utc(2026, 1, 1, 11).millisecondsSinceEpoch),
          rrule: Value(rrule),
          remoteId: Value(remoteId),
          remoteEtag: Value(etag),
          dirty: const Value(true),
          microsoftAccount: Value(account),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await enqueueOutbox(db, entity: 'event', entityId: id, op: op);
  return id;
}

Map<String, dynamic> _lastPost(FakeGraph fake) =>
    fake.calls.lastWhere((c) => c.method == 'POST').body!;

void main() {
  test('single event create, update and delete reach Graph', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final id = await _event(db, calId);
    final fake = FakeGraph();

    var result = await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
    expect(result.pushed, 1);
    final created = _lastPost(fake);
    expect(created['subject'], 'Local');
    expect(created['body'], {'contentType': 'text', 'content': 'Notes'});
    expect(created['location'], {'displayName': 'Room 1'});
    expect(created['isAllDay'], false);
    expect((created['start'] as Map)['timeZone'], 'UTC');
    expect(created.containsKey('recurrence'), false);
    final row = await (db.select(
      db.events,
    )..where((e) => e.id.equals(id))).getSingle();
    expect(row.remoteId, 'r1');
    expect(row.remoteEtag, 'W/1');
    expect(row.dirty, false);
    expect(await db.select(db.outbox).get(), isEmpty);

    await (db.update(db.events)..where((e) => e.id.equals(id))).write(
      const EventsCompanion(title: Value('Edited'), dirty: Value(true)),
    );
    await enqueueOutbox(db, entity: 'event', entityId: id, op: 'update');
    result = await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
    expect(result.pushed, 1);
    final patch = fake.calls.lastWhere((c) => c.method == 'PATCH');
    expect(patch.headers, {'If-Match': 'W/1'});
    expect(patch.body!['subject'], 'Edited');

    await (db.update(db.events)..where((e) => e.id.equals(id))).write(
      const EventsCompanion(deletedAt: Value(1), dirty: Value(true)),
    );
    await enqueueOutbox(db, entity: 'event', entityId: id, op: 'delete');
    result = await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
    expect(result.pushed, 1);
    expect(
      fake.calls.lastWhere((c) => c.method == 'DELETE').path,
      '/me/calendars/c1/events/r1',
    );
    expect(await db.select(db.outbox).get(), isEmpty);
  });

  test('series master creates, patches and deletes with recurrence', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final id = await _event(
      db,
      calId,
      rrule: 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;WKST=SU;COUNT=6',
    );
    final fake = FakeGraph();
    await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();

    final recurrence = _lastPost(fake)['recurrence'] as Map<String, dynamic>;
    final pattern = recurrence['pattern'] as Map<String, dynamic>;
    final range = recurrence['range'] as Map<String, dynamic>;
    expect(pattern['type'], 'weekly');
    expect(pattern['interval'], 2);
    expect(pattern['daysOfWeek'], ['monday', 'wednesday']);
    expect(pattern['firstDayOfWeek'], 'sunday');
    expect(range['type'], 'numbered');
    expect(range['numberOfOccurrences'], 6);

    await (db.update(db.events)..where((e) => e.id.equals(id))).write(
      const EventsCompanion(title: Value('Series edited'), dirty: Value(true)),
    );
    await enqueueOutbox(db, entity: 'event', entityId: id, op: 'update');
    await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
    final patch = fake.calls.lastWhere((c) => c.method == 'PATCH');
    expect((patch.body!['recurrence'] as Map).isNotEmpty, true);

    await (db.update(db.events)..where((e) => e.id.equals(id))).write(
      const EventsCompanion(deletedAt: Value(1)),
    );
    await enqueueOutbox(db, entity: 'event', entityId: id, op: 'delete');
    await MicrosoftEventPushEngine(db, fake, 'a@x').pushPending();
    expect(fake.calls.where((c) => c.method == 'DELETE'), hasLength(1));
  });

  test('RRULE round trips for daily, weekly, monthly and yearly', () async {
    final start = DateTime.utc(2026, 1, 5, 10);
    const rules = [
      'FREQ=DAILY;INTERVAL=2;COUNT=5',
      'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;WKST=SU',
      'FREQ=MONTHLY;BYMONTHDAY=15;COUNT=4',
      'FREQ=MONTHLY;BYDAY=-1FR',
      'FREQ=YEARLY;INTERVAL=2;BYMONTH=3;BYMONTHDAY=10',
      'FREQ=YEARLY;BYMONTH=6;BYDAY=2MO',
    ];
    for (final rule in rules) {
      final graph = rruleToGraph(rule, startDate: start);
      final model = MsRecurrence.fromMap(graph);
      expect(graphToRrule(model), rule, reason: 'round trip for $rule');
    }
  });

  test('WEEKDAYS preset maps to Graph weekly Mon-Fri pattern', () {
    final graph = rruleToGraph(
      'FREQ=WEEKDAYS;COUNT=3',
      startDate: DateTime.utc(2026, 1, 2, 10),
    );
    final pattern = graph['pattern'] as Map<String, dynamic>;
    expect(pattern['type'], 'weekly');
    expect(pattern['daysOfWeek'], [
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
    ]);
    expect((graph['range'] as Map<String, dynamic>)['numberOfOccurrences'], 3);
  });

  test(
    'no-remote calendar defers event outbox op until calendar linked',
    () async {
      final db = _db();
      addTearDown(db.close);
      final calId = await _calendar(db, remoteId: '');
      await _event(db, calId);
      final fake = FakeGraph();

      final first = await MicrosoftEventPushEngine(
        db,
        fake,
        'a@x',
      ).pushPending();
      expect(first.pushed, 0);
      final op = await db.select(db.outbox).getSingle();
      expect(op.lastError, 'no remote calendar');
      expect(fake.calls, isEmpty);

      await (db.update(db.calendars)..where((c) => c.id.equals(calId))).write(
        const CalendarsCompanion(remoteId: Value('remote-cal')),
      );
      await (db.update(db.outbox)..where((o) => o.id.equals(op.id))).write(
        const OutboxCompanion(nextTryAt: Value(null)),
      );
      final second = await MicrosoftEventPushEngine(
        db,
        fake,
        'a@x',
      ).pushPending();
      expect(second.pushed, 1);
      expect(fake.calls.any((c) => c.method == 'POST'), isTrue);
    },
  );

  test('unsupported recurrence stays dirty and is reported', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final id = await _event(db, calId, rrule: 'FREQ=HOURLY;INTERVAL=1');
    final fake = FakeGraph();
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.pushed, 0);
    expect(result.followUps, contains('unsupported recurrence'));
    expect(fake.calls, isEmpty);
    final row = await (db.select(
      db.events,
    )..where((e) => e.id.equals(id))).getSingle();
    expect(row.dirty, true);
    expect(await db.select(db.outbox).get(), hasLength(1));
    final notes = await db.select(db.syncState).get();
    expect(notes.any((n) => n.value == 'unsupported recurrence'), true);
  });

  test(
    'pull stores master and exception but not ordinary occurrences',
    () async {
      final db = _db();
      addTearDown(db.close);
      final fake = FakeGraph()
        ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
        ..eventsByCalendar = {
          'c1': [
            MsEvent(
              id: 'master1',
              subject: 'Standup',
              type: 'seriesMaster',
              start: _dt('2026-01-05T10:00:00'),
              end: _dt('2026-01-05T10:30:00'),
              recurrence: MsRecurrence.fromMap(
                rruleToGraph(
                  'FREQ=DAILY;COUNT=3',
                  startDate: DateTime.utc(2026, 1, 5),
                ),
              ),
            ),
            MsEvent(
              id: 'occ1',
              subject: 'Standup',
              type: 'occurrence',
              seriesMasterId: 'master1',
              start: _dt('2026-01-06T10:00:00'),
              end: _dt('2026-01-06T10:30:00'),
            ),
            MsEvent(
              id: 'exc1',
              subject: 'Standup moved',
              type: 'exception',
              seriesMasterId: 'master1',
              start: _dt('2026-01-07T11:00:00'),
              end: _dt('2026-01-07T11:30:00'),
            ),
          ],
        };
      await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
      final rows = await db.select(db.events).get();
      expect(rows, hasLength(2));
      final master = rows.firstWhere((e) => e.remoteId == 'master1');
      expect(master.rrule, 'FREQ=DAILY;COUNT=3');
      expect(master.recurringMasterId, isNull);
      final exception = rows.firstWhere((e) => e.remoteId == 'exc1');
      expect(exception.recurringMasterId, master.id);
      expect(
        exception.originalStart,
        DateTime.utc(2026, 1, 7, 11).millisecondsSinceEpoch,
      );
      expect(rows.any((e) => e.remoteId == 'occ1'), false);
    },
  );

  test('absent series master is fetched once from Graph', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'exc1',
            subject: 'Moved',
            type: 'exception',
            seriesMasterId: 'master1',
            start: _dt('2026-01-07T11:00:00'),
            end: _dt('2026-01-07T11:30:00'),
          ),
        ],
      }
      ..getResponses.addAll({
        '/me/calendars/c1/events/master1': {
          'id': 'master1',
          'subject': 'Standup',
          'seriesMasterId': '',
          'type': 'seriesMaster',
          'start': {'dateTime': '2026-01-05T10:00:00', 'timeZone': 'UTC'},
          'end': {'dateTime': '2026-01-05T10:30:00', 'timeZone': 'UTC'},
          'recurrence': rruleToGraph(
            'FREQ=WEEKLY;BYDAY=MO',
            startDate: DateTime.utc(2026, 1, 5),
          ),
        },
      });
    await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
    final rows = await db.select(db.events).get();
    expect(rows, hasLength(2));
    final master = rows.firstWhere((e) => e.remoteId == 'master1');
    expect(master.rrule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(
      fake.calls.where((c) => c.path == '/me/calendars/c1/events/master1'),
      hasLength(1),
    );
  });

  test('dirty local event is never overwritten by a pull', () async {
    final db = _db();
    addTearDown(db.close);
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)]
      ..eventsByCalendar = {
        'c1': [
          MsEvent(
            id: 'r1',
            subject: 'Remote title',
            start: _dt('2026-01-01T10:00:00'),
            end: _dt('2026-01-01T11:00:00'),
          ),
        ],
      };
    final engine = MicrosoftSyncEngine(db, fake, 'a@x');
    await engine.syncNow();
    await (db.update(db.events)).write(
      const EventsCompanion(title: Value('Local title'), dirty: Value(true)),
    );
    await engine.syncNow();
    final row = (await db.select(db.events).get()).single;
    expect(row.title, 'Local title');
    expect(row.dirty, true);
  });

  test(
    'repository stamps the Microsoft account on create, edit and delete',
    () async {
      final db = _db();
      addTearDown(db.close);
      final repo = EventRepository(db, OccurrenceRepository(db));
      final calId = await _calendar(db);
      final id = await repo.createEvent(
        calendarId: calId,
        title: 'Local create',
        startUtc: DateTime.utc(2026, 1, 1, 10),
        endUtc: DateTime.utc(2026, 1, 1, 11),
      );
      var row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(id))).getSingle();
      expect(row.microsoftAccount, 'a@x');
      expect(row.googleAccount, isNull);
      expect(row.dirty, true);

      await repo.editOccurrence(
        id,
        DateTime.utc(2026, 1, 1, 10),
        scope: EditScope.all,
        title: 'Local edit',
      );
      row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(id))).getSingle();
      expect(row.microsoftAccount, 'a@x');
      expect(row.title, 'Local edit');

      await repo.deleteEvent(id);
      row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(id))).getSingle();
      expect(row.microsoftAccount, 'a@x');
      expect(row.deletedAt, isNotNull);
      expect(
        await (db.select(
          db.outbox,
        )..where((o) => o.entity.equals('event'))).get(),
        isNotEmpty,
      );
    },
  );

  test('syncNow pushes local events before the pull loop', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    await _event(db, calId, title: 'Local create');
    final fake = FakeGraph()
      ..calendars = [const MsCalendar(id: 'c1', name: 'Work', canEdit: true)];
    await MicrosoftSyncEngine(db, fake, 'a@x').syncNow();
    expect(fake.calls.where((c) => c.method == 'POST'), hasLength(1));
    final row = await (db.select(
      db.events,
    )..where((e) => e.microsoftAccount.equals('a@x'))).getSingle();
    expect(row.remoteId, 'r1');
    expect(row.dirty, false);
    expect(await db.select(db.outbox).get(), isEmpty);
  });

  test('auth failure flags the engine and keeps the op for retry', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    await _event(db, calId);
    final fake = FakeGraph()..failCreateWithAuth = true;
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.authFailure, true);
    expect(result.pushed, 0);
    final op = (await db.select(db.outbox).get()).single;
    expect(op.attempts, 1);
    expect(op.nextTryAt, isNotNull);
    expect(op.lastError, contains('auth 401'));
  });

  test('429 leaves the op queued with a delayed retry', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    await _event(db, calId);
    final fake = FakeGraph()..failCreateWithRateLimit = true;
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.pushed, 0);
    final op = (await db.select(db.outbox).get()).single;
    expect(op.lastError, 'rate limited');
    expect(op.nextTryAt, greaterThan(DateTime.now().millisecondsSinceEpoch));
  });

  test('412 refetches once and retries with the fresh etag', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final id = await _event(
      db,
      calId,
      remoteId: 'r1',
      etag: 'W/old',
      op: 'update',
    );
    final fake = FakeGraph()
      ..conflictsBeforeSuccess = 1
      ..getResponses.addAll({
        '/me/calendars/c1/events/r1': {'id': 'r1', '@odata.etag': 'W/fresh'},
      });
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.pushed, 1);
    final patches = fake.calls.where((c) => c.method == 'PATCH').toList();
    expect(patches, hasLength(2));
    expect(patches.first.headers, {'If-Match': 'W/old'});
    expect(patches.last.headers, {'If-Match': 'W/fresh'});
    final row = await (db.select(
      db.events,
    )..where((e) => e.id.equals(id))).getSingle();
    expect(row.remoteEtag, 'W/2-updated');
    expect(await db.select(db.outbox).get(), isEmpty);
  });

  test('rows stamped for another account are never pushed', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    await _event(db, calId, account: 'b@x');
    final fake = FakeGraph();
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.pushed, 0);
    expect(fake.calls, isEmpty);
    expect(await db.select(db.outbox).get(), hasLength(1));
  });

  test(
    'local single-occurrence edit is kept without POSTing a new event',
    () async {
      final db = _db();
      addTearDown(db.close);
      final calId = await _calendar(db);
      final repo = EventRepository(db, OccurrenceRepository(db));
      final masterId = 'master-synced';
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              id: masterId,
              calendarId: calId,
              title: const Value('Standup'),
              rrule: const Value('FREQ=DAILY;COUNT=5'),
              startUtc: Value(
                DateTime.utc(2026, 1, 5, 10).millisecondsSinceEpoch,
              ),
              endUtc: Value(
                DateTime.utc(2026, 1, 5, 10, 30).millisecondsSinceEpoch,
              ),
              remoteId: const Value('master1'),
              dirty: const Value(false),
              microsoftAccount: const Value('a@x'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final exId = await repo.editOccurrence(
        masterId,
        DateTime.utc(2026, 1, 6, 10),
        scope: EditScope.single,
        title: 'Moved occurrence',
      );
      var ex = await (db.select(
        db.events,
      )..where((e) => e.id.equals(exId))).getSingle();
      expect(ex.recurringMasterId, masterId);
      expect(ex.remoteId, isNull);
      expect(ex.dirty, true);

      final fake = FakeGraph();
      final result = await MicrosoftEventPushEngine(
        db,
        fake,
        'a@x',
      ).pushPending();

      expect(result.pushed, 0);
      expect(result.skipped, 1);
      expect(result.followUps, contains('occurrence without remote id'));
      expect(fake.calls, isEmpty);
      ex = await (db.select(
        db.events,
      )..where((e) => e.id.equals(exId))).getSingle();
      expect(ex.remoteId, isNull);
      expect(ex.dirty, true);
      expect(ex.title, 'Moved occurrence');
      expect(await db.select(db.outbox).get(), isEmpty);
      final followUpNotes = await (db.select(
        db.syncState,
      )..where((s) => s.value.equals('occurrence without remote id'))).get();
      expect(followUpNotes, hasLength(1));
    },
  );

  test('occurrence delete without a remote id is a follow-up', () async {
    final db = _db();
    addTearDown(db.close);
    final calId = await _calendar(db);
    final masterId = await _event(db, calId, remoteId: 'master1', op: 'update');
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: 'exception1',
            calendarId: calId,
            title: const Value('Moved occurrence'),
            recurringMasterId: Value(masterId),
            originalStart: Value(now),
            deletedAt: Value(now),
            dirty: const Value(true),
            microsoftAccount: const Value('a@x'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await enqueueOutbox(
      db,
      entity: 'event',
      entityId: 'exception1',
      op: 'delete',
    );
    final fake = FakeGraph();
    final result = await MicrosoftEventPushEngine(
      db,
      fake,
      'a@x',
    ).pushPending();
    expect(result.followUps, contains('occurrence without remote id'));
    expect(fake.calls.where((c) => c.method == 'DELETE'), isEmpty);
    expect(await db.select(db.outbox).get(), isEmpty);
    final row = await (db.select(
      db.events,
    )..where((e) => e.id.equals('exception1'))).getSingle();
    expect(row.dirty, true);
  });
}
