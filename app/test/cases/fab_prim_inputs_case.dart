import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/chip_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/preset_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/type_segmented_control.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

void main() {
  testWidgets('AutoGrowTextField builds and accepts input', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: AutoGrowTextField(
            controller: controller,
            minLines: 1,
            maxLines: 3,
            hintText: 'hint',
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextField),
      'line1\nline2\nline3\nline4',
    );
    await tester.pump();
    expect(controller.text, contains('line4'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TypeSegmentedControl changes selection', (tester) async {
    String selected = 'a';
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TypeSegmentedControl<String>(
              segments: const <TypeSegment<String>>[
                TypeSegment<String>(value: 'a', label: 'A'),
                TypeSegment<String>(value: 'b', label: 'B'),
              ],
              selected: selected,
              onChanged: (v) => setState(() => selected = v),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('B'));
    await tester.pump();
    expect(selected, 'b');
  });

  testWidgets('PresetRow fires and reports active', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: PresetRow<String>(
            presets: const <String>['a', 'b'],
            isActive: (p) => p == 'a',
            onSelected: (p) => selected = p,
            labelOf: (p) => 'Label $p',
          ),
        ),
      ),
    );
    await tester.tap(find.text('Label b'));
    await tester.pump();
    expect(selected, 'b');
    expect(find.text('Label a'), findsOneWidget);
    expect(find.text('Label b'), findsOneWidget);
  });

  testWidgets('ToggleTile fires onChanged', (tester) async {
    bool value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ToggleTile(
              label: 'Toggle',
              value: value,
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(value, isTrue);
  });

  testWidgets('ChipRow renders many children without overflow at 320dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: ChipRow(
            children: List<Widget>.generate(
              20,
              (i) => Chip(label: Text('chip $i')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('SettingTile renders label and value', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Scaffold(
          body: SettingTile(label: 'Label', value: 'Value', onTap: () {}),
        ),
      ),
    );
    expect(find.text('Label'), findsOneWidget);
    expect(find.text('Value'), findsOneWidget);
  });
}
