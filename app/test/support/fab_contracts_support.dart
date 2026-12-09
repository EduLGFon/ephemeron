import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fixed clock for contract tests so default dates are deterministic.
final fabContractNow = DateTime(2026, 3, 4, 9, 20);

typedef FabContractHarness = ({
  AppDatabase db,
  ProviderContainer container,
  QuickAddController ctrl,
});

/// Fresh in-memory database and controller; both are torn down with the test.
FabContractHarness newFabContractHarness() {
  // Repository mappings read best-effort settings (default calendar); give
  // the plugin a synchronous mock so those futures resolve in tests.
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      quickAddClockProvider.overrideWithValue(() => fabContractNow),
    ],
  );
  // Bare ProviderContainers have no widget listeners, so StreamProvider
  // .future reads would never receive their first event. Activate the
  // streams the contract resolves container ids from.
  addTearDown(container.listen(taskListsProvider, (_, _) {}).close);
  addTearDown(container.listen(quickAddControllerProvider, (_, _) {}).close);
  addTearDown(container.listen(habitSectionsProvider, (_, _) {}).close);
  addTearDown(container.listen(calendarsProvider, (_, _) {}).close);
  addTearDown(container.listen(foldersProvider(null), (_, _) {}).close);
  addTearDown(container.dispose);
  return (
    db: db,
    container: container,
    ctrl: container.read(quickAddControllerProvider.notifier),
  );
}

Future<String> insertContractCalendar(
  AppDatabase db,
  String id, {
  bool readOnly = false,
}) async {
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: id,
          name: id,
          createdAt: 0,
          updatedAt: 0,
          readOnly: Value(readOnly),
        ),
      );
  return id;
}
