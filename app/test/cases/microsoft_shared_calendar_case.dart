import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_shared_calendar_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake Graph transport answering `/users/{owner}/calendars` listings and
/// per-calendar `calendarView` windows. Records request paths so tests can
/// assert the bounded window, and can fail listings or event fetches with a
/// chosen status.
class FakeSharedGraph implements MicrosoftGraphRequestClient {
  FakeSharedGraph({
    this.ownerCalendars = const [],
    this.eventsByCalendar = const {},
    this.listStatus,
    this.eventsStatus,
  });

  List<Map<String, dynamic>> ownerCalendars;
  Map<String, List<Map<String, dynamic>>> eventsByCalendar;
  int? listStatus;
  int? eventsStatus;
  final List<String> seenPaths = [];
  final List<Map<String, String>?> seenHeaders = [];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    seenPaths.add(path);
    seenHeaders.add(headers == null ? null : Map.of(headers));
    if (path.contains('calendarView')) {
      if (eventsStatus != null) {
        throw MicrosoftGraphException(eventsStatus!, 'error');
      }
      final after = path.split('/calendars/')[1].split('/calendarView')[0];
      final calendarId = Uri.decodeComponent(after);
      return {'value': eventsByCalendar[calendarId] ?? []};
    }
    if (path.contains('/calendars')) {
      if (listStatus != null) {
        throw MicrosoftGraphException(listStatus!, 'error');
      }
      return {'value': ownerCalendars};
    }
    throw MicrosoftGraphException(0, 'unexpected path');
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

const _owner = 'owner@example.com';

Map<String, dynamic> _calendarJson(String id, String name) => {
  'id': id,
  'name': name,
  'hexColor': '#ff0000',
  'isSharedWithMe': true,
  'canEdit': false,
  'owner': {'name': 'Owner', 'address': _owner},
};

Map<String, dynamic> _timedEventJson(String id, String subject) => {
  'id': id,
  'subject': subject,
  'bodyPreview': 'preview $id',
  'start': {'dateTime': '2026-03-01T10:00:00', 'timeZone': 'UTC'},
  'end': {'dateTime': '2026-03-01T11:00:00', 'timeZone': 'UTC'},
  'isAllDay': false,
  'location': {'displayName': 'Room'},
};

/// Event whose mailbox zone is not UTC. Graph honours the UTC Prefer header
/// by returning the wall-clock shifted to UTC; the raw shape below pins the
/// pre-header server value the client must never misread as UTC.
Map<String, dynamic> _nonUtcEventJson(String id, String subject) => {
  'id': id,
  'subject': subject,
  'start': {
    'dateTime': '2026-03-01T10:00:00-08:00',
    'timeZone': 'Pacific Standard Time',
  },
  'end': {
    'dateTime': '2026-03-01T11:00:00-08:00',
    'timeZone': 'Pacific Standard Time',
  },
  'isAllDay': false,
};

Map<String, dynamic> _allDayEventJson(String id, String subject) => {
  'id': id,
  'subject': subject,
  'start': {'dateTime': '2026-03-02T00:00:00', 'timeZone': 'UTC'},
  'end': {'dateTime': '2026-03-03T00:00:00', 'timeZone': 'UTC'},
  'isAllDay': true,
};

void main() {
  test('lists and imports shared calendars with owner stamp', () async {
    final db = _db();
    addTearDown(db.close);
    final client = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Team'), _calendarJson('c2', 'Fam')],
      eventsByCalendar: {
        'c1': [_timedEventJson('e1', 'Standup'), _allDayEventJson('e2', 'Off')],
      },
    );
    final listed = await MicrosoftSharedCalendarImport.listOwnerCalendars(
      client,
      _owner,
    );
    expect(listed.map((c) => c.id), ['c1', 'c2']);
    expect(
      client.seenPaths.single,
      contains('/users/${Uri.encodeComponent(_owner)}/calendars'),
    );

    final result = await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: client,
      owner: _owner,
      selected: [listed.first],
    );
    expect(result.calendars, 1);
    expect(result.events, 2);

    final calendars = await db.select(db.calendars).get();
    expect(calendars, hasLength(1));
    final cal = calendars.single;
    expect(cal.remoteId, 'c1');
    expect(cal.source, 'microsoft');
    expect(cal.microsoftAccount, _owner);
    expect(cal.shared, true);
    expect(cal.readOnly, true);
    expect(cal.id, MicrosoftSharedCalendarImport.localCalendarId(_owner, 'c1'));

    final events = await db.select(db.events).get();
    expect(events, hasLength(2));
    for (final e in events) {
      expect(e.calendarId, cal.id);
      expect(e.microsoftAccount, _owner);
    }
    final timed = events.firstWhere((e) => e.remoteId == 'e1');
    expect(timed.title, 'Standup');
    expect(timed.startUtc, DateTime.utc(2026, 3, 1, 10).millisecondsSinceEpoch);
    expect(timed.endUtc, DateTime.utc(2026, 3, 1, 11).millisecondsSinceEpoch);
    expect(timed.isAllDay, false);
    final allDay = events.firstWhere((e) => e.remoteId == 'e2');
    expect(allDay.isAllDay, true);
    expect(allDay.startDate, '2026-03-02');
    expect(allDay.endDate, '2026-03-03');
  });

  test('re-import updates existing rows without duplicating', () async {
    final db = _db();
    addTearDown(db.close);
    final client = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Team')],
      eventsByCalendar: {
        'c1': [_timedEventJson('e1', 'Standup')],
      },
    );
    List<MsCalendar> listed =
        await MicrosoftSharedCalendarImport.listOwnerCalendars(client, _owner);
    await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: client,
      owner: _owner,
      selected: listed,
    );
    // Remote renames and edits, then a second import of the same rows.
    client.ownerCalendars = [_calendarJson('c1', 'Team v2')];
    client.eventsByCalendar = {
      'c1': [_timedEventJson('e1', 'Standup v2')],
    };
    listed = await MicrosoftSharedCalendarImport.listOwnerCalendars(
      client,
      _owner,
    );
    final result = await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: client,
      owner: _owner.toUpperCase(),
      selected: listed,
    );
    expect(result.calendars, 1);
    expect(result.events, 1);
    expect(await db.select(db.calendars).get(), hasLength(1));
    expect(await db.select(db.events).get(), hasLength(1));
    final cal = (await db.select(db.calendars).get()).single;
    expect(cal.name, 'Team v2');
    expect(cal.shared, true);
    expect(cal.microsoftAccount, _owner);
    final event = (await db.select(db.events).get()).single;
    expect(event.title, 'Standup v2');
  });

  test('401/403 map to auth failure, 404 to not found', () async {
    final db = _db();
    addTearDown(db.close);
    for (final status in [401, 403]) {
      final client = FakeSharedGraph(listStatus: status);
      try {
        await MicrosoftSharedCalendarImport.listOwnerCalendars(client, _owner);
        fail('expected auth failure for $status');
      } on SharedCalendarImportException catch (e) {
        expect(e.kind, SharedCalendarImportFailure.auth);
        expect('$e', isNot(contains(_owner)));
      }
    }
    final notFound = FakeSharedGraph(listStatus: 404);
    try {
      await MicrosoftSharedCalendarImport.listOwnerCalendars(notFound, _owner);
      fail('expected not found');
    } on SharedCalendarImportException catch (e) {
      expect(e.kind, SharedCalendarImportFailure.notFound);
    }
    // Auth failure while fetching events surfaces the same typed failure
    // without the owner address.
    final eventsAuth = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Team')],
      eventsStatus: 403,
    );
    try {
      await MicrosoftSharedCalendarImport.importCalendars(
        db: db,
        client: eventsAuth,
        owner: _owner,
        selected: const [MsCalendar(id: 'c1', name: 'Team')],
      );
      fail('expected auth failure on events');
    } on SharedCalendarImportException catch (e) {
      expect(e.kind, SharedCalendarImportFailure.auth);
      expect('$e', isNot(contains(_owner)));
    }
    // Transient failures propagate typed so callers keep the retry signal.
    final rateLimited = FakeSharedGraph(listStatus: 429);
    expect(
      () =>
          MicrosoftSharedCalendarImport.listOwnerCalendars(rateLimited, _owner),
      throwsA(isA<MicrosoftGraphException>()),
    );
  });

  test('calendarView request carries the bounded window', () async {
    final db = _db();
    addTearDown(db.close);
    final client = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Team')],
      eventsByCalendar: {
        'c1': [_timedEventJson('e1', 'Standup')],
      },
    );
    final start = DateTime.utc(2026, 1, 1);
    final end = DateTime.utc(2026, 4, 1);
    await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: client,
      owner: _owner,
      selected: const [MsCalendar(id: 'c1', name: 'Team')],
      windowStart: start,
      windowEnd: end,
    );
    final viewPath = client.seenPaths.firstWhere(
      (p) => p.contains('calendarView'),
    );
    expect(viewPath, contains(Uri.encodeComponent(start.toIso8601String())));
    expect(viewPath, contains(Uri.encodeComponent(end.toIso8601String())));
    expect(viewPath, contains(Uri.encodeComponent(_owner)));

    // Default window is now-30d to now+90d when the caller passes none.
    final defaults = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Team')],
    );
    final before = DateTime.now().toUtc();
    await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: defaults,
      owner: _owner,
      selected: const [MsCalendar(id: 'c1', name: 'Team')],
    );
    final defaultPath = defaults.seenPaths.firstWhere(
      (p) => p.contains('calendarView'),
    );
    final startParam = defaultPath.split('startDateTime=')[1].split('&').first;
    final endParam = defaultPath.split('endDateTime=')[1].split('&').first;
    final parsedStart = DateTime.parse(Uri.decodeComponent(startParam)).toUtc();
    final parsedEnd = DateTime.parse(Uri.decodeComponent(endParam)).toUtc();
    expect(
      parsedStart.difference(before.subtract(const Duration(days: 30))).abs(),
      lessThan(const Duration(hours: 1)),
    );
    expect(
      parsedEnd.difference(before.add(const Duration(days: 90))).abs(),
      lessThan(const Duration(hours: 1)),
    );
  });

  test(
    'calendarView sends UTC Prefer header; non-UTC wall-clock maps right',
    () async {
      final db = _db();
      addTearDown(db.close);
      final client = FakeSharedGraph(
        ownerCalendars: [_calendarJson('c1', 'Team')],
        eventsByCalendar: {
          'c1': [
            _nonUtcEventJson('e9', 'Sync'),
            _timedEventJson('e1', 'Standup'),
          ],
        },
      );
      await MicrosoftSharedCalendarImport.importCalendars(
        db: db,
        client: client,
        owner: _owner,
        selected: const [MsCalendar(id: 'c1', name: 'Team')],
      );
      final viewIndex = client.seenPaths.indexWhere(
        (p) => p.contains('calendarView'),
      );
      expect(viewIndex, greaterThanOrEqualTo(0));
      // Same contract as the own-account pull: Graph normalises start/end to
      // UTC so the stored wall-clock is the true instant.
      expect(
        client.seenHeaders[viewIndex]?['Prefer'],
        'outlook.timezone="UTC"',
      );
      final events = await db.select(db.events).get();
      expect(events, hasLength(2));
      // 10:00 at UTC-8 is 18:00 UTC, whatever the zone label says.
      final shifted = events.firstWhere((e) => e.remoteId == 'e9');
      expect(
        shifted.startUtc,
        DateTime.utc(2026, 3, 1, 18).millisecondsSinceEpoch,
      );
      expect(
        shifted.endUtc,
        DateTime.utc(2026, 3, 1, 19).millisecondsSinceEpoch,
      );
    },
  );

  test('self-import is a no-op and never stamps own rows shared', () async {
    final db = _db();
    addTearDown(db.close);
    const self = 'Me@Example.com';
    expect(
      MicrosoftSharedCalendarImport.isSelfImport(' me@example.com ', self),
      true,
    );
    expect(MicrosoftSharedCalendarImport.isSelfImport(_owner, self), false);
    expect(MicrosoftSharedCalendarImport.isSelfImport(self, null), false);

    final client = FakeSharedGraph(
      ownerCalendars: [_calendarJson('c1', 'Mine')],
    );
    final listed = await MicrosoftSharedCalendarImport.listOwnerCalendars(
      client,
      self,
      activeAccount: 'me@example.com',
    );
    expect(listed, isEmpty);
    expect(client.seenPaths, isEmpty);

    final result = await MicrosoftSharedCalendarImport.importCalendars(
      db: db,
      client: client,
      owner: ' ME@example.com ',
      selected: const [MsCalendar(id: 'c1', name: 'Mine')],
      activeAccount: self,
    );
    expect(result.calendars, 0);
    expect(result.events, 0);
    expect(await db.select(db.calendars).get(), isEmpty);
    expect(await db.select(db.events).get(), isEmpty);
    expect(client.seenPaths, isEmpty);
  });
}
