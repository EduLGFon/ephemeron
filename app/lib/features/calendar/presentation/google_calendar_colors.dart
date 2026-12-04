// Google Calendar colorId -> Color wrapper over the shared pure-Dart palette
// in core/design/calendar_palette.dart, used by the editor and timeline views.
//
// Stored occurrence colors are either a palette id ('1'-'11') or a CSS hex
// ('#039be5') copied from the calendar's Google backgroundColor. Helpers
// below parse both and derive a stable per-calendar fallback so distinct
// calendars never collapse to one color.
import 'package:material_ui/material_ui.dart';

import '../../../core/design/calendar_palette.dart';

final Map<String, Color> googleCalendarColors = <String, Color>{
  for (final entry in googleCalendarArgb.entries) entry.key: Color(entry.value),
};

/// Parses '#rrggbb', '#aarrggbb', with or without '#'. Returns null when
/// the value is not a valid hex color.
Color? tryParseCssHex(String? raw) {
  final argb = tryParseCssArgb(raw);
  return argb == null ? null : Color(argb);
}

/// Resolves a stored color (palette id or CSS hex) to a [Color].
Color googleCalendarColor(String id, {Color fallback = Colors.blue}) {
  final argb = googleCalendarColorArgb(id);
  return argb == null ? fallback : Color(argb);
}

/// Stable palette id ('1'-'11') derived from an arbitrary seed such as a
/// calendar or task-list id. Uses djb2 so it is stable across runs
/// (Dart's String.hashCode is not guaranteed stable).
String stablePaletteIdFor(String seed) {
  var hash = 5381;
  for (var i = 0; i < seed.length; i++) {
    hash = ((hash << 5) + hash + seed.codeUnitAt(i)) & 0xFFFFFFFF;
  }
  return '${(hash % 11) + 1}';
}

/// Effective stored color for an event occurrence: per-event override wins,
/// then the parent calendar color (hex or palette id), then a stable
/// per-calendar fallback so calendars without a synced color still differ.
String effectiveEventColor({
  required String? eventColorId,
  required String? calendarColor,
  required String calendarId,
}) {
  if (eventColorId != null && eventColorId.isNotEmpty) return eventColorId;
  if (calendarColor != null && calendarColor.isNotEmpty) return calendarColor;
  return stablePaletteIdFor('cal:$calendarId');
}

/// Effective stored color for a task occurrence: parent list color wins,
/// then a stable per-list fallback.
String effectiveTaskColor({required String? listColor, required String seed}) {
  if (listColor != null && listColor.isNotEmpty) return listColor;
  return stablePaletteIdFor('list:$seed');
}
