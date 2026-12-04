// Shared Google Calendar colour palette as ARGB integers. Pure Dart so
// presentation and application layers can both consume one source of truth
// without importing Flutter widgets into the data/application layers.
//
// Stored occurrence colours are either a palette id ('1'-'11') or a CSS hex
// ('#039be5') copied from the calendar's Google backgroundColor.
const Map<String, int> googleCalendarArgb = <String, int>{
  '1': 0xFF7986CB,
  '2': 0xFF33B679,
  '3': 0xFF8E24AA,
  '4': 0xFFE67C73,
  '5': 0xFFF6BF26,
  '6': 0xFF3F51B5,
  '7': 0xFF039BE5,
  '8': 0xFF0B8043,
  '9': 0xFFD50000,
  '10': 0xFF303F9F,
  '11': 0xFF616161,
};

/// Parses '#rrggbb' or '#aarrggbb', with or without '#'. Returns null when
/// the value is not a valid hex colour.
int? tryParseCssArgb(String? raw) {
  if (raw == null) return null;
  var hex = raw.trim();
  if (hex.startsWith('#')) hex = hex.substring(1);
  if (hex.length != 6 && hex.length != 8) return null;
  for (var i = 0; i < hex.length; i++) {
    final c = hex.codeUnitAt(i);
    final ok =
        (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102);
    if (!ok) return null;
  }
  final v = int.parse(hex, radix: 16);
  return hex.length == 6 ? (0xFF000000 | v) : v;
}

/// Resolves a stored palette id or CSS hex to ARGB. Returns null for an empty
/// or unknown value; callers own their fallback colour.
int? googleCalendarColorArgb(String? id) {
  if (id == null || id.isEmpty) return null;
  final palette = googleCalendarArgb[id];
  if (palette != null) return palette;
  return tryParseCssArgb(id);
}
