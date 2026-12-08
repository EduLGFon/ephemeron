// Habit parity helpers shared by the compact and maximized FAB panes.
//
// The legacy habit editor remains the oracle: section creation prompts with a
// plain name dialog and selects the newly created section; amount entry accepts
// any decimal, not just the wheel presets.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Stable key for the new-section affordance inside the section picker.
const Key kHabitNewSectionKey = ValueKey<String>('habit-new-section');

/// Stable key for the free-form amount field beside the amount wheel.
const Key kHabitFreeAmountKey = ValueKey<String>('habit-free-amount');

/// Prompts for a section name, matching the legacy habit editor dialog.
Future<String?> askHabitSectionName(BuildContext context) {
  // Not disposed: disposal races the dialog pop rebuild of the text field.
  final controller = TextEditingController();
  final l10n = AppLocalizations.of(context);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('New section'),
      content: TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: l10n.fabSection,
          hintText: 'Name',
        ),
        autofocus: true,
        textInputAction: TextInputAction.done,
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(
            MaterialLocalizations.of(dialogContext).cancelButtonLabel,
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(controller.text),
          child: const Text('Add'),
        ),
      ],
    ),
  );
}

/// New-section chip shown inside the section wheel overlay. The callback
/// receives the overlay's context so it can close the wheel before prompting.
Widget habitNewSectionChip({
  required void Function(BuildContext overlayContext) onPressed,
}) => Builder(
  builder: (overlayContext) => Semantics(
    button: true,
    label: 'New section',
    child: ActionChip(
      key: kHabitNewSectionKey,
      label: const Text(
        'New section',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onPressed: () => onPressed(overlayContext),
    ),
  ),
);

/// Decimal amount dialog used by the amount wheel alternative and the
/// maximized amount setting. Empty input clears the amount.
Future<double?> askHabitFreeAmount(
  BuildContext context, {
  required double? initial,
}) {
  final controller = TextEditingController(
    text: initial == null ? '' : '$initial',
  );
  final l10n = AppLocalizations.of(context);
  return showDialog<double>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.fabAmount),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: l10n.fabAmount),
        onSubmitted: (_) =>
            Navigator.of(dialogContext)
                .pop(double.tryParse(controller.text.trim())),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(
            MaterialLocalizations.of(dialogContext).cancelButtonLabel,
          ),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(dialogContext)
                  .pop(double.tryParse(controller.text.trim())),
          child: Text(MaterialLocalizations.of(dialogContext).okButtonLabel),
        ),
      ],
    ),
  );
}

/// Inline amount field beside the compact amount wheel. Writes arbitrary
/// numeric values, including decimals outside the wheel's integer entries.
class HabitFreeAmountField extends StatefulWidget {
  const HabitFreeAmountField({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final double? value;
  final ValueChanged<double?> onChanged;

  @override
  State<HabitFreeAmountField> createState() => _HabitFreeAmountFieldState();
}

class _HabitFreeAmountFieldState extends State<HabitFreeAmountField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.value == null ? '' : '${widget.value}',
    );
    _focus = FocusNode();
  }

  @override
  void didUpdateWidget(HabitFreeAmountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && oldWidget.value != widget.value) {
      _controller.text = widget.value == null ? '' : '${widget.value}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: kHabitFreeAmountKey,
      controller: _controller,
      focusNode: _focus,
      maxLines: 1,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textAlign: TextAlign.end,
      decoration: InputDecoration(
        isDense: true,
        hintText: '0',
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DsSpace.x4,
          vertical: DsSpace.x4,
        ),
      ),
      onChanged: (text) {
        final trimmed = text.trim();
        widget.onChanged(trimmed.isEmpty ? null : double.tryParse(trimmed));
      },
    );
  }
}

/// Creates a section from the picker prompt and selects it in the draft.
Future<void> createAndSelectHabitSection(
  WidgetRef ref, {
  required String name,
  required void Function(String id) onSelected,
}) async {
  final id = await ref.read(habitRepositoryProvider).createSection(name.trim());
  onSelected(id);
}
