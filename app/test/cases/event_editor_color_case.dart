// Event editor color wheel: the stored color is visible (including off-screen
// indices) and selecting a new color updates the selected state. Migrated from
// the removed task-editor test file during the FAB task rewire.
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/calendar/presentation/event_editor_sheet.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;
  setUpAll(() {
    db = newTestDb();
  });
  setUp(() => resetTestDb(db));
  tearDownAll(() async {
    await db.close();
  });

  testWidgets('event color wheel shows current color and selects a new one', (
    tester,
  ) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal-1',
            name: 'Local',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: 'ev-1',
            calendarId: 'cal-1',
            title: const Value('Color event'),
            startUtc: Value(now),
            endUtc: Value(now + 3600000),
            colorId: const Value('8'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final event = await (db.select(
      db.events,
    )..where((t) => t.id.equals('ev-1'))).getSingle();

    const channel = MethodChannel('ephemeron/system');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'canPostNotifications') return true;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showEventEditor(context, event: event),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // colorId>=5 was off-screen before the scroll-to-selected fix.
    final selected = find.byKey(const ValueKey('event-color-8'));
    expect(selected, findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('event-color-8')),
      const Offset(0, 400),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('event-color-3')));
    await tester.pump();
    final semantics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('event-color-3')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(semantics.properties.selected, isTrue);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  });
}
