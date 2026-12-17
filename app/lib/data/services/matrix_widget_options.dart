// Global options for the matrix home-screen widgets (Matrix and Matrix
// counts share one theme/mode). Persisted in SharedPreferences so the native
// provider and the foreground binder agree across restarts.
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/tasks/eisenhower.dart';
import 'widget_surface_theme.dart';

class MatrixWidgetOptions {
  const MatrixWidgetOptions({
    this.theme = WidgetSurfaceTheme.light,
    this.mode = MatrixMode.priority,
  });

  static const String themeKey = 'matrix_widget_theme';
  static const String modeKey = 'matrix_widget_mode';

  final WidgetSurfaceTheme theme;
  final MatrixMode mode;

  MatrixWidgetOptions copyWith({WidgetSurfaceTheme? theme, MatrixMode? mode}) {
    return MatrixWidgetOptions(
      theme: theme ?? this.theme,
      mode: mode ?? this.mode,
    );
  }

  /// Missing/empty stored value means the widget's default priority mode;
  /// unknown non-empty values fall back to [matrixModeFromName]'s default.
  static MatrixMode parseMode(String? raw) {
    if (raw == null || raw.isEmpty) return MatrixMode.priority;
    return matrixModeFromName(raw);
  }

  static Future<MatrixWidgetOptions> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    return MatrixWidgetOptions(
      theme: WidgetSurfaceTheme.parse(p.getString(themeKey)),
      mode: parseMode(p.getString(modeKey)),
    );
  }

  Future<void> save([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(themeKey, theme.key);
    await p.setString(modeKey, mode.name);
  }
}
