import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/calendar/application/derived_data_coordinator.dart';
import 'package:ephemeron/features/calendar/application/derived_data_coordinator_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

Future<void> _insertEvent(AppDatabase db, String id) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal-$id',
          name: 'C',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: 'cal-$id',
          title: const Value('T'),
          createdAt: now,
          updatedAt: now,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('source writes debounce into one refresh and derived writes never retrigger', () async {
    final db = _db();
    addTearDown(db.close);
    var runs = 0;
    final firstRun = Completer<void>();
    final coordinator = DerivedDataCoordinator(
      db: db,
      debounce: const Duration(milliseconds: 25),
      onRefresh: () async {
        runs++;
        // Write to an unwatched derived table: must not schedule another run.
        await db
            .into(db.alarmsIndex)
            .insert(
              AlarmsIndexCompanion.insert(
                id: 'derived-$runs',
                sourceType: 'derived',
                sourceId: 'derived-$runs',
                fireAtUtc: 1,
              ),
            );
        if (!firstRun.isCompleted) firstRun.complete();
      },
    );
    addTearDown(coordinator.dispose);

    await _insertEvent(db, 'e1');
    await _insertEvent(db, 'e2');
    await _insertEvent(db, 'e3');
    await firstRun.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(runs, 1);

    await db
        .into(db.notes)
        .insert(NotesCompanion.insert(id: 'n1', createdAt: 1, updatedAt: 1));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(runs, 1);
  });

  test('coordinator refresh materializes cache and native event alarm after create', () async {
    final db = _db();
    addTearDown(db.close);
    const channel = MethodChannel('ephemeron/alarms');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final scheduled = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'schedule') {
        scheduled.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final coordinator = container.read(derivedDataCoordinatorProvider);

    final now = DateTime.now();
    final start = now.add(const Duration(hours: 2));
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal-live',
            name: 'Local',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final repo = EventRepository(db, OccurrenceRepository(db));
    final id = await repo.createEvent(
      calendarId: 'cal-live',
      title: 'Ring me',
      startUtc: start.toUtc(),
      endUtc: start.add(const Duration(hours: 1)).toUtc(),
      alarmPreset: 'full_long',
    );

    expect(await db.select(db.occurrenceCache).get(), isEmpty);
    await coordinator.refreshNow();

    final occs = await (db.select(
      db.occurrenceCache,
    )..where((o) => o.eventId.equals(id))).get();
    expect(occs, isNotEmpty);
    final alarms = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceType.equals('event'))).get();
    expect(alarms.map((a) => a.preset), contains('full_long'));
    expect(scheduled, isNotEmpty);
  });
}
