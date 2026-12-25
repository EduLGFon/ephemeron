import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chip.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(WidgetTester tester, {Size? size}) {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  return ProviderScope(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(
        () => DateTime(2026, 3, 4, 9, 20),
      ),
      quickAddLocaleProvider.overrideWithValue('en'),
    ],
    child: MaterialApp(
      theme: EphemeronTheme.build(
        mode: 'light',
        platformBrightness: Brightness.light,
      ),
      home: Scaffold(body: TokenizedTitleField(hintText: 'hint')),
    ),
  );
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(TokenizedTitleField)));

void main() {
  testWidgets(
    'committing tomorrow then space moves it to a chip and strips text',
    (tester) async {
      await tester.pumpWidget(_app(tester));
      expect(
        find.byKey(const ValueKey<String>('quick-create-input')),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'tomorrow ');
      await tester.pump();
      expect(find.byType(TokenChip), findsOneWidget);
      expect(find.text('Tomorrow'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, ' ');
      final state = _container(tester).read(quickAddControllerProvider);
      expect(state.tokens.length, 1);
      expect(state.plainTitle, ' ');
    },
  );

  testWidgets('dentist stays plain after trailing space', (tester) async {
    await tester.pumpWidget(_app(tester));
    await tester.enterText(find.byType(TextField), 'dentist ');
    await tester.pump();
    expect(find.byType(TokenChip), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'dentist ');
    final state = _container(tester).read(quickAddControllerProvider);
    expect(state.tokens, isEmpty);
    expect(state.plainTitle, 'dentist ');
  });

  testWidgets('chip delete removes token', (tester) async {
    await tester.pumpWidget(_app(tester));
    await tester.enterText(find.byType(TextField), 'tomorrow ');
    await tester.pump();
    expect(find.byType(TokenChip), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.byType(TokenChip), findsNothing);
    final state = _container(tester).read(quickAddControllerProvider);
    expect(state.tokens, isEmpty);
  });

  testWidgets('backspace on empty restores raw token text', (tester) async {
    await tester.pumpWidget(_app(tester));
    await tester.enterText(find.byType(TextField), 'tomorrow ');
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, ' ');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(field.controller!.text, 'tomorrow');
    final state = _container(tester).read(quickAddControllerProvider);
    expect(state.tokens, isEmpty);
    expect(state.plainTitle, 'tomorrow');
  });

  testWidgets('IME composing blocks commit but still syncs the draft title', (
    tester,
  ) async {
    await tester.pumpWidget(_app(tester));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'tomorrow ',
        selection: TextSelection.collapsed(offset: 9),
        composing: TextRange(start: 0, end: 9),
      ),
    );
    await tester.pump();
    final container = _container(tester);
    final state = container.read(quickAddControllerProvider);
    expect(state.tokens, isEmpty);
    expect(state.plainTitle, 'tomorrow ');
    expect(state.draft.title, 'tomorrow ');
    expect(
      container.read(quickAddControllerProvider.notifier).canSubmit,
      isTrue,
    );
  });

  testWidgets('highlight span tints recognized token', (tester) async {
    await tester.pumpWidget(_app(tester));
    final container = _container(tester);
    container
        .read(quickAddControllerProvider.notifier)
        .setPlainTitle('tomorrow');
    await tester.pump();
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    final span = editable.controller.buildTextSpan(
      context: tester.element(find.byType(EditableText)),
      style: Theme.of(tester.element(find.byType(EditableText)))
          .textTheme
          .bodyMedium,
      withComposing: false,
    );
    expect(span.children, isNotNull);
    final tinted = span.children!.whereType<TextSpan>().any(
      (s) =>
          s.text == 'tomorrow' &&
          s.style?.color ==
              Theme.of(tester.element(find.byType(EditableText)))
                  .colorScheme
                  .primary,
    );
    expect(tinted, isTrue);
  });

  testWidgets(
    'chip accent while parser-set, not after updateDraft(userField)',
    (tester) async {
      await tester.pumpWidget(_app(tester));
      await tester.enterText(find.byType(TextField), 'tomorrow ');
      await tester.pump();
      TokenChip chip = tester.widget<TokenChip>(find.byType(TokenChip));
      expect(chip.accent, isTrue);
      final container = _container(tester);
      container
          .read(quickAddControllerProvider.notifier)
          .updateDraft((d) => d, userField: FabField.date);
      await tester.pump();
      chip = tester.widget<TokenChip>(find.byType(TokenChip));
      expect(chip.accent, isFalse);
    },
  );

  testWidgets('320dp no overflow with 2 chips', (tester) async {
    await tester.pumpWidget(_app(tester, size: const Size(320, 640)));
    await tester.enterText(find.byType(TextField), 'tomorrow today ');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(TokenChip), findsNWidgets(2));
  });
}
