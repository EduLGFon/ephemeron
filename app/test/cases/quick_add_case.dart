import 'package:ephemeron/app/shell/quick_create_pill.dart';
import 'package:ephemeron/core/design/components/app_wheel.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/parsing/quick_add_parser.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pumpQuickCreatePill(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  QuickCreatePill.debugResetLastKind();
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        taskListsProvider.overrideWith(
          (ref) => Stream.value(const <TaskList>[]),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Center(child: QuickCreatePill())),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
  await tester.pump(const Duration(milliseconds: 350));
}

void _expectFullLabel(WidgetTester tester, Finder finder) {
  final label = tester.widget<Text>(finder);
  final painter = TextPainter(
    text: TextSpan(text: label.data, style: label.style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(tester.element(finder)),
    maxLines: 1,
  )..layout();
  // An ellipsized wheel row is narrower than the measured natural label.
  expect(tester.getRect(finder).width, greaterThanOrEqualTo(painter.width - 1));
}

void main() {
  test('shorthands extracted, rest parsed for date', () {
    final p = parseQuickAdd(
      'Buy milk #groceries ~home -p1 tomorrow 9h',
      now: DateTime(2026, 3, 2, 8),
    );
    expect(p.title, 'Buy milk');
    expect(p.tags, ['groceries']);
    expect(p.list, 'home');
    expect(p.priority, 4);
    expect(p.due, DateTime(2026, 3, 3, 9));
  });

  test('plain title stays intact', () {
    final p = parseQuickAdd('Read a book', now: DateTime(2026, 3, 2, 8));
    expect(p.title, 'Read a book');
    expect(p.tags, isEmpty);
    expect(p.priority, 0);
    expect(p.due, isNull);
  });

  test('recurrence phrases produce rrule', () {
    final p = parseQuickAdd('Gym todo dia 8h', now: DateTime(2026, 3, 2, 8));
    expect(p.rrule, 'FREQ=DAILY');
    expect(p.due, DateTime(2026, 3, 2, 8));
  });

  testWidgets('WheelSelector renders items and reports selection', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WheelSelector<int>(
            items: const <WheelItem<int>>[
              WheelItem<int>(
                value: 0,
                label: 'None',
                icon: Icons.flag_outlined,
                key: ValueKey('wheel-0'),
              ),
              WheelItem<int>(
                value: 1,
                label: 'P1',
                icon: Icons.flag,
                color: Color(0xFFD32F2F),
                key: ValueKey('wheel-1'),
              ),
            ],
            value: 0,
            onChanged: (value) => selected = value,
            semanticsLabel: 'Priority',
          ),
        ),
      ),
    );

    expect(find.text('None'), findsOneWidget);
    expect(find.text('P1'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wheel-1')));
    await tester.pump();
    expect(selected, 1);
  });

  testWidgets('AppPriorityFlag renders flag icon only, no P-number text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              AppPriorityFlag(flag: PriorityFlag.p1),
              AppPriorityFlag(flag: PriorityFlag.none),
            ],
          ),
        ),
      ),
    );

    // p1 + rendered none => two flags; no visible P-number or 'None' text.
    expect(find.byIcon(Icons.flag), findsNWidgets(2));
    expect(find.text('P1'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && RegExp(r'^P[1-4]$').hasMatch(w.data ?? ''),
      ),
      findsNothing,
    );
    // PriorityFlag.none is no longer hidden; it renders gray + Unclassified
    // only when a label is requested. No 'None' text.
    expect(find.text('None'), findsNothing);
    expect(find.text('Unclassified'), findsNothing);
  });

  testWidgets('AppPriorityFlag shows visible name label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppPriorityFlag(flag: PriorityFlag.p1, showLabel: true),
        ),
      ),
    );
    expect(find.text('Max'), findsOneWidget);
    expect(find.text('P1'), findsNothing);
  });

  test('priority flag mapping is stable', () {
    expect(priorityFlag(4), PriorityFlag.p1);
    expect(priorityFlag(1), PriorityFlag.p4);
    expect(priorityFlag(0), PriorityFlag.none);
    expect(priorityFlagValue(PriorityFlag.p1), 4);
    expect(visualPriority(4), 1);
    expect(storedPriority(1), 4);
    expect(priorityFlagLabel(PriorityFlag.p1), 'Max');
    expect(priorityFlagLabel(PriorityFlag.p4), 'Low');
    expect(priorityFlagLabel(PriorityFlag.none), isNull);
    expect(matrixPriorityLabel(4), 'Max');
    expect(matrixPriorityLabel(1), 'Low');
    expect(matrixPriorityLabel(0), isNull);
  });

  testWidgets('quick-create keeps Unclassified and the last column visible '
      'at 320dp with large text', (tester) async {
    await _pumpQuickCreatePill(tester);

    final label = find.text('Unclassified');
    expect(label, findsOneWidget);
    _expectFullLabel(tester, label);

    // Collapsed strip: every column, including the last one, is reachable
    // when the row is scrolled to its end.
    final horizontal = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    expect(horizontal, findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: horizontal, matching: find.byType(Scrollable)),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();
    final collapsedCard = tester.getRect(
      find.byKey(const ValueKey<String>('quick-create-card')),
    );
    expect(
      tester.getRect(find.text('Pinned')).right,
      lessThanOrEqualTo(collapsedCard.right),
    );

    // Fullscreen grid: no horizontal clipping, all columns fit the card.
    await tester.tap(
      find.byKey(const ValueKey<String>('quick-create-drag-handle')),
    );
    await tester.pump(const Duration(milliseconds: 350));
    final grid = find.byKey(
      const ValueKey<String>('quick-create-selector-grid'),
    );
    expect(grid, findsOneWidget);
    expect(tester.getRect(grid).right, lessThanOrEqualTo(collapsedCard.right));
    expect(find.text('Unclassified'), findsOneWidget);
    _expectFullLabel(tester, find.text('Unclassified'));
    expect(tester.takeException(), isNull);
  });
}
