import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/domain/quick_add_parser.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chip.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A title field that renders committed parsed tokens as chips after the
/// editable plain text and highlights recognized tokens while typing.
class TokenizedTitleField extends ConsumerStatefulWidget {
  const TokenizedTitleField({super.key, this.hintText, this.autofocus = false});

  final String? hintText;
  final bool autofocus;

  @override
  ConsumerState<TokenizedTitleField> createState() =>
      _TokenizedTitleFieldState();
}

class _TokenizedTitleFieldState extends ConsumerState<TokenizedTitleField> {
  late final _TokenTextController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = _TokenTextController(
      locale: ref.read(quickAddLocaleProvider),
      clock: ref.read(quickAddClockProvider),
    );
    _focusNode = FocusNode();
    final initial = ref.read(quickAddControllerProvider).plainTitle;
    _controller.text = initial;
    _controller.selection = TextSelection.collapsed(offset: initial.length);
    _focusNode.onKeyEvent = _onKey;
    _focusNode.addListener(_handleFocusChange);
    if (widget.autofocus) {
      _focusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (!_focusNode.hasFocus) {
      _commit(_controller.text);
    }
  }

  void _commit(String text) {
    if (_controller.value.composing.isValid) return;
    final notifier = ref.read(quickAddControllerProvider.notifier);
    final returned = notifier.commitText(text);
    if (returned != _controller.text) {
      _controller.value = TextEditingValue(
        text: returned,
        selection: TextSelection.collapsed(offset: returned.length),
      );
    }
  }

  void _onChanged(String text) {
    final notifier = ref.read(quickAddControllerProvider.notifier);
    // Keep the draft title in sync even while the IME is composing: adb,
    // hardware keyboards and some IMEs leave the composing range valid for
    // the whole edit, which used to leave draft.title empty and Create
    // disabled. Token parsing stays deferred until composition ends.
    notifier.setPlainTitle(text);
    if (_controller.value.composing.isValid) return;
    final trailingSpace =
        text.isNotEmpty && _isWhitespace(text.codeUnitAt(text.length - 1));
    if (trailingSpace) {
      _commit(text);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace &&
        _controller.text.isEmpty) {
      final notifier = ref.read(quickAddControllerProvider.notifier);
      final raw = notifier.undoLastToken();
      if (raw != null) {
        _controller.value = TextEditingValue(
          text: raw,
          selection: TextSelection.collapsed(offset: raw.length),
        );
        notifier.setPlainTitle(raw);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  FabField _fieldFor(ParsedToken token) => switch (token.kind) {
    ParsedTokenKind.date => FabField.date,
    ParsedTokenKind.time => FabField.time,
    ParsedTokenKind.duration => FabField.duration,
    ParsedTokenKind.repeat => FabField.repeat,
    ParsedTokenKind.priority => FabField.priority,
    ParsedTokenKind.tag => FabField.tag,
    ParsedTokenKind.container => FabField.container,
  };

  @override
  Widget build(BuildContext context) {
    // Only the text, committed tokens and hand-set fields matter here; a
    // wheel or draft change must not rebuild the input.
    final (plainTitle, tokens, userSet) = ref.watch(
      quickAddControllerProvider.select(
        (state) => (state.plainTitle, state.tokens, state.userSet),
      ),
    );
    // Keep controller text in sync with external state changes while not
    // actively editing.
    if (!_controller.value.composing.isValid &&
        _controller.text != plainTitle) {
      _controller.value = TextEditingValue(
        text: plainTitle,
        selection: TextSelection.collapsed(offset: plainTitle.length),
      );
    }

    final notifier = ref.read(quickAddControllerProvider.notifier);

    final chips = <Widget>[
      for (int i = 0; i < tokens.length; i++)
        TokenChip(
          key: ValueKey<String>('token-chip-$i'),
          label: tokens[i].label,
          accent: !userSet.contains(_fieldFor(tokens[i])),
          onDeleted: () => notifier.removeToken(i),
        ),
    ];

    final textField = TextField(
      key: const ValueKey<String>('quick-create-input'),
      controller: _controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      minLines: 1,
      maxLines: 1,
      textInputAction: TextInputAction.done,
      onSubmitted: _commit,
      onChanged: _onChanged,
      onEditingComplete: () => _commit(_controller.text),
      decoration: InputDecoration(
        hintText: widget.hintText,
        border: InputBorder.none,
        isDense: true,
      ),
      style: Theme.of(context).textTheme.bodyMedium,
    );

    if (chips.isEmpty) {
      return textField;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        textField,
        const SizedBox(height: DsSpace.x8),
        Wrap(
          spacing: DsSpace.x8,
          runSpacing: DsSpace.x8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: chips,
        ),
      ],
    );
  }
}

class _TokenTextController extends TextEditingController {
  _TokenTextController({required this.locale, required this.clock});

  final String locale;
  final DateTime Function() clock;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = value.text;
    if (text.isEmpty) {
      return TextSpan(style: style, text: text);
    }
    final parser = FabParser(locale: locale);
    final hits = parser.scan(text, now: clock());
    if (hits.isEmpty) {
      return TextSpan(style: style, text: text);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    final tint = Theme.of(context).colorScheme.primary;
    for (final hit in hits) {
      if (hit.start > cursor) {
        spans.add(
          TextSpan(style: style, text: text.substring(cursor, hit.start)),
        );
      }
      spans.add(
        TextSpan(
          style: (style ?? const TextStyle()).copyWith(color: tint),
          text: text.substring(hit.start, hit.end),
        ),
      );
      cursor = hit.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(style: style, text: text.substring(cursor)));
    }
    // Preserve composing underline if present.
    if (withComposing && value.composing.isValid) {
      // Apply composing style to the composing range by rebuilding is complex;
      // fall back to default underline by wrapping whole span? Keep simple.
    }
    return TextSpan(style: style, children: spans);
  }
}

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 || (codeUnit >= 0x09 && codeUnit <= 0x0D);
