import 'package:material_ui/material_ui.dart';

import 'priority_flags_row.dart';

Future<int?> showTimeInput(
  BuildContext context, {
  required int minuteOfDay,
  required String title,
}) {
  return showDialog<int>(
    context: context,
    builder: (context) =>
        _TimeInputDialog(initialMinute: minuteOfDay, title: title),
  );
}

class _TimeInputDialog extends StatefulWidget {
  const _TimeInputDialog({required this.initialMinute, required this.title});

  final int initialMinute;
  final String title;

  @override
  State<_TimeInputDialog> createState() => _TimeInputDialogState();
}

class _TimeInputDialogState extends State<_TimeInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text:
          '${(widget.initialMinute ~/ 60).toString().padLeft(2, '0')}:${(widget.initialMinute % 60).toString().padLeft(2, '0')}',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      Navigator.of(context).pop(-1);
      return;
    }
    final parts = raw.split(':');
    if (parts.length != 2) return;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return;
    }
    Navigator.of(context).pop(hour * 60 + minute);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.datetime,
        decoration: const InputDecoration(hintText: 'HH:mm'),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}

Future<int?> showNumberInput(
  BuildContext context, {
  required int value,
  required String title,
  int? min,
  int? max,
}) {
  return showDialog<int>(
    context: context,
    builder: (context) =>
        _NumberInputDialog(value: value, title: title, min: min, max: max),
  );
}

class _NumberInputDialog extends StatefulWidget {
  const _NumberInputDialog({
    required this.value,
    required this.title,
    this.min,
    this.max,
  });

  final int value;
  final String title;
  final int? min;
  final int? max;

  @override
  State<_NumberInputDialog> createState() => _NumberInputDialogState();
}

class _NumberInputDialogState extends State<_NumberInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.value}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null) return;
    if (widget.min != null && parsed < widget.min!) return;
    if (widget.max != null && parsed > widget.max!) return;
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}

Future<DateTime?> showDateInput(
  BuildContext context, {
  required DateTime initial,
  DateTime? firstDate,
  DateTime? lastDate,
}) {
  final now = DateTime.now();
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: firstDate ?? DateTime(now.year - 5),
    lastDate: lastDate ?? DateTime(now.year + 50),
  );
}

Future<int?> showPriorityInput(
  BuildContext context, {
  required int value,
  required String title,
}) {
  var selected = value;
  return showDialog<int>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: PriorityFlagsRow(
          value: selected,
          onChanged: (v) => setState(() => selected = v),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(selected),
            child: Text(MaterialLocalizations.of(context).okButtonLabel),
          ),
        ],
      ),
    ),
  );
}

/// Returns a canonical RRULE string. A null result means dismissed; an empty
/// string means no repeat.
Future<String?> showRepeatInput(
  BuildContext context, {
  required String? rrule,
  required String title,
  required Map<String, String> options,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: <Widget>[
        for (final entry in options.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(entry.value),
            child: Row(
              children: <Widget>[
                Icon(
                  entry.value == (rrule ?? '')
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(entry.key)),
              ],
            ),
          ),
      ],
    ),
  );
}

Future<T?> showOptionsInput<T>(
  BuildContext context, {
  required String title,
  required Map<String, T> options,
  T? selected,
}) {
  return showDialog<T>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: <Widget>[
        for (final entry in options.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(entry.value),
            child: Row(
              children: <Widget>[
                Icon(
                  entry.value == selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(entry.key)),
              ],
            ),
          ),
      ],
    ),
  );
}
