import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/app_wheel.dart';
import 'package:ephemeron/core/design/components/visuals.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/tasks/presentation/matrix_board.dart';
import 'package:ephemeron/features/tasks/presentation/matrix_task_row.dart';
import 'package:ephemeron/features/tasks/presentation/matrix_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  testWidgets('quadrant card is taller than the unclassified tray', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    await repo.createTask(
      title: 'Do first task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );
    await repo.createTask(title: 'Unclassified task');

    await _pumpMatrix(tester, db);
    final fieldHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-field-doFirst')))
        .height;
    final trayHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-unclassified')))
        .height;
    expect(fieldHeight, greaterThan(trayHeight));
    expect(fieldHeight, greaterThan(380));

    await _dispose(tester);
  });

  testWidgets('field titles are centered in their cards', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpMatrix(tester, db);
    for (final (fieldId, title) in const [
      ('doFirst', 'Do first'),
      ('schedule', 'Schedule'),
      ('delegate', 'Delegate'),
      ('eliminate', 'Eliminate'),
    ]) {
      final card = find.byKey(ValueKey('matrix-field-$fieldId'));
      final titleRect = tester.getRect(
        find.descendant(of: card, matching: find.text(title)),
      );
      final cardRect = tester.getRect(card);
      expect(
        (titleRect.center.dx - cardRect.center.dx).abs(),
        lessThan(4),
        reason: '$fieldId title centered',
      );
    }
    final trayRect = tester.getRect(
      find.byKey(const ValueKey('matrix-unclassified')),
    );
    final trayTitleRect = tester.getRect(find.text('Unclassified'));
    expect(
      (trayTitleRect.center.dx - trayRect.center.dx).abs(),
      lessThan(4),
      reason: 'tray title centered',
    );

    await _dispose(tester);
  });

  testWidgets('long titles wrap to two lines with due date below', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final id = await repo.createTask(
      title: 'A very long task title that needs two full lines to read',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );

    await _pumpMatrix(tester, db);
    final row = find.byKey(ValueKey('matrix-task-$id'));
    final title = find.descendant(
      of: row,
      matching: find.text(
        'A very long task title that needs two full lines to read',
      ),
    );
    expect(tester.widget<Text>(title).maxLines, 2);
    final texts = find.descendant(of: row, matching: find.byType(Text));
    expect(texts, findsNWidgets(2));
    expect(
      tester.getCenter(texts.at(1)).dy,
      greaterThan(tester.getCenter(title).dy),
    );

    await _dispose(tester);
  });

  testWidgets('field titles stay centered at 3x text', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(3.0)),
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    final card = find.byKey(const ValueKey('matrix-field-doFirst'));
    final titleRect = tester.getRect(
      find.descendant(of: card, matching: find.text('Do first')),
    );
    final cardRect = tester.getRect(card);
    expect((titleRect.center.dx - cardRect.center.dx).abs(), lessThan(4));

    await _dispose(tester);
  });

  testWidgets('titles and mode labels stay single-line at 320dp/200%', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(2),
            ),
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    for (final title in const [
      'Do first',
      'Schedule',
      'Delegate',
      'Eliminate',
      'Auto',
      'Priority',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: '$title must not ellipsize',
      );
      expect(
        tester.widget<Text>(find.text(title)).maxLines,
        1,
        reason: '$title must stay on one line',
      );
    }
    await _dispose(tester);
  });

  testWidgets('board uses compact margins and fills the viewport', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpMatrix(tester, db);
    final first = tester.getRect(
      find.byKey(const ValueKey('matrix-field-doFirst')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('matrix-field-schedule')),
    );
    expect(first.left, lessThanOrEqualTo(DsSpace.x8));
    expect(second.right, greaterThanOrEqualTo(800 - DsSpace.x8));
    expect(second.left - first.right, lessThanOrEqualTo(DsSpace.x4));

    await _dispose(tester);
  });

  testWidgets('expanded layout lets the board use the full width', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: AppLayoutScope(
            layout: AppLayout.expanded,
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final boardWidth = tester.getSize(find.byType(MatrixBoard)).width;
    expect(boardWidth, greaterThan(DsBreakpoints.contentMax));
    expect(boardWidth, closeTo(1400 - 2 * DsSpace.x8, 0.01));

    await _dispose(tester);
  });

  testWidgets('each field exposes a scrollbar key with many tasks', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    await repo.createTask(
      title: 'Do first task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );
    await repo.createTask(
      title: 'Schedule task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 30))),
    );
    await repo.createTask(
      title: 'Delegate task',
      priority: 1,
      dueDate: _date(now.add(const Duration(days: 1))),
    );
    await repo.createTask(
      title: 'Eliminate task',
      priority: 1,
      dueDate: _date(now.add(const Duration(days: 30))),
    );

    await _pumpMatrix(tester, db);

    for (final id in const ['doFirst', 'schedule', 'delegate', 'eliminate']) {
      expect(find.byKey(ValueKey('matrix-scrollbar-$id')), findsOneWidget);
    }

    await _dispose(tester);
  });

  testWidgets('320x480 renders the tray without overflow', (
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

    await _pumpMatrix(tester, db);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('matrix-unclassified')), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('tray with many tasks stays compact and scrolls', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    for (var i = 0; i < 20; i++) {
      await repo.createTask(title: 'Unclassified $i');
    }

    await _pumpMatrix(tester, db);
    final trayHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-unclassified')))
        .height;
    expect(trayHeight, lessThanOrEqualTo(112));
    expect(
      find.byKey(const ValueKey('matrix-scrollbar-unclassified')),
      findsOneWidget,
    );

    await _dispose(tester);
  });

  testWidgets('empty tray is compact', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpMatrix(tester, db);
    final trayHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-unclassified')))
        .height;
    expect(trayHeight, lessThan(80));

    await _dispose(tester);
  });

  testWidgets('tall viewport gives taller quadrants', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    await repo.createTask(
      title: 'Do first task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );

    await _pumpMatrix(tester, db);
    final fieldHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-field-doFirst')))
        .height;
    expect(fieldHeight, greaterThan(300));

    await _dispose(tester);
  });

  testWidgets('2.5x and 3x large text scaling does not overflow', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final textScale in const [2.5, 3.0]) {
      await resetTestDb(db);
      final repo = TaskRepository(db);
      for (var i = 0; i < 6; i++) {
        await repo.createTask(title: 'Task number $i', priority: i % 4);
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
              child: const MatrixScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('matrix-unclassified')), findsOneWidget);

      await _dispose(tester);
    }
  });

  testWidgets('field fills its viewport and scrolls to the remaining rows', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final ids = <String>[];
    for (var i = 0; i < 24; i++) {
      ids.add(
        await repo.createTask(
          title: 'Do first $i',
          priority: 3,
          dueDate: _date(now.add(const Duration(days: 1))),
        ),
      );
    }

    await _pumpMatrix(tester, db);
    final listRect = tester.getRect(
      find.byKey(const ValueKey('matrix-list-doFirst')),
    );
    final visibleRows = ids.where((id) {
      final finder = find.byKey(ValueKey('matrix-task-$id'));
      if (finder.evaluate().isEmpty) return false;
      final rect = tester.getRect(finder);
      return rect.top >= listRect.top && rect.bottom <= listRect.bottom;
    });
    expect(visibleRows.length, greaterThanOrEqualTo(10));
    expect(find.byKey(ValueKey('matrix-task-${ids.last}')), findsNothing);

    await tester.drag(
      find.byKey(const ValueKey('matrix-list-doFirst')),
      const Offset(0, -2000),
    );
    await settle(tester);
    expect(find.byKey(ValueKey('matrix-task-${ids.last}')), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('800x1200 shows compact two-line rows', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final ids = <String>[];
    for (var i = 0; i < 24; i++) {
      ids.add(
        await repo.createTask(
          title: 'Do first $i',
          priority: 3,
          dueDate: _date(now.add(const Duration(days: 1))),
        ),
      );
    }

    await _pumpMatrix(tester, db);
    final listRect = tester.getRect(
      find.byKey(const ValueKey('matrix-list-doFirst')),
    );
    final visibleRows = ids.where((id) {
      final finder = find.byKey(ValueKey('matrix-task-$id'));
      if (finder.evaluate().isEmpty) return false;
      final rect = tester.getRect(finder);
      return rect.top >= listRect.top && rect.bottom <= listRect.bottom;
    });
    expect(visibleRows.length, greaterThanOrEqualTo(10));

    final firstRow = find.byKey(ValueKey('matrix-task-${ids.first}'));
    final rowHeight = tester.getSize(firstRow).height;
    expect(rowHeight, inInclusiveRange(28, 44));

    // Title takes the full row width; due metadata sits below it.
    final rowTexts = find.descendant(of: firstRow, matching: find.byType(Text));
    expect(rowTexts, findsNWidgets(2));
    final titleCenter = tester.getCenter(
      find.descendant(of: firstRow, matching: find.text('Do first 0')),
    );
    final dueCenter = tester.getCenter(rowTexts.at(1));
    expect(dueCenter.dy, greaterThan(titleCenter.dy));

    await _dispose(tester);
  });

  testWidgets('max scroll shows the last task and checkbox fully', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final ids = <String>[];
    for (var i = 0; i < 24; i++) {
      ids.add(
        await repo.createTask(
          title: 'Do first $i',
          priority: 3,
          dueDate: _date(now.add(const Duration(days: 1))),
        ),
      );
    }

    await _pumpMatrix(tester, db);
    await tester.drag(
      find.byKey(const ValueKey('matrix-list-doFirst')),
      const Offset(0, -2000),
    );
    await settle(tester);

    final lastId = ids.last;
    final cardRect = tester.getRect(
      find.byKey(const ValueKey('matrix-field-doFirst')),
    );
    final checkboxRect = tester.getRect(
      find.descendant(
        of: find.byKey(ValueKey('matrix-task-$lastId')),
        matching: find.byType(AppCheckmark),
      ),
    );
    final textRect = tester.getRect(
      find.descendant(
        of: find.byKey(ValueKey('matrix-task-$lastId')),
        matching: find.text('Do first 23'),
      ),
    );
    expect(find.text('Do first 23'), findsOneWidget);
    expect(checkboxRect.bottom, lessThanOrEqualTo(cardRect.bottom));
    expect(textRect.bottom, lessThanOrEqualTo(cardRect.bottom));

    await _dispose(tester);
  });

  testWidgets('switching auto and priority recreates field controllers', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    for (var i = 0; i < 24; i++) {
      await repo.createTask(
        title: 'Do first $i',
        priority: 3,
        dueDate: _date(now.add(const Duration(days: 1))),
      );
    }

    await _pumpMatrix(tester, db);
    await tester.drag(
      find.byKey(const ValueKey('matrix-list-doFirst')),
      const Offset(0, -200),
    );
    await settle(tester);

    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Auto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('matrix-field-doFirst')), findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const ValueKey('matrix-list-doFirst')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, 0);

    await _dispose(tester);
  });

  testWidgets('drag after scrolling still moves a task between fields', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final ids = <String>[];
    for (var i = 0; i < 24; i++) {
      ids.add(await repo.createTask(title: 'P1 task $i', priority: 4));
    }

    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.drag(
      find.byKey(const ValueKey('matrix-list-p1')),
      const Offset(0, -2000),
    );
    await settle(tester);

    final row = find.byKey(ValueKey('matrix-task-${ids.last}'));
    final target = find.byKey(const ValueKey('matrix-field-p2'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await settle(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('matrix-field-p2')),
        matching: find.text('P1 task 23'),
      ),
      findsOneWidget,
    );

    await _dispose(tester);
  });

  testWidgets('drag hover shows a static ring with no touch animation', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'Hover me', priority: 4);
    await _pumpMatrix(tester, db);
    await tester.tap(find.text('Priority'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final target = find.byKey(const ValueKey('matrix-field-p2'));
    final row = find.byKey(ValueKey('matrix-task-$id'));
    Finder hoverRing() => find.descendant(
      of: target,
      matching: find.byWidgetPredicate((widget) {
        if (widget is! DecoratedBox) return false;
        final decoration = widget.decoration;
        if (decoration is! BoxDecoration) return false;
        final border = decoration.border;
        return border is Border && border.top.width == 2;
      }),
    );
    Finder animations() => find.descendant(
      of: find.byType(MatrixBoard),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is AnimatedOpacity ||
            widget is AnimatedScale ||
            widget is AnimatedContainer ||
            widget is PressableScale,
      ),
    );
    expect(hoverRing(), findsNothing, reason: 'no drag over target yet');
    expect(animations(), findsNothing);

    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    expect(hoverRing(), findsOneWidget);
    expect(animations(), findsNothing);

    await gesture.up();
    await settle(tester);
    expect(hoverRing(), findsNothing);
    expect(animations(), findsNothing);

    await _dispose(tester);
  });

  testWidgets('empty tray adapts to 2.5x and 3x text without overflow', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final size in const [Size(320, 480), Size(800, 1200)]) {
      for (final textScale in const [2.5, 3.0]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
                child: const MatrixScreen(),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('matrix-unclassified')),
          findsOneWidget,
        );

        await _dispose(tester);
      }
    }
  });

  testWidgets('populated tray stays capped and scrollable at 3x text', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    for (var i = 0; i < 20; i++) {
      await repo.createTask(title: 'Unclassified $i');
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(3.0)),
            child: const MatrixScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    final trayHeight = tester
        .getSize(find.byKey(const ValueKey('matrix-unclassified')))
        .height;
    expect(trayHeight, lessThanOrEqualTo(280));
    expect(
      find.byKey(const ValueKey('matrix-scrollbar-unclassified')),
      findsOneWidget,
    );

    await _dispose(tester);
  });

  testWidgets('due-date and no-due rows stay compact', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final dueId = await repo.createTask(
      title: 'Due task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );
    final noDueId = await repo.createTask(title: 'No due task', priority: 3);

    await _pumpMatrix(tester, db);
    final dueHeight = tester
        .getSize(find.byKey(ValueKey('matrix-task-$dueId')))
        .height;
    final noDueHeight = tester
        .getSize(find.byKey(ValueKey('matrix-task-$noDueId')))
        .height;
    expect(dueHeight, inInclusiveRange(28, 44));
    expect(noDueHeight, inInclusiveRange(28, 36));

    await _dispose(tester);
  });

  testWidgets('no-due row stays compact', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'No due task', priority: 3);

    await _pumpMatrix(tester, db);
    final rowHeight = tester
        .getSize(find.byKey(ValueKey('matrix-task-$id')))
        .height;
    expect(rowHeight, inInclusiveRange(28, 36));

    await _dispose(tester);
  });

  testWidgets('late task shows an overdue marker, future task does not', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final lateId = await repo.createTask(
      title: 'Late task',
      priority: 3,
      dueDate: _date(now.subtract(const Duration(days: 2))),
    );
    await repo.createTask(
      title: 'Future task',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 2))),
    );

    await _pumpMatrix(tester, db);

    final lateRow = find.byKey(ValueKey('matrix-task-$lateId'));
    // Overdue is conveyed by a red date label, not a separate tag.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('matrix-field-doFirst')),
        matching: find.text('Overdue'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('matrix-field-doFirst')),
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsNothing,
    );
    final error = Theme.of(tester.element(lateRow)).colorScheme.error;
    final texts = tester.widgetList<Text>(
      find.descendant(of: lateRow, matching: find.byType(Text)),
    );
    expect(texts.any((text) => text.style?.color == error), isTrue);
    expect(
      tester
          .widget<Text>(
            find.descendant(of: lateRow, matching: find.text('Late task')),
          )
          .style
          ?.color,
      error,
    );
    expect(find.text('Future task'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('quadrant priority styling matches mode and brightness', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final brightness in const [Brightness.light, Brightness.dark]) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: const MatrixScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      void expectQuadrant(String fieldId, String title, int priority) {
        final expected = styleForStoredPriority(priority)
            .foreground(brightness);
        expect(
          _priorityBorderColor(tester, ValueKey('matrix-field-$fieldId')),
          expected,
          reason: '$fieldId border ($brightness)',
        );
        final titleWidget = tester.widget<Text>(find.text(title));
        expect(
          titleWidget.style?.color,
          expected,
          reason: '$fieldId title ($brightness)',
        );
      }

      void expectNeutral(String fieldId, String title, String reason) {
        expect(
          _priorityBorderColor(tester, ValueKey('matrix-field-$fieldId')),
          isNull,
          reason: '$fieldId has no priority border ($brightness)',
        );
        final titleWidget = tester.widget<Text>(find.text(title));
        final scheme = Theme.of(tester.element(find.text(title))).colorScheme;
        expect(titleWidget.style?.color, scheme.onSurface, reason: reason);
      }

      void expectNeutralTray() {
        expectNeutral('unclassified', 'Unclassified', 'tray title neutral');
      }

      // Auto mode quadrants stay neutral; priority colors only explicit buckets.
      expectNeutral('doFirst', 'Do first', 'auto quadrant neutral');
      expectNeutral('schedule', 'Schedule', 'auto quadrant neutral');
      expectNeutral('delegate', 'Delegate', 'auto quadrant neutral');
      expectNeutral('eliminate', 'Eliminate', 'auto quadrant neutral');
      expectNeutralTray();

      // Priority mode: p1/p2/p3/p4 -> 4/3/2/1.
      await tester.tap(find.text('Priority'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectQuadrant('p1', 'Max', 4);
      expectQuadrant('p2', 'High', 3);
      expectQuadrant('p3', 'Medium', 2);
      expectQuadrant('p4', 'Low', 1);
      expectNeutralTray();

      await _dispose(tester);
    }
  });

  testWidgets('completed matrix task row uses muted title styling', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'Completed row', priority: 3);
    await repo.completeTask(id);
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(body: MatrixTaskRow(task: task, draggable: false)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final title = tester.widget<Text>(find.text('Completed row'));
    final scheme = Theme.of(tester.element(find.text('Completed row')))
        .colorScheme;
    expect(title.style?.color, scheme.onSurfaceVariant);
    expect(title.style?.decoration, TextDecoration.lineThrough);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  });

  testWidgets('matrix task row exposes a single semantics label', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final now = DateTime.now();
    final id = await repo.createTask(
      title: 'Semantics row',
      priority: 3,
      dueDate: _date(now.add(const Duration(days: 1))),
    );

    await _pumpMatrix(tester, db);
    final handle = tester.ensureSemantics();
    final row = find.byKey(ValueKey('matrix-task-$id'));
    expect(row, findsOneWidget);

    final labelFinder = find.bySemanticsLabel(RegExp('Semantics row'));
    expect(labelFinder, findsOneWidget);
    final data = tester.getSemantics(labelFinder).getSemanticsData();
    expect(data.label, contains('Semantics row'));

    handle.dispose();
    await _dispose(tester);
  });

  testWidgets('matrix task row stays compact with a 22dp checkbox hit area', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'Compact row', priority: 3);

    await _pumpMatrix(tester, db);
    final row = find.byKey(ValueKey('matrix-task-$id'));
    expect(row, findsOneWidget);
    final rowSize = tester.getSize(row);
    expect(rowSize.height, inInclusiveRange(28, 36));

    final checkbox = find.descendant(
      of: row,
      matching: find.bySemanticsLabel('Mark complete'),
    );
    expect(checkbox, findsOneWidget);
    final checkboxSize = tester.getSize(checkbox);
    expect(checkboxSize.width, 22);
    expect(checkboxSize.height, lessThanOrEqualTo(36));
    final rowRect = tester.getRect(row);
    final checkboxRect = tester.getRect(checkbox);
    expect(checkboxRect.left - rowRect.left, lessThanOrEqualTo(4));

    await _dispose(tester);
  });
}

Color? _priorityBorderColor(WidgetTester tester, Key surfaceKey) {
  final boxes = tester.widgetList<DecoratedBox>(
    find.descendant(
      of: find.byKey(surfaceKey),
      matching: find.byType(DecoratedBox),
    ),
  );
  for (final box in boxes) {
    final decoration = box.decoration;
    if (decoration is! BoxDecoration) continue;
    final border = decoration.border;
    if (border is! Border) continue;
    final side = border.top;
    if (side.width == 1.0) return side.color;
  }
  return null;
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
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(Container());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

String _date(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
