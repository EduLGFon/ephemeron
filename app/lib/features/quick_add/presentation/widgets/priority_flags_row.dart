// Priority flag selector for quick-add. Stored priority 0..4.
// Colours and labels come from the shared design-layer mapping in
// core/design/components/app_wheel.dart; this row only lays out buttons.
import 'package:ephemeron/core/design/components/app_wheel.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:material_ui/material_ui.dart';

/// Horizontal row of priority flag buttons.
///
/// [value] is the stored priority (0 none .. 4 max). Renders the four
/// coloured flags (Max, High, Medium, Low) plus a None option that clears
/// back to 0. Tapping a flag reports the stored priority via [onChanged]
/// (0..4).
class PriorityFlagsRow extends StatelessWidget {
  const PriorityFlagsRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticsLabel,
  });

  /// Stored priority 0..4.
  final int value;

  final ValueChanged<int> onChanged;

  /// Optional localized label for the row's semantics wrapper.
  final String? semanticsLabel;

  static const List<int> _order = <int>[4, 3, 2, 1, 0];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < _order.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: DsSpace.x4),
          _FlagButton(
            stored: _order[i],
            selected: value == _order[i],
            onChanged: onChanged,
            scheme: scheme,
          ),
        ],
      ],
    );
    if (semanticsLabel == null) return row;
    return Semantics(label: semanticsLabel, child: row);
  }
}

class _FlagButton extends StatelessWidget {
  const _FlagButton({
    required this.stored,
    required this.selected,
    required this.onChanged,
    required this.scheme,
  });

  final int stored;
  final bool selected;
  final ValueChanged<int> onChanged;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final flag = priorityFlag(stored.clamp(0, 4));
    final style = priorityFlagStyle(flag);
    final label = stored == 0
        ? style.label
        : (priorityFlagLabel(flag) ?? style.label);
    return Semantics(
      button: true,
      selected: selected,
      label: stored == 0 ? style.label : label,
      child: InkWell(
        key: ValueKey<int>(stored),
        onTap: () => onChanged(stored),
        borderRadius: BorderRadius.circular(DsRadius.pill),
        child: Container(
          constraints: const BoxConstraints(
            minWidth: DsSpace.x48,
            minHeight: DsSpace.x48,
          ),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? scheme.primaryContainer : Colors.transparent,
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Center(child: AppPriorityFlag(flag: flag)),
        ),
      ),
    );
  }
}
