import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMs implements MicrosoftGraphClient {
  List<MsCalendar> calendars = const [];
  List<MsEvent> events = const [];
  Map<String, List<MsEvent>> eventsByCalendar = const {};

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');

  @override
  Future<List<MsCalendar>> listCalendars() async => calendars;

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => eventsByCalendar[calendarId] ?? events;

  @override
  Future<List<MsTodoList>> listTodoLists() async => const [];

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async => const [];
}

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

Future<void> _seedCalendar(
  AppDatabase db, {
  required String id,
  required String remoteId,
  required String account,
  bool shared = false,
  bool dirty = false,
  int? deletedAt,
}) async {
  final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: id,
          remoteId: Value(remoteId),
          name: 'Cal',
          source: const Value('microsoft'),
          microsoftAccount: Value(account),
          shared: Value(shared),
          dirty: Value(dirty),
          deletedAt: Value(deletedAt),
          createdAt: now,
          updatedAt: now,
        ),
      );
}

Future<void> _seedEvent(
  AppDatabase db, {
  required String id,
  required String calendarId,
  required String remoteId,
  required String account,
  String? rrule,
  String? recurringMasterId,
  bool dirty = false,
  int? startUtc,
  int? endUtc,
  String? startDate,
  String? endDate,
  bool isAllDay = false,
}) async {
  final now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: calendarId,
          title: Value(id),
          remoteId: Value(remoteId),
          microsoftAccount: Value(account),
          rrule: Value(rrule),
          recurringMasterId: Value(recurringMasterId),
          dirty: Value(dirty),
          startUtc: Value(startUtc),
          endUtc: Value(endUtc),
          startDate: Value(startDate),
          endDate: Value(endDate),
          isAllDay: Value(isAllDay),
          createdAt: now,
          updatedAt: now,
        ),
      );
}

void main() {
  group('Microsoft recurring deletion reconciliation', () {
    test(
      'shared calendar row is never soft-deleted on disappearance',
      () async {
        final db = _db();
        addTearDown(db.close);
        await _seedCalendar(
          db,
          id: 'cal-shared',
          remoteId: 'rc-shared',
          account: 'a@example.com',
          shared: true,
        );

        final fake = _FakeMs()..calendars = const [];
        final engine = MicrosoftSyncEngine(db, fake, 'a@example.com');
        await engine.syncNow();

        final row = await (db.select(
          db.calendars,
        )..where((c) => c.id.equals('cal-shared'))).getSingle();
        expect(row.deletedAt, isNull);
        expect(row.shared, isTrue);
      },
    );

    test(
      'ordinary single event is soft-deleted when absent in window',
      () async {
        final db = _db();
        addTearDown(db.close);
        await _seedCalendar(
          db,
          id: 'cal1',
          remoteId: 'rc1',
          account: 'a@example.com',
        );
        await _seedEvent(
          db,
          id: 'ev1',
          calendarId: 'cal1',
          remoteId: 're1',
          account: 'a@example.com',
          startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
          endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
        );

        final fake = _FakeMs()
          ..calendars = [const MsCalendar(id: 'rc1', name: 'Cal')]
          ..eventsByCalendar = {'rc1': const []};
        final engine = MicrosoftSyncEngine(
          db,
          fake,
          'a@example.com',
          windowStart: DateTime.utc(2026, 1, 1),
          windowEnd: DateTime.utc(2026, 2, 1),
        );
        await engine.syncNow();

        final row = await (db.select(
          db.events,
        )..where((e) => e.id.equals('ev1'))).getSingle();
        expect(row.deletedAt, isNotNull);
        expect(row.dirty, isFalse);
      },
    );

    test('recurring master is never soft-deleted by reconciliation', () async {
      final db = _db();
      addTearDown(db.close);
      await _seedCalendar(
        db,
        id: 'cal1',
        remoteId: 'rc1',
        account: 'a@example.com',
      );
      await _seedEvent(
        db,
        id: 'master1',
        calendarId: 'cal1',
        remoteId: 'rm1',
        account: 'a@example.com',
        rrule: 'FREQ=WEEKLY;BYDAY=MO',
        startUtc: DateTime.utc(2026, 1, 5, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 5, 11).millisecondsSinceEpoch,
      );

      final fake = _FakeMs()
        ..calendars = [const MsCalendar(id: 'rc1', name: 'Cal')]
        ..eventsByCalendar = {'rc1': const []};
      final engine = MicrosoftSyncEngine(
        db,
        fake,
        'a@example.com',
        windowStart: DateTime.utc(2026, 1, 1),
        windowEnd: DateTime.utc(2026, 2, 1),
      );
      await engine.syncNow();

      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals('master1'))).getSingle();
      expect(row.deletedAt, isNull);
    });

    test(
      'recurring exception is never soft-deleted by reconciliation',
      () async {
        final db = _db();
        addTearDown(db.close);
        await _seedCalendar(
          db,
          id: 'cal1',
          remoteId: 'rc1',
          account: 'a@example.com',
        );
        await _seedEvent(
          db,
          id: 'exc1',
          calendarId: 'cal1',
          remoteId: 'rexc1',
          account: 'a@example.com',
          recurringMasterId: 'master-remote',
          startUtc: DateTime.utc(2026, 1, 12, 10).millisecondsSinceEpoch,
          endUtc: DateTime.utc(2026, 1, 12, 11).millisecondsSinceEpoch,
        );

        final fake = _FakeMs()
          ..calendars = [const MsCalendar(id: 'rc1', name: 'Cal')]
          ..eventsByCalendar = {'rc1': const []};
        final engine = MicrosoftSyncEngine(
          db,
          fake,
          'a@example.com',
          windowStart: DateTime.utc(2026, 1, 1),
          windowEnd: DateTime.utc(2026, 2, 1),
        );
        await engine.syncNow();

        final row = await (db.select(
          db.events,
        )..where((e) => e.id.equals('exc1'))).getSingle();
        expect(row.deletedAt, isNull);
      },
    );

    test('dirty event row is never soft-deleted by reconciliation', () async {
      final db = _db();
      addTearDown(db.close);
      await _seedCalendar(
        db,
        id: 'cal1',
        remoteId: 'rc1',
        account: 'a@example.com',
      );
      await _seedEvent(
        db,
        id: 'dirty1',
        calendarId: 'cal1',
        remoteId: 'rd1',
        account: 'a@example.com',
        dirty: true,
        startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
      );

      final fake = _FakeMs()
        ..calendars = [const MsCalendar(id: 'rc1', name: 'Cal')]
        ..eventsByCalendar = {'rc1': const []};
      final engine = MicrosoftSyncEngine(
        db,
        fake,
        'a@example.com',
        windowStart: DateTime.utc(2026, 1, 1),
        windowEnd: DateTime.utc(2026, 2, 1),
      );
      await engine.syncNow();

      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals('dirty1'))).getSingle();
      expect(row.deletedAt, isNull);
      expect(row.dirty, isTrue);
    });

    test('disappeared calendar keeps shared/recurring, deletes own clean singles', () async {
      final db = _db();
      addTearDown(db.close);
      await _seedCalendar(
        db,
        id: 'cal-own',
        remoteId: 'rc-own',
        account: 'a@example.com',
      );
      await _seedEvent(
        db,
        id: 'single',
        calendarId: 'cal-own',
        remoteId: 'rs',
        account: 'a@example.com',
        startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
      );
      await _seedEvent(
        db,
        id: 'master',
        calendarId: 'cal-own',
        remoteId: 'rm',
        account: 'a@example.com',
        rrule: 'FREQ=DAILY',
        startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
      );
      await _seedEvent(
        db,
        id: 'exception',
        calendarId: 'cal-own',
        remoteId: 're',
        account: 'a@example.com',
        recurringMasterId: 'rm',
        startUtc: DateTime.utc(2026, 1, 11, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 11, 11).millisecondsSinceEpoch,
      );
      await _seedEvent(
        db,
        id: 'dirty-single',
        calendarId: 'cal-own',
        remoteId: 'rd',
        account: 'a@example.com',
        dirty: true,
        startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
      );
      // Shared calendar row should not be deleted even if missing from listing.
      await _seedCalendar(
        db,
        id: 'cal-shared',
        remoteId: 'rc-shared',
        account: 'a@example.com',
        shared: true,
      );
      await _seedEvent(
        db,
        id: 'shared-cal-single',
        calendarId: 'cal-shared',
        remoteId: 'rss',
        account: 'a@example.com',
        startUtc: DateTime.utc(2026, 1, 10, 10).millisecondsSinceEpoch,
        endUtc: DateTime.utc(2026, 1, 10, 11).millisecondsSinceEpoch,
      );

      final fake = _FakeMs()..calendars = const [];
      final engine = MicrosoftSyncEngine(
        db,
        fake,
        'a@example.com',
        windowStart: DateTime.utc(2026, 1, 1),
        windowEnd: DateTime.utc(2026, 2, 1),
      );
      await engine.syncNow();

      final ownCal = await (db.select(
        db.calendars,
      )..where((c) => c.id.equals('cal-own'))).getSingle();
      expect(ownCal.deletedAt, isNotNull);

      final single = await (db.select(
        db.events,
      )..where((e) => e.id.equals('single'))).getSingle();
      expect(single.deletedAt, isNotNull);

      final master = await (db.select(
        db.events,
      )..where((e) => e.id.equals('master'))).getSingle();
      expect(master.deletedAt, isNull);

      final exception = await (db.select(
        db.events,
      )..where((e) => e.id.equals('exception'))).getSingle();
      expect(exception.deletedAt, isNull);

      final dirtySingle = await (db.select(
        db.events,
      )..where((e) => e.id.equals('dirty-single'))).getSingle();
      expect(dirtySingle.deletedAt, isNull);

      final sharedCal = await (db.select(
        db.calendars,
      )..where((c) => c.id.equals('cal-shared'))).getSingle();
      expect(sharedCal.deletedAt, isNull);

      final sharedCalSingle = await (db.select(
        db.events,
      )..where((e) => e.id.equals('shared-cal-single'))).getSingle();
      expect(sharedCalSingle.deletedAt, isNull);
    });
  });
}
