import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/data/services/home_widget_callback.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/home_widget_service.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../support/test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phase1 wiring: parseToggleUri handles toggles', () {
    expect(
      parseToggleUri(Uri.parse('ephemeron://toggle/task/a'))!.kind,
      'task',
    );
    expect(
      parseToggleUri(Uri.parse('ephemeron://toggle/habit/b'))!.kind,
      'habit',
    );
    expect(parseToggleUri(null), isNull);
  });

  test('phase1 wiring: headless collection helper escapes JSON', () {
    final out = encodeCollectionItems([
      {'id': '1', 'title': 'a"b'},
    ]);
    expect(out, contains(r'\"'));
  });

  test('phase1 wiring: headless push does not throw on empty db', () async {
    final db = newTestDb();
    addTearDown(() => db.close());
    SharedPreferences.setMockInitialValues({});
    await pushAllHeadlessWidgets(db);
  });

  test('phase1 wiring: binder refreshAll does not throw', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(homeWidgetDataBinderProvider).refreshAll();
  });

  test('phase1 wiring: concurrent refreshAll calls complete', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final binder = container.read(homeWidgetDataBinderProvider);
    await Future.wait([binder.refreshAll(), binder.refreshAll()]);
  });

  test('phase1 wiring: month/heatmap image updates are not pushed', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final svc = _ImageTrackingService();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        homeWidgetServiceProvider.overrideWithValue(svc),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(homeWidgetDataBinderProvider).refreshAll();
    expect(svc.imagePrefixes, isNot(contains('month_calendar')));
    expect(svc.imagePrefixes, isNot(contains('habit_heatmap')));
  });

  test('phase1 wiring: habit undo sets done false', () async {
    final db = newTestDb();
    addTearDown(() => db.close());
    SharedPreferences.setMockInitialValues({});
    final repo = HabitRepository(db);
    final habitId = await repo.createHabit(name: 'H');
    final dayKey = habitDateKey(DateTime.now());
    await repo.logDone(habitId, dayKey);
    expect((await repo.logFor(habitId, dayKey))?.done, isTrue);
    await repo.setDone(habitId, dayKey, false);
    expect((await repo.logFor(habitId, dayKey))?.done, isFalse);
  });

  test(
    'phase1 wiring: handleHomeWidgetToggle habit done cancels alarms',
    () async {
      final db = newTestDb();
      addTearDown(() => db.close());
      SharedPreferences.setMockInitialValues({});
      final repo = HabitRepository(db);
      final habitId = await repo.createHabit(name: 'H');
      final alarmId = const Uuid().v4();
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: alarmId,
              sourceType: 'habit_reminder',
              sourceId: '$habitId#r0',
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
      final req = parseToggleUri(
        Uri.parse('ephemeron://toggle/habit/$habitId'),
      )!;
      await handleHomeWidgetToggle(db, req);
      expect(
        (await repo.logFor(habitId, habitDateKey(DateTime.now())))?.done,
        isTrue,
      );
      final rows = await db.select(db.alarmsIndex).get();
      expect(rows.single.state, 'cancelled');
    },
  );

  test(
    'phase1 wiring: handleHomeWidgetToggle habit undo does not cancel alarms',
    () async {
      final db = newTestDb();
      addTearDown(() => db.close());
      SharedPreferences.setMockInitialValues({});
      final repo = HabitRepository(db);
      final habitId = await repo.createHabit(name: 'H');
      final dayKey = habitDateKey(DateTime.now());
      await repo.logDone(habitId, dayKey);
      final alarmId = const Uuid().v4();
      await db
          .into(db.alarmsIndex)
          .insert(
            AlarmsIndexCompanion.insert(
              id: alarmId,
              sourceType: 'habit_reminder',
              sourceId: '$habitId#r0',
              fireAtUtc: DateTime.now().millisecondsSinceEpoch + 60000,
              requestCode: const Value(424202),
              state: const Value('scheduled'),
            ),
          );
      final req = parseToggleUri(
        Uri.parse('ephemeron://toggle/habit/$habitId'),
      )!;
      await handleHomeWidgetToggle(db, req);
      expect((await repo.logFor(habitId, dayKey))?.done, isFalse);
      final rows = await db.select(db.alarmsIndex).get();
      expect(rows.single.state, 'scheduled');
    },
  );

  test('phase1 wiring: handleHomeWidgetToggle task completes', () async {
    final db = newTestDb();
    addTearDown(() => db.close());
    final taskRepo = TaskRepository(db);
    final listId = await taskRepo.createList('A');
    SharedPreferences.setMockInitialValues({
      'widget_config_PendingTasksWidgetProvider': listId,
    });
    final taskId = await taskRepo.createTask(title: 't', listId: listId);
    final req = parseToggleUri(Uri.parse('ephemeron://toggle/task/$taskId'))!;
    await handleHomeWidgetToggle(db, req);
    final task = await taskRepo.getTask(taskId);
    expect(task?.completedAt, isNotNull);
  });

  test('phase1 wiring: task binding is readable', () async {
    SharedPreferences.setMockInitialValues({
      'widget_config_PendingTasksWidgetProvider': 'list-a',
    });
    expect(await readWidgetBinding('PendingTasksWidgetProvider'), 'list-a');
  });
}

class _ImageTrackingService extends HomeWidgetService {
  final List<String> imagePrefixes = <String>[];

  @override
  Future<void> update({
    required String keyPrefix,
    required String provider,
    String? title,
    String? body,
    String? imagePath,
    Map<String, String>? extra,
  }) async {
    if (imagePath != null) imagePrefixes.add(keyPrefix);
  }

  @override
  Future<void> updateByPrefix({
    required String keyPrefix,
    String? title,
    String? body,
    String? imagePath,
  }) async {
    if (imagePath != null) imagePrefixes.add(keyPrefix);
  }

  @override
  Future<void> updateCollection({
    required String keyPrefix,
    required String provider,
    required List<Map<String, String>> items,
    String? title,
  }) async {}
}
