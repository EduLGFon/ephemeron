import 'package:ephemeron/core/design/components/app_wheel.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
}
