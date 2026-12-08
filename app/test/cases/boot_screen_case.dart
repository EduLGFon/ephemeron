import 'package:ephemeron/app/boot/boot_gate.dart';
import 'package:ephemeron/core/design/components/ephemeron_mark.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({
  required bool ready,
  bool enabled = true,
  bool reduceMotion = false,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: BootGate(
        ready: ready,
        enabled: enabled,
        child: const Scaffold(body: Center(child: Text('app'))),
      ),
    ),
  );
}

void main() {
  testWidgets('boot gate shows the brand then fades to the app', (
    tester,
  ) async {
    await tester.pumpWidget(_app(ready: false));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Ephemeron'), findsOneWidget);
    expect(find.text('LOCAL-FIRST'), findsNothing);

    await tester.pumpWidget(_app(ready: true));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ephemeron'), findsNothing);
    expect(find.text('app'), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('boot gate is skipped for direct routes', (tester) async {
    await tester.pumpWidget(_app(ready: false, enabled: false));
    await tester.pump();
    expect(find.text('Ephemeron'), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('reduced motion shows a static boot mark', (tester) async {
    await tester.pumpWidget(_app(ready: false, reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Ephemeron'), findsOneWidget);

    await tester.pumpWidget(_app(ready: true, reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Ephemeron'), findsNothing);
    expect(find.text('app'), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('boot mark visibly animates within the minimum window', (
    tester,
  ) async {
    await tester.pumpWidget(_app(ready: false));
    await tester.pump(const Duration(milliseconds: 120));
    final first = _bootMarkT(tester);
    await tester.pump(const Duration(milliseconds: 200));
    final second = _bootMarkT(tester);
    expect(second, isNot(first));

    await tester.pumpWidget(Container());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('boot gate always releases after the maximum wait', (
    tester,
  ) async {
    await tester.pumpWidget(_app(ready: false));
    await tester.pump(const Duration(milliseconds: 2700));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ephemeron'), findsNothing);
    expect(find.text('app'), findsOneWidget);
    await tester.pumpWidget(Container());
    await tester.pump(const Duration(seconds: 1));
  });
}

double _bootMarkT(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(EphemeronMark),
      matching: find.byType(CustomPaint),
    ),
  );
  return (paint.painter! as EphemeronMarkPainter).t;
}
