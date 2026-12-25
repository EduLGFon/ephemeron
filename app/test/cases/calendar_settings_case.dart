// Calendar settings: toggling a calendar off hides its events from the
// occurrence cache immediately and restores them when re-enabled.
import 'package:drift/drift.dart' hide isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/calendar/presentation/calendar_settings_screen.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;

  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));

  testWidgets(
    'toggling a calendar off hides events from watchWindow and back on restores',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});

      // Drift queries and streams complete on the real event loop. Awaiting
      // them directly inside testWidgets' fake-async zone never completes, so
      // every DB/stream await goes through runAsync.
      Future<T> dbAsync<T>(Future<T> Function() action) async {
        final value = await tester.runAsync(action);
        if (value == null) {
          throw StateError('DB await returned null');
        }
        return value;
      }

      const now = 1700000000000;
      await dbAsync(
        () => db
            .into(db.calendars)
            .insert(
              CalendarsCompanion.insert(
                id: 'cal1',
                name: 'Personal',
                createdAt: now,
                updatedAt: now,
              ),
            ),
      );
      final start = DateTime.utc(2026, 3, 2, 9);
      await dbAsync(
        () => db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                id: 'event1',
                calendarId: 'cal1',
                title: const Value('Dentist'),
                startUtc: Value(start.millisecondsSinceEpoch),
                endUtc: Value(
                  start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
                ),
                createdAt: now,
                updatedAt: now,
              ),
            ),
      );

      final occ = OccurrenceRepository(db);
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );

      final from = DateTime.utc(2026, 3, 1);
      final to = DateTime.utc(2026, 3, 5);
      Future<List<OccurrenceCacheData>> rebuildAndWatch() => dbAsync(() async {
        await occ.rebuildWindow(windowStartUtc: from, windowEndUtc: to);
        return occ.watchWindow(from, to).first;
      });

      Future<void> settleAndFlush() async {
        await settle(tester);
        // Let the toggle's real-async DB write finish before asserting.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }

      Future<bool> storedEnabled() => dbAsync(() async {
        final cals = await db.select(db.calendars).get();
        return cals.single.enabled;
      });

      bool switchEnabled() => tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Personal'),
          )
          .value;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: CalendarSettingsScreen()),
        ),
      );
      await settleAndFlush();

      // Baseline: calendar enabled, event materialized.
      expect(
        (await rebuildAndWatch()).map((o) => o.eventId),
        contains('event1'),
      );
      expect(await storedEnabled(), isTrue);
      expect(switchEnabled(), isTrue);

      // Dirty flag starts true; clear so the toggle's markDirty is observable.
      container.read(occurrenceDirtyProvider.notifier).clear();
      expect(container.read(occurrenceDirtyProvider), isFalse);

      // Toggle off: switch and stored row stay in sync, cache marked dirty.
      await tester.tap(find.widgetWithText(SwitchListTile, 'Personal'));
      await settleAndFlush();

      expect(await storedEnabled(), isFalse);
      expect(switchEnabled(), isFalse);
      expect(container.read(occurrenceDirtyProvider), isTrue);

      // Rebuild after toggle: event disappears, no rows deleted from events.
      expect(await rebuildAndWatch(), isEmpty);
      expect(
        (await dbAsync(() => db.select(db.events).get())).map((e) => e.id),
        contains('event1'),
      );

      // Toggle back on: event returns on the next rebuild.
      await tester.tap(find.widgetWithText(SwitchListTile, 'Personal'));
      await settleAndFlush();

      expect(await storedEnabled(), isTrue);
      expect(switchEnabled(), isTrue);
      expect(
        (await rebuildAndWatch()).map((o) => o.eventId),
        contains('event1'),
      );

      // Unmount the screen and dispose its Drift stream subscriptions. The
      // in-memory DB is per-test; awaiting db.close here would wait on live
      // stream subscriptions and can hang under the fake-async zone.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      container.dispose();
      // Drift schedules stream-cancellation cleanup as a zero-duration fake
      // timer; pump() with zero duration only flushes microtasks, so advance
      // the clock to run that timer before the post-test invariant check.
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets('all-day habits switch persists the calendar preference', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: CalendarSettingsScreen()),
      ),
    );
    await settle(tester);
    final switchFinder = find.byKey(
      const ValueKey('calendar-show-all-day-habits'),
    );
    expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);

    await tester.tap(switchFinder);
    await settle(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('calendar.showHabitsInAllDayViews'), isFalse);
    expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });
}
