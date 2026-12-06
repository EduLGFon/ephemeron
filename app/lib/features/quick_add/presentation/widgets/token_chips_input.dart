// Free-form token input for quick-add (guest emails, #tags).
// Entries commit on submit, comma, or whitespace; committed values render
// as removable chips. Validation messages come from the caller; this widget
// defines no visible strings besides [hintText].
import 'package:ephemeron/core/design/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Text field that collects a list of tokens as chips.
///
/// Typing a comma or whitespace commits the pending text; submitting the
/// field commits it too. [validate] returns an error string for a rejected
/// candidate or null to accept it. Duplicates are silently ignored. Focus
/// stays in the field after committing or removing a chip.
class TokenChipsInput extends StatefulWidget {
  const TokenChipsInput({
    super.key,
    required this.values,
    required this.onChanged,
    required this.hintText,
    this.validate,
  });

  final List<String> values;

  final ValueChanged<List<String>> onChanged;

  final String? hintText;

  /// Returns an error message for [candidate], or null to accept it.
  final String? Function(String candidate)? validate;

  @override
  State<TokenChipsInput> createState() => _TokenChipsInputState();
}

class _TokenChipsInputState extends State<TokenChipsInput> {
  static final RegExp _separator = RegExp(r'[,\s]');
  static final RegExp _trailingSeparator = RegExp(r'[,\s]$');
  static final RegExp _split = RegExp(r'[,\s]+');

  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Returns true when [raw] was accepted as a new token.
  bool _tryAdd(String raw) {
    final candidate = raw.trim();
    if (candidate.isEmpty) return false;
    if (widget.values.contains(candidate)) return false;
    final message = widget.validate?.call(candidate);
    if (message != null) {
      setState(() => _error = message);
      return false;
    }
    widget.onChanged(<String>[...widget.values, candidate]);
    return true;
  }

  void _onTextChanged(String text) {
    if (!_separator.hasMatch(text)) return;
    final parts = text.split(_split);
    var carry = '';
    if (!_trailingSeparator.hasMatch(text) && parts.isNotEmpty) {
      carry = parts.removeLast();
    }
    final accepted = <String>[];
    var added = false;
    var hasError = false;
    String? lastError;
    for (final part in parts) {
      final candidate = part.trim();
      if (candidate.isEmpty) continue;
      if (widget.values.contains(candidate) || accepted.contains(candidate)) {
        continue;
      }
      final message = widget.validate?.call(candidate);
      if (message != null) {
        hasError = true;
        lastError = message;
        continue;
      }
      accepted.add(candidate);
      added = true;
    }
    if (accepted.isNotEmpty) {
      widget.onChanged(<String>[...widget.values, ...accepted]);
    }
    _controller.value = TextEditingValue(
      text: carry,
      selection: TextSelection.collapsed(offset: carry.length),
    );
    if (added && _error != null) {
      setState(() => _error = null);
    } else if (hasError && lastError != null && !added) {
      setState(() => _error = lastError);
    }
  }

  void _onSubmitted(String text) {
    if (_tryAdd(text)) {
      setState(() => _error = null);
    }
    _controller.clear();
    _focusNode.requestFocus();
  }

  void _remove(String value) {
    widget.onChanged(
      widget.values.where((element) => element != value).toList(),
    );
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.values.isNotEmpty) ...<Widget>[
          Wrap(
            spacing: DsSpace.x8,
            runSpacing: DsSpace.x8,
            children: <Widget>[
              for (final value in widget.values)
                Chip(
                  key: ValueKey<String>('token-chip-$value'),
                  label: Text(value),
                  onDeleted: () => _remove(value),
                  deleteButtonTooltipMessage: MaterialLocalizations.of(context)
                      .deleteButtonTooltip,
                ),
            ],
          ),
          const SizedBox(height: DsSpace.x8),
        ],
        TextField(
          key: const ValueKey<String>('token-chips-field'),
          controller: _controller,
          focusNode: _focusNode,
          decoration: InputDecoration(
            hintText: widget.hintText,
            errorText: _error,
          ),
          textInputAction: TextInputAction.done,
          onChanged: _onTextChanged,
          onSubmitted: _onSubmitted,
        ),
      ],
    );
  }
}
