import 'package:material_ui/material_ui.dart';

class AutoGrowTextField extends StatefulWidget {
  const AutoGrowTextField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText,
    this.minLines = 1,
    required this.maxLines,
    this.onChanged,
    this.textInputAction,
    this.keyboardType,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hintText;
  final int minLines;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;

  @override
  State<AutoGrowTextField> createState() => _AutoGrowTextFieldState();
}

class _AutoGrowTextFieldState extends State<AutoGrowTextField> {
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      textInputAction: widget.textInputAction,
      keyboardType: widget.keyboardType,
      onChanged: widget.onChanged,
      decoration: InputDecoration(hintText: widget.hintText),
    );
  }
}
