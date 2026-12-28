import 'dart:async';

import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/visuals.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/tasks/presentation/matrix_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  testWidgets('auto mode groups tasks into four fields and a tray', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final now = DateTime.now();
    final urgent = _date(now.add(const Duration(days: 1)));
    final later = _date(now.add(const Duration(days: 30)));
    await repo.createTask(title: 'Do first task', priority: 3, dueDate: urgent);
    await repo.createTask(title: 'Schedule task', priority: 3, dueDate: later);
    await repo.createTask(title: 'Delegate task', priority: 1, dueDate: urgent);
    await repo.createTask(title: 'Eliminate task', priority: 1, dueDate: later);
    await repo.createTask(title: 'Unclassified task');

    await _pumpMatrix(tester, db);

    expect(_inField('doFirst', 'Do first task'), findsOneWidget);
    expect(_inField('schedule', 'Schedule task'), findsOneWidget);
    expect(_inField('delegate', 'Delegate task'), findsOneWidget);
    expect(_inField('eliminate', 'Eliminate task'), findsOneWidget);
    expect(_inTray('Unclassified task'), findsOneWidget);
    expect(_count('doFirst'), '1');
    expect(_count('schedule'), '1');
    expect(_count('delegate'), '1');
    expect(_count('eliminate'), '1');
    expect(_trayCount(), '1');

    await _dispose(tester, db);
  });

  testWidgets('priority mode groups P1-P4 and persists the choice', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    await repo.createTask(title: 'P1 task', priority: 4);
    await repo.createTask(title: 'P2 task', priority: 3);
    await repo.createTask(title: 'P3 task', priority: 2);
    await repo.createTask(title: 'P4 task', priority: 1);
    await repo.createTask(title: 'No priority task');

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(_inField('p2', 'P2 task'), findsOneWidget);
    expect(_inField('p3', 'P3 task'), findsOneWidget);
    expect(_inField('p4', 'P4 task'), findsOneWidget);
    expect(find.byIcon(Icons.flag), findsNothing);
    expect(find.text('Max'), findsWidgets);
    expect(find.text('High'), findsWidgets);
    expect(find.text('Medium'), findsWidgets);
    expect(find.text('Low'), findsWidgets);
    expect(_inTray('No priority task'), findsOneWidget);
    expect(_count('p1'), '1');
    expect(_count('p2'), '1');
    expect(_count('p3'), '1');
    expect(_count('p4'), '1');
    expect(_trayCount(), '1');
    expect(find.text('Do first'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(SettingsRepository(prefs).matrixMode, 'priority');

    // A fresh screen restores the persisted mode.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: MatrixScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(find.text('Do first'), findsNothing);

    await _dispose(tester, db);
  });

  testWidgets('matrix rows and priority headers show no flag icon', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    await repo.createTask(title: 'P1 task', priority: 4);
    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byIcon(Icons.flag), findsNothing);
    expect(find.text('Max'), findsWidgets);
    expect(_inField('p1', 'P1 task'), findsOneWidget);

    await _dispose(tester, db);
  });

  testWidgets('cold start defers the board until the saved mode loads', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'matrix.mode': 'priority',
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = TaskRepository(db);
    await repo.createTask(title: 'P1 task', priority: 4);

    final settings = Completer<SettingsRepository>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith((ref) => settings.future),
        ],
        child: const MaterialApp(home: MatrixScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Tasks are ready, but the saved matrix mode is still pending: the board
    // must not fall back to Auto.
    expect(find.byKey(const Key('matrix-mode-loading')), findsOneWidget);
    expect(find.text('Do first'), findsNothing);
    expect(find.text('Auto'), findsNothing);

    settings.complete(SettingsRepository(prefs));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('matrix-mode-loading')), findsNothing);
    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(find.text('Do first'), findsNothing);

    await _dispose(tester, db);
  });

  testWidgets('priority mode drag moves a P4 task into P1', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    await repo.createTask(title: 'P1 task', priority: 4);
    final p4Id = await repo.createTask(title: 'P4 task', priority: 1);

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_inField('p4', 'P4 task'), findsOneWidget);
    expect(_count('p1'), '1');

    final row = find.byKey(ValueKey('matrix-task-$p4Id'));
    final target = find.byKey(const ValueKey('matrix-field-p1'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await settle(tester);

    expect(_inField('p1', 'P4 task'), findsOneWidget);
    expect(_inField('p4', 'P4 task'), findsNothing);
    expect(_count('p1'), '2');
    expect(_count('p4'), '0');

    await _dispose(tester, db);
  });

  testWidgets('priority mode drag moves a field task to unclassified', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'P1 task', priority: 4);
    await repo.createTask(title: 'P2 task', priority: 3);

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(_trayCount(), '0');

    final row = find.byKey(ValueKey('matrix-task-$id'));
    final target = find.byKey(const ValueKey('matrix-unclassified'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await settle(tester);

    expect(_inTray('P1 task'), findsOneWidget);
    expect(_inField('p1', 'P1 task'), findsNothing);
    expect(_count('p1'), '0');
    expect(_trayCount(), '1');

    await _dispose(tester, db);
  });

  testWidgets('dropping a task on its own field is a no-op', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'P1 task', priority: 4);

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final row = find.byKey(ValueKey('matrix-task-$id'));
    final target = find.byKey(const ValueKey('matrix-field-p1'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await settle(tester);

    expect(find.text('P1 task'), findsOneWidget);
    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(_count('p1'), '1');
    expect(_trayCount(), '0');

    await _dispose(tester, db);
  });

  testWidgets('tapping task text opens the task detail pane', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'P1 task', priority: 4);

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final text = find.descendant(
      of: find.byKey(ValueKey('matrix-task-$id')),
      matching: find.text('P1 task'),
    );
    await tester.tap(text);
    await settle(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MatrixScreen)),
      listen: false,
    );
    final req = container.read(quickCreateRequestProvider);
    expect(req?.kind, QuickAddKind.task);
    expect(req?.entityId, id);
    expect(req?.mode, QuickCreateMode.detail);

    await _dispose(tester, db);
  });

  testWidgets('priority mode checkbox completes a task and undo restores it', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'P1 task', priority: 4);

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('matrix-task-$id')),
        matching: find.byType(AppCheckmark),
      ),
    );
    await settle(tester);

    expect(find.byType(TextField), findsNothing);
    expect(find.text('P1 task'), findsNothing);
    expect(find.text('Completed "P1 task"'), findsOneWidget);
    expect(_count('p1'), '0');

    await tester.tap(find.text('Undo'));
    await settle(tester);

    expect(_inField('p1', 'P1 task'), findsOneWidget);
    expect(_count('p1'), '1');

    await _dispose(tester, db);
  });

  testWidgets('auto mode drag updates task priority', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = TaskRepository(db);
    final later = _date(DateTime.now().add(const Duration(days: 30)));
    final id = await repo.createTask(
      title: 'Auto task',
      priority: 3,
      dueDate: later,
    );

    await _pumpMatrix(tester, db);

    expect(find.byType(LongPressDraggable<Task>), findsWidgets);
    expect(find.byType(DragTarget<Task>), findsWidgets);

    expect(_inField('schedule', 'Auto task'), findsOneWidget);

    final row = find.byKey(ValueKey('matrix-task-$id'));
    final target = find.byKey(const ValueKey('matrix-field-doFirst'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await settle(tester);

    // Same quadrant, but priority was updated.
    expect(_inField('schedule', 'Auto task'), findsOneWidget);
    expect(find.textContaining('Priority set to'), findsOneWidget);

    await _dispose(tester, db);
  });

  testWidgets('board scrolls at 320dp without overflow', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    for (var i = 0; i < 6; i++) {
      await repo.createTask(
        title: 'Task number $i with a fairly long title',
        priority: i % 4,
      );
    }

    await _pumpMatrix(tester, db);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('matrix-unclassified')), findsOneWidget);

    await _dispose(tester, db);
  });

  testWidgets('board renders at 320dp with 200 percent text', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    for (var i = 0; i < 6; i++) {
      await repo.createTask(title: 'Task number $i', priority: i % 4);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('matrix-unclassified')), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Priority'), findsOneWidget);

    await _dispose(tester, db);
  });

  testWidgets('mode segments visible and tappable at 320dp 200% text', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    await repo.createTask(title: 'T', priority: 3);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('matrix-mode-auto')), findsOneWidget);
    expect(find.byKey(const Key('matrix-mode-priority')), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Priority'), findsOneWidget);

    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Auto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);

    await _dispose(tester, db);
  });
}

Future<void> _pumpMatrix(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: MatrixScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _dispose(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(Container());
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

Finder _inField(String fieldId, String text) {
  return find.descendant(
    of: find.byKey(ValueKey('matrix-field-$fieldId')),
    matching: find.text(text),
  );
}

Finder _inTray(String text) {
  return find.descendant(
    of: find.byKey(const ValueKey('matrix-unclassified')),
    matching: find.text(text),
  );
}

String? _count(String fieldId) {
  final text = find.byKey(ValueKey('matrix-count-$fieldId'));
  return (text.evaluate().single.widget as Text).data;
}

String? _trayCount() {
  final text = find.byKey(const ValueKey('matrix-count-unclassified'));
  return (text.evaluate().single.widget as Text).data;
}

String _date(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
