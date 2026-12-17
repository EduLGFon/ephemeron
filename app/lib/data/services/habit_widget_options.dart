// Global options for the habits home-screen widgets. Persisted in
// SharedPreferences so every habit widget shares one theme and the
// completion window offered by the settings UI.
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_surface_theme.dart';

/// Completion-rate windows offered by the widget configuration UI.
const List<int> habitCompletionWindowOptions = <int>[7, 30];

class HabitWidgetOptions {
  const HabitWidgetOptions({
    this.theme = WidgetSurfaceTheme.light,
    this.completionWindowDays = 7,
  });

  static const String themeKey = 'habit_widget_theme';
  static const String completionWindowKey = 'habit_widget_completion_window';

  final WidgetSurfaceTheme theme;
  final int completionWindowDays;

  HabitWidgetOptions copyWith({
    WidgetSurfaceTheme? theme,
    int? completionWindowDays,
  }) {
    return HabitWidgetOptions(
      theme: theme ?? this.theme,
      completionWindowDays: sanitizeWindow(
        completionWindowDays ?? this.completionWindowDays,
      ),
    );
  }

  static int sanitizeWindow(int value) =>
      habitCompletionWindowOptions.contains(value) ? value : 7;

  static Future<HabitWidgetOptions> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    return HabitWidgetOptions(
      theme: WidgetSurfaceTheme.parse(p.getString(themeKey)),
      completionWindowDays: sanitizeWindow(p.getInt(completionWindowKey) ?? 7),
    );
  }

  Future<void> save([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(themeKey, theme.key);
    await p.setInt(completionWindowKey, sanitizeWindow(completionWindowDays));
  }
}
