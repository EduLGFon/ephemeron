// Background treatment shared by the phase 1 home-screen widgets.
// Native providers read the stored key and map it to colours; keeping the
// vocabulary in one place stops each widget family inventing its own.
enum WidgetSurfaceTheme {
  app,
  light,
  dark,
  transparent;

  /// Parses a stored theme key. Unknown or missing values fall back to app
  /// (Match app).
  static WidgetSurfaceTheme parse(String? raw) {
    switch (raw) {
      case 'light':
        return WidgetSurfaceTheme.light;
      case 'dark':
        return WidgetSurfaceTheme.dark;
      case 'transparent':
        return WidgetSurfaceTheme.transparent;
      case 'app':
      default:
        return WidgetSurfaceTheme.app;
    }
  }

  String get key => name;
}
