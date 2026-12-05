// Weekday bitmask selector for quick-add habits.
// Labels come from DeviceDateFormat (device locale), never hard-coded.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:material_ui/material_ui.dart';

/// Seven circular toggles, Monday first.
///
/// [value] is a bitmask with Monday = bit 0 through Sunday = bit 6.
/// Tapping a day toggles its bit and reports the new mask via [onChanged].
class WeekdayMaskRow extends StatelessWidget {
  const WeekdayMaskRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticsLabel,
  });

  /// Bitmask Mon = bit0 .. Sun = bit6.
  final int value;

  final ValueChanged<int> onChanged;

  /// Optional localized label for the row's semantics wrapper.
  final String? semanticsLabel;

  // A known Monday; weekdays repeat weekly so any fixed week works.
  static DateTime _day(int index) => DateTime(2024, 1, 1 + index);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final row = Row(
      children: <Widget>[
        for (var i = 0; i < 7; i++)
          Expanded(
            child: _DayToggle(
              index: i,
              shortLabel: DeviceDateFormat.weekday(context, _day(i)),
              fullLabel: DeviceDateFormat.weekdayFull(context, _day(i)),
              selected: (value & (1 << i)) != 0,
              scheme: scheme,
              textTheme: textTheme,
              onTap: () => onChanged(value ^ (1 << i)),
            ),
          ),
      ],
    );
    if (semanticsLabel == null) return row;
    return Semantics(label: semanticsLabel, child: row);
  }
}

class _DayToggle extends StatelessWidget {
  const _DayToggle({
    required this.index,
    required this.shortLabel,
    required this.fullLabel,
    required this.selected,
    required this.scheme,
    required this.textTheme,
    required this.onTap,
  });

  final int index;
  final String shortLabel;
  final String fullLabel;
  final bool selected;
  final ColorScheme scheme;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: fullLabel,
      child: InkWell(
        key: ValueKey<int>(index),
        onTap: onTap,
        borderRadius: BorderRadius.circular(DsRadius.pill),
        child: Container(
          constraints: const BoxConstraints(minHeight: DsSpace.x48),
          alignment: Alignment.center,
          child: Container(
            width: DsSpace.x32,
            height: DsSpace.x32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? scheme.primaryContainer : Colors.transparent,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: Text(
              shortLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (textTheme.labelSmall ?? const TextStyle()).copyWith(
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
