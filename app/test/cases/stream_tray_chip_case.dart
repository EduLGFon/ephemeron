import 'package:ephemeron/features/stream/presentation/tray/tray_item.dart';
import 'package:ephemeron/features/stream/presentation/tray/tray_chip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TrayItem item() => TrayItem(
    id: 't',
    title: 'Task',
    listId: 'l',
    listName: 'List',
    colorArgb: 0xFF000000,
  );

  testWidgets('chip min touch target 48', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrayChip(item: item(), onTap: () {}),
        ),
      ),
    );
    await tester.pump();
    final size = tester.getSize(find.byType(TrayChip));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
  });

  testWidgets('selected chip uses opacity and scale transform', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrayChip(item: item(), onTap: () {}, selected: true),
        ),
      ),
    );
    await tester.pump();

    final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(scale.scale, lessThan(1.0));
    final opacity = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(opacity.opacity, 1.0);
  });

  testWidgets('drag placeholder uses reduced opacity and scale', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrayChip(item: item(), onTap: () {}),
        ),
      ),
    );
    await tester.pump();

    final draggable = tester.widget<LongPressDraggable<String>>(
      find.byType(LongPressDraggable<String>),
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: draggable.childWhenDragging)),
    );
    await tester.pump();

    final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    final opacity = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(scale.scale, lessThan(1.0));
    expect(opacity.opacity, closeTo(0.4, 0.001));
  });

  testWidgets('drag feedback is instant with reduced motion', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: TrayChip(
              item: TrayItem(
                id: 't',
                title: 'Task',
                listId: 'l',
                listName: 'List',
                colorArgb: 0xFF000000,
              ),
              onTap: _noop,
              selected: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    final opacity = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(scale.duration, Duration.zero);
    expect(opacity.duration, Duration.zero);
    expect(scale.scale, lessThan(1.0));
  });
}

void _noop() {}
