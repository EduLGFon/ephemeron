import 'package:ephemeron/features/notes/presentation/markdown_editing_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

List<TextSpan> _flatten(TextSpan span) {
  final out = <TextSpan>[];
  void walk(InlineSpan node) {
    if (node is TextSpan) {
      if (node.text != null) out.add(node);
      for (final child in node.children ?? const <InlineSpan>[]) {
        walk(child);
      }
    }
  }

  walk(span);
  return out;
}

void main() {
  testWidgets('styles headings and bold content while dimming markers', (
    tester,
  ) async {
    final controller = MarkdownEditingController(
      text: '# Heading\n\nHello **world**',
    );
    addTearDown(controller.dispose);
    late TextSpan span;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            span = controller.buildTextSpan(
              context: context,
              style: const TextStyle(color: Colors.black, fontSize: 14),
              withComposing: false,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    final spans = _flatten(span);
    // The span tree must preserve every character exactly.
    expect(spans.map((s) => s.text).join(), controller.text);

    final heading = spans.firstWhere(
      (s) =>
          s.text!.contains('Heading') && s.style?.fontWeight == FontWeight.bold,
    );
    expect(heading.style?.fontWeight, FontWeight.bold);

    final bold = spans.firstWhere((s) => s.text == 'world');
    expect(bold.style?.fontWeight, FontWeight.bold);

    final markers = spans.where((s) => s.text == '**').toList();
    expect(markers, isNotEmpty);
    for (final marker in markers) {
      expect(marker.style?.color?.a ?? 1, lessThan(1));
    }
  });

  testWidgets('keeps span text equal to the controller value while typing', (
    tester,
  ) async {
    final controller = MarkdownEditingController();
    addTearDown(controller.dispose);
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );

    for (final value in [
      '',
      'plain typing',
      '## Heading\n\n- [ ] task',
      'a **bold** and `code` and [link](https://example.com)',
    ]) {
      controller.text = value;
      final built = controller.buildTextSpan(
        context: ctx,
        style: const TextStyle(color: Colors.black),
        withComposing: false,
      );
      expect(_flatten(built).map((s) => s.text).join(), value);
    }
  });

  testWidgets('single-character shortcuts: *bold*, _italic_, ~strike~', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );

    Future<List<TextSpan>> spansFor(String value) async {
      final controller = MarkdownEditingController(text: value);
      addTearDown(controller.dispose);
      final built = controller.buildTextSpan(
        context: ctx,
        style: const TextStyle(color: Colors.black),
        withComposing: false,
      );
      // Span text must always equal controller text.
      expect(_flatten(built).map((s) => s.text).join(), value);
      return _flatten(built);
    }

    // *bold* renders bold.
    final star = await spansFor('*bold*');
    final starText = star.firstWhere((s) => s.text == 'bold');
    expect(starText.style?.fontWeight, FontWeight.bold);
    for (final m in star.where((s) => s.text == '*')) {
      expect(m.style?.color?.a ?? 1, lessThan(1));
    }

    // _italic_ renders italic (not bold).
    final underscore = await spansFor('_italic_');
    final underscoreText = underscore.firstWhere((s) => s.text == 'italic');
    expect(underscoreText.style?.fontStyle, FontStyle.italic);
    expect(underscoreText.style?.fontWeight, isNot(FontWeight.bold));
    for (final m in underscore.where((s) => s.text == '_')) {
      expect(m.style?.color?.a ?? 1, lessThan(1));
    }

    // ~strike~ renders strikethrough.
    final tilde = await spansFor('~strike~');
    final tildeText = tilde.firstWhere((s) => s.text == 'strike');
    expect(tildeText.style?.decoration, TextDecoration.lineThrough);
    for (final m in tilde.where((s) => s.text == '~')) {
      expect(m.style?.color?.a ?? 1, lessThan(1));
    }

    // ** still bold.
    final dstar = await spansFor('**bold**');
    expect(
      dstar.firstWhere((s) => s.text == 'bold').style?.fontWeight,
      FontWeight.bold,
    );

    // ~~ still strike.
    final dtilde = await spansFor('~~strike~~');
    expect(
      dtilde.firstWhere((s) => s.text == 'strike').style?.decoration,
      TextDecoration.lineThrough,
    );

    // __ still bold.
    final dunderscore = await spansFor('__bold__');
    expect(
      dunderscore.firstWhere((s) => s.text == 'bold').style?.fontWeight,
      FontWeight.bold,
    );

    // ***bold italic***.
    final triple = await spansFor('***both***');
    final tripleText = triple.firstWhere((s) => s.text == 'both');
    expect(tripleText.style?.fontWeight, FontWeight.bold);
    expect(tripleText.style?.fontStyle, FontStyle.italic);
  });

  testWidgets('code and links are untouched by single-character shortcuts', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );

    final code = '`*x*`';
    final controller = MarkdownEditingController(
      text: '$code and [a](https://example.com/*x*)',
    );
    addTearDown(controller.dispose);
    final spans = _flatten(
      controller.buildTextSpan(
        context: ctx,
        style: const TextStyle(color: Colors.black),
        withComposing: false,
      ),
    );
    expect(spans.map((s) => s.text).join(), controller.text);
    // Inline code content is not turned into bold.
    final codeSpan = spans.firstWhere((s) => s.text == '*x*');
    expect(codeSpan.style?.fontWeight, isNot(FontWeight.bold));
    // Link structure preserved verbatim.
    expect(
      spans.map((s) => s.text).join(),
      contains('[a](https://example.com/*x*)'),
    );
  });
}
