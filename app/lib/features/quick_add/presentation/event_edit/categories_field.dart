// Categories chips input for the FAB event pane, wired to
// EventDraft.categories (Microsoft categories round-trip through the
// merged contract). Comma- or whitespace-separated entries commit to
// chips; committed values render as removable chips like the guests field.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Chips editor for event categories.
class EventCategoriesField extends StatefulWidget {
  const EventCategoriesField({
    super.key,
    required this.values,
    required this.onChanged,
    this.hintText,
  });

  final List<String> values;
  final ValueChanged<List<String>> onChanged;
  final String? hintText;

  @override
  State<EventCategoriesField> createState() => _EventCategoriesFieldState();
}

class _EventCategoriesFieldState extends State<EventCategoriesField> {
  static final RegExp _separator = RegExp(r'[,\s]');
  static final RegExp _trailingSeparator = RegExp(r'[,\s]$');
  static final RegExp _split = RegExp(r'[,\s]+');

  late final TextEditingController _controller;
  late final FocusNode _focusNode;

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

  bool _tryAdd(String raw) {
    final candidate = raw.trim();
    if (candidate.isEmpty) return false;
    if (widget.values.contains(candidate)) return false;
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
    for (final part in parts) {
      final candidate = part.trim();
      if (candidate.isEmpty) continue;
      if (widget.values.contains(candidate) || accepted.contains(candidate)) {
        continue;
      }
      accepted.add(candidate);
    }
    if (accepted.isNotEmpty) {
      widget.onChanged(<String>[...widget.values, ...accepted]);
    }
    _controller.value = TextEditingValue(
      text: carry,
      selection: TextSelection.collapsed(offset: carry.length),
    );
  }

  void _onSubmitted(String text) {
    _tryAdd(text);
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
                  key: ValueKey<String>('event-category-chip-$value'),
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
          key: const ValueKey<String>('event-categories-field'),
          controller: _controller,
          focusNode: _focusNode,
          decoration: InputDecoration(hintText: widget.hintText),
          textInputAction: TextInputAction.done,
          onChanged: _onTextChanged,
          onSubmitted: _onSubmitted,
        ),
      ],
    );
  }
}
