// Background treatment shared by the phase 1 home-screen widgets.
// Native providers read the stored key and map it to colours; keeping the
// vocabulary in one place stops each widget family inventing its own.
enum WidgetSurfaceTheme {
  light,
  dark,
  transparent;

  /// Parses a stored theme key. Unknown or missing values fall back to light.
  static WidgetSurfaceTheme parse(String? raw) {
    switch (raw) {
      case 'dark':
        return WidgetSurfaceTheme.dark;
      case 'transparent':
        return WidgetSurfaceTheme.transparent;
      case 'light':
        return WidgetSurfaceTheme.light;
      default:
        return WidgetSurfaceTheme.light;
    }
  }

  String get key => name;
}
