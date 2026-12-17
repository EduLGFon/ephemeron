// Global options for the month calendar home-screen widget.
// Persisted in SharedPreferences so the native provider, the foreground
// binder, and restarts share one theme and anchor month. One global config is
// used (not per widget instance) because appWidgetId is not reliably
// available on the Dart side; documented limitation, same as the week widget.
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_surface_theme.dart';

const List<String> _monthNames = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

class MonthWidgetOptions {
  const MonthWidgetOptions({
    this.theme = WidgetSurfaceTheme.light,
    this.anchorMonthKey,
  });

  static const String themeKey = 'month_widget_theme';
  static const String anchorKey = 'month_widget_anchor';

  final WidgetSurfaceTheme theme;

  /// Shown month as yyyy-MM, or null for the current month.
  final String? anchorMonthKey;

  MonthWidgetOptions copyWith({
    WidgetSurfaceTheme? theme,
    String? Function()? anchorMonthKey,
  }) {
    return MonthWidgetOptions(
      theme: theme ?? this.theme,
      anchorMonthKey: anchorMonthKey == null
          ? this.anchorMonthKey
          : anchorMonthKey(),
    );
  }

  /// yyyy-MM for a date (local calendar month).
  static String monthKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}';

  /// Strict yyyy-MM parse; returns the first day of the month or null.
  static DateTime? tryParseMonthKey(String raw) {
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final year = int.parse(m.group(1)!);
    final month = int.parse(m.group(2)!);
    if (year < 1 || month < 1 || month > 12) return null;
    return DateTime(year, month);
  }

  /// First day of the month [direction] months away from [month].
  static DateTime shiftMonth(DateTime month, int direction) =>
      DateTime(month.year, month.month + direction);

  /// English title such as "December 2026".
  static String title(DateTime month) =>
      '${_monthNames[month.month - 1]} ${month.year.toString().padLeft(4, '0')}';

  static Future<MonthWidgetOptions> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final anchor = p.getString(anchorKey);
    return MonthWidgetOptions(
      theme: WidgetSurfaceTheme.parse(p.getString(themeKey)),
      anchorMonthKey: (anchor == null || anchor.isEmpty) ? null : anchor,
    );
  }

  Future<void> save([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(themeKey, theme.key);
    if (anchorMonthKey == null || anchorMonthKey!.isEmpty) {
      await p.remove(anchorKey);
    } else {
      await p.setString(anchorKey, anchorMonthKey!);
    }
  }
}

/// What a `month/...` widget action asks the app to do.
enum MonthWidgetNav { today, prev, next, day }

class MonthWidgetTap {
  const MonthWidgetTap(this.nav, this.day);
  final MonthWidgetNav nav;

  /// Set only for [MonthWidgetNav.day].
  final DateTime? day;
}

DateTime? _tryParseDay(String raw) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final year = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  final day = int.parse(m.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt;
}

/// Parses the action suffix stored by MainActivity (the part after
/// `ephemeron://widget/`). Returns null for unrelated actions.
MonthWidgetTap? parseMonthWidgetAction(String? action) {
  if (action == null || action.isEmpty) return null;
  if (action == 'month' || action == 'month/today') {
    return const MonthWidgetTap(MonthWidgetNav.today, null);
  }
  if (action == 'month/prev') {
    return const MonthWidgetTap(MonthWidgetNav.prev, null);
  }
  if (action == 'month/next') {
    return const MonthWidgetTap(MonthWidgetNav.next, null);
  }
  const prefix = 'month/day/';
  if (action.startsWith(prefix)) {
    final day = _tryParseDay(action.substring(prefix.length));
    if (day != null) return MonthWidgetTap(MonthWidgetNav.day, day);
  }
  return null;
}
