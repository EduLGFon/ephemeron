import 'package:ephemeron/features/quick_add/presentation/widgets/color_dots_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/priority_flags_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chips_input.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/weekday_mask_row.dart';

import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpThemed(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(500, 900),
}) async {
  _setSize(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.light(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('priority flags map taps to stored 0..4 with selected ring', (
    tester,
  ) async {
    int? selected;
    await _pumpThemed(
      tester,
      PriorityFlagsRow(value: 0, onChanged: (value) => selected = value),
    );

    await tester.tap(find.byKey(const ValueKey<int>(4)));
    await tester.pump();
    expect(selected, 4);

    await tester.tap(find.byKey(const ValueKey<int>(1)));
    await tester.pump();
    expect(selected, 1);

    // Selected flag exposes selected semantics with a non-empty label.
    await _pumpThemed(tester, PriorityFlagsRow(value: 3, onChanged: (_) {}));
    final semantics = tester.getSemantics(find.byKey(const ValueKey<int>(3)));
    expect(semantics.flagsCollection.isSelected == Tristate.isTrue, isTrue);
    expect(semantics.label.isNotEmpty, isTrue);

    // 48dp touch targets.
    for (final stored in <int>[4, 3, 2, 1, 0]) {
      final size = tester.getSize(find.byKey(ValueKey<int>(stored)));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('weekday toggles flip mask bits Mon=bit0..Sun=bit6', (
    tester,
  ) async {
    int mask = 0;
    await _pumpThemed(
      tester,
      StatefulBuilder(
        builder: (context, setState) => WeekdayMaskRow(
          value: mask,
          onChanged: (value) => setState(() => mask = value),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<int>(0)));
    await tester.pump();
    expect(mask, 1);

    await tester.tap(find.byKey(const ValueKey<int>(2)));
    await tester.pump();
    expect(mask, 5);

    await tester.tap(find.byKey(const ValueKey<int>(0)));
    await tester.pump();
    expect(mask, 4);

    // Seven locale-derived labels, all distinct and non-empty.
    final labels = <String>[];
    for (var i = 0; i < 7; i++) {
      final toggle = find.byKey(ValueKey<int>(i));
      expect(toggle, findsOneWidget);
      final text = tester
          .widgetList<Text>(
            find.descendant(of: toggle, matching: find.byType(Text)),
          )
          .map((widget) => widget.data ?? '')
          .join();
      expect(text.isNotEmpty, isTrue);
      labels.add(text);
    }
    expect(labels.toSet().length, 7);

    // Selected day exposes selected semantics; targets are at least 44dp.
    expect(
      tester
              .getSemantics(find.byKey(const ValueKey<int>(2)))
              .flagsCollection
              .isSelected ==
          Tristate.isTrue,
      isTrue,
    );
    final size = tester.getSize(find.byKey(const ValueKey<int>(3)));
    expect(size.height, greaterThanOrEqualTo(44));
  });

  testWidgets('color dots report id with ring and semantics', (tester) async {
    const colors = <ColorDotSpec>[
      ColorDotSpec(id: '1', color: Color(0xFF4285F4)),
      ColorDotSpec(id: '2', color: Color(0xFF0B8043)),
      ColorDotSpec(id: '3', color: Color(0xFFD50000)),
    ];
    String? selected;
    await _pumpThemed(
      tester,
      StatefulBuilder(
        builder: (context, setState) => ColorDotsRow(
          value: selected,
          colors: colors,
          onChanged: (id) => setState(() => selected = id),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('2')));
    await tester.pump();
    expect(selected, '2');
    expect(
      tester
              .getSemantics(find.byKey(const ValueKey<String>('2')))
              .flagsCollection
              .isSelected ==
          Tristate.isTrue,
      isTrue,
    );
    expect(
      tester
              .getSemantics(find.byKey(const ValueKey<String>('1')))
              .flagsCollection
              .isSelected !=
          Tristate.isTrue,
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey<String>('3')));
    await tester.pump();
    expect(selected, '3');
  });

  testWidgets('token input adds, validates, rejects duplicates, removes', (
    tester,
  ) async {
    var values = <String>[];
    String? validator(String candidate) =>
        candidate.contains('@') ? null : 'not-an-email';
    await _pumpThemed(
      tester,
      StatefulBuilder(
        builder: (context, setState) => TokenChipsInput(
          values: values,
          hintText: 'Add email',
          validate: validator,
          onChanged: (next) => setState(() => values = next),
        ),
      ),
      size: const Size(320, 800),
    );

    final field = find.byKey(const ValueKey<String>('token-chips-field'));
    expect(field, findsOneWidget);

    // Comma commits a valid token; duplicate is ignored.
    await tester.enterText(field, 'a@example.com,');
    await tester.pump();
    expect(values, <String>['a@example.com']);
    await tester.enterText(field, 'a@example.com,');
    await tester.pump();
    expect(values, <String>['a@example.com']);

    // Space commits a second token.
    await tester.enterText(field, 'b@example.com ');
    await tester.pump();
    expect(values, <String>['a@example.com', 'b@example.com']);

    // Invalid token surfaces the caller error and is not added.
    await tester.enterText(field, 'nope,');
    await tester.pump();
    expect(values, <String>['a@example.com', 'b@example.com']);
    expect(find.text('not-an-email'), findsOneWidget);

    // Submit commits pending text and keeps focus.
    await tester.enterText(field, 'c@example.com');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(values, contains('c@example.com'));

    // Removing a chip drops it from values.
    final chip = find.byKey(const ValueKey<String>('token-chip-a@example.com'));
    expect(chip, findsOneWidget);
    final chipWidget = tester.widget<Chip>(chip);
    final tokenContext = tester.element(find.byType(TokenChipsInput));
    expect(
      chipWidget.deleteButtonTooltipMessage,
      MaterialLocalizations.of(tokenContext).deleteButtonTooltip,
    );
    await tester.tap(
      find.descendant(of: chip, matching: find.byIcon(Icons.cancel)),
    );
    await tester.pump();
    expect(values.contains('a@example.com'), isFalse);

    expect(tester.takeException(), isNull);
  });

  testWidgets('token input commits multiple pasted tokens at once', (
    tester,
  ) async {
    var values = <String>[];
    await _pumpThemed(
      tester,
      StatefulBuilder(
        builder: (context, setState) => TokenChipsInput(
          values: values,
          hintText: 'Add email',
          onChanged: (next) => setState(() => values = next),
        ),
      ),
      size: const Size(320, 800),
    );

    final field = find.byKey(const ValueKey<String>('token-chips-field'));
    await tester.tap(field);
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'a@b.com,c@d.com,'),
    );
    await tester.pump();
    expect(values, <String>['a@b.com', 'c@d.com']);

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
  });
}
