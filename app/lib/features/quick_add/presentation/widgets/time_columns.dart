import 'package:material_ui/material_ui.dart';

import 'wheel_items.dart';

/// Time wheels take half the width of a regular column so the hour and minute
/// stay adjacent and the freed space fits another column.
const int _timeWheelFlex = 2;

/// Fixed hour/minute labels. Building these once keeps a parent state tick
/// from reallocating the same 24 + 60 entries on every rebuild.
final List<WheelEntry> _hourEntries = List<WheelEntry>.unmodifiable(
  List<WheelEntry>.generate(
    24,
    (h) => WheelEntry(label: h.toString().padLeft(2, '0'), value: h),
  ),
);
final List<WheelEntry> _minuteEntries = List<WheelEntry>.unmodifiable(
  List<WheelEntry>.generate(
    60,
    (m) => WheelEntry(label: m.toString().padLeft(2, '0'), value: m),
  ),
);

/// Two wheel columns for an exact hour and minute selection.
///
/// The hour and minute columns are independent, loop infinitely and report a
/// new minute-of-day value. [label] is shown above the hour column; the minute
/// column keeps an empty label so the pair reads as one control. Both columns
/// use a narrower flex than [kWheelDefaultFlex] to keep the digits together.
List<WheelColumnSpec> timeWheelColumns({
  required String label,
  required int minuteOfDay,
  required ValueChanged<int> onChanged,
}) {
  final safe = minuteOfDay.clamp(0, 24 * 60 - 1);
  final hour = safe ~/ 60;
  final minute = safe % 60;
  return <WheelColumnSpec>[
    WheelColumnSpec(
      label: label,
      entries: _hourEntries,
      selectedIndex: hour,
      loop: true,
      flex: _timeWheelFlex,
      onSelected: (i) => onChanged(i * 60 + minute),
    ),
    WheelColumnSpec(
      label: '',
      entries: _minuteEntries,
      selectedIndex: minute,
      loop: true,
      flex: _timeWheelFlex,
      onSelected: (i) => onChanged(hour * 60 + i),
    ),
  ];
}
