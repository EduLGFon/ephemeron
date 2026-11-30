import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _opacity(WidgetTester tester) {
  final opacity = tester.widget<Opacity>(
    find.descendant(
      of: find.byType(MotionEnter),
      matching: find.byType(Opacity),
    ),
  );
  return opacity.opacity;
}

List<Transform> _transforms(WidgetTester tester) {
  return tester
      .widgetList<Transform>(
        find.descendant(
          of: find.byType(MotionEnter),
          matching: find.byType(Transform),
        ),
      )
      .toList();
}

void main() {
  testWidgets('MotionEnter animates opacity and transform then settles', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: MotionEnter(child: Text('hello'))),
      ),
    );
    await tester.pump();

    expect(_opacity(tester), closeTo(0.0, 0.001));
    final transforms0 = _transforms(tester);
    expect(transforms0, hasLength(2));
    expect(transforms0[0].transform.storage[13], closeTo(12.0, 0.01));
    expect(transforms0[1].transform.storage[0], closeTo(0.97, 0.01));

    await tester.pump(const Duration(milliseconds: 60));
    final opacity60 = _opacity(tester);
    expect(opacity60, greaterThan(0.0));
    expect(opacity60, lessThan(1.0));
    final transforms60 = _transforms(tester);
    expect(transforms60[0].transform.storage[13], greaterThan(0.0));
    expect(transforms60[0].transform.storage[13], lessThan(12.0));
    expect(transforms60[1].transform.storage[0], greaterThan(0.97));
    expect(transforms60[1].transform.storage[0], lessThan(1.0));

    await tester.pump(const Duration(milliseconds: 60));
    final opacity120 = _opacity(tester);
    expect(opacity120, greaterThan(opacity60));

    await tester.pump(const Duration(milliseconds: 120));
    expect(_opacity(tester), closeTo(1.0, 0.001));
    final transforms240 = _transforms(tester);
    expect(transforms240[0].transform.storage[13], closeTo(0.0, 0.01));
    expect(transforms240[1].transform.storage[0], closeTo(1.0, 0.01));
  });

  testWidgets('MotionEnter is static under reduced motion', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: MotionEnter(child: Text('hello'))),
        ),
      ),
    );
    await tester.pump();
    expect(_opacity(tester), closeTo(1.0, 0.001));
    final transforms = _transforms(tester);
    expect(transforms[0].transform.storage[13], closeTo(0.0, 0.01));
    expect(transforms[1].transform.storage[0], closeTo(1.0, 0.01));

    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), closeTo(1.0, 0.001));
  });
}
