import 'package:drift/drift.dart' hide isNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  TestWidgetsFlutterBinding.ensureInitialized();

  test('headless push does not throw on empty db', () async {
    SharedPreferences.setMockInitialValues({});
    await pushAllHeadlessWidgets(db);
  });

  test('toggle cancels scheduled alarms for the entity', () async {
    SharedPreferences.setMockInitialValues({});
    await db
        .into(db.alarmsIndex)
        .insert(
          AlarmsIndexCompanion.insert(
            id: Uuid().v4(),
            sourceType: 'task_reminder',
            sourceId: 'task-1#r0',
            fireAtUtc: DateTime.now().millisecondsSinceEpoch + 60000,
            requestCode: const Value(424201),
            state: const Value('scheduled'),
          ),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('ephemeron/alarms'),
          (call) async => call.method == 'cancel' ? true : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('ephemeron/alarms'),
            null,
          ),
    );
    await cancelAlarmsForEntity(db, 'task-1');
    final rows = await db.select(db.alarmsIndex).get();
    expect(rows.single.state, 'cancelled');
    // Unknown ids are a no-op.
    await cancelAlarmsForEntity(db, 'nope');
  });

  test('headless task push honors list filter', () async {
    SharedPreferences.setMockInitialValues({
      'widget_config_PendingTasksWidgetProvider': 'list-a',
    });
    final repo = TaskRepository(db);
    final listId = await repo.createList('A');
    await repo.createTask(title: 'in list', listId: listId);
    expect(await readWidgetBinding('PendingTasksWidgetProvider'), 'list-a');
    await pushTaskWidgets(db, listId: listId);
  });
}
