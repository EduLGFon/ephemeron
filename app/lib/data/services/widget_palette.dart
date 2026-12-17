// App-aware palette resolver for home-screen widgets. Pure Dart (dart:ui
// PlatformDispatcher allowed; no Flutter widgets) so both the foreground
// binder and the headless push path can share one definition.
import 'dart:math' as math;
import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design/calendar_palette.dart' show tryParseCssArgb;
import 'widget_surface_theme.dart';

/// Shared palette fields as ARGB integers.
class WidgetPalette {
  const WidgetPalette({
    required this.bg,
    required this.surfaceAlt,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.isDark,
  });

  final int bg;
  final int surfaceAlt;
  final int onSurface;
  final int onSurfaceVariant;
  final int outline;
  final int accent;
  final int onAccent;
  final int accentSoft;
  final bool isDark;

  static String argbHex(int argb) =>
      '#${argb.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  Map<String, String> get extra => <String, String>{
    'bg': argbHex(bg),
    'surface_alt': argbHex(surfaceAlt),
    'on_surface': argbHex(onSurface),
    'on_surface_variant': argbHex(onSurfaceVariant),
    'outline': argbHex(outline),
    'accent': argbHex(accent),
    'on_accent': argbHex(onAccent),
    'accent_soft': argbHex(accentSoft),
    'is_dark': isDark ? '1' : '0',
  };

  static WidgetPalette resolve({
    required WidgetSurfaceTheme theme,
    String? brightness,
    String? primaryHex,
    String? backgroundHex,
    bool systemDark = false,
  }) {
    final b = (brightness == null || brightness.isEmpty) ? 'light' : brightness;
    final resolvedDark =
        b == 'dark' || b == 'amoled' || (b == 'system' && systemDark);

    final accent = tryParseCssArgb(primaryHex) ?? 0xFFC2410C;

    int bg;
    bool isDark;
    int baseBg;
    switch (theme) {
      case WidgetSurfaceTheme.app:
        isDark = resolvedDark;
        if (b == 'amoled') {
          bg = 0xFF000000;
        } else {
          final custom = tryParseCssArgb(backgroundHex);
          if (custom != null) {
            bg = custom;
          } else {
            bg = isDark ? 0xFF111110 : 0xFFFAF9F7;
          }
        }
        baseBg = bg;
        break;
      case WidgetSurfaceTheme.light:
        isDark = false;
        bg = 0xFFFAF9F7;
        baseBg = 0xFFFAF9F7;
        break;
      case WidgetSurfaceTheme.dark:
        isDark = true;
        bg = 0xFF111110;
        baseBg = 0xFF111110;
        break;
      case WidgetSurfaceTheme.transparent:
        isDark = resolvedDark;
        bg = 0x00000000;
        baseBg = isDark ? 0xFF111110 : 0xFFFAF9F7;
        break;
    }

    final warmLight = 0xFF1B1917;
    final warmDark = 0xFFF3F0EC;
    final warm = isDark ? warmDark : warmLight;
    // Transparent surfaces have no opaque bg; derive text contrast from the
    // opaque fallback so light backdrops keep dark text (native behaviour).
    final contrastBg = theme == WidgetSurfaceTheme.transparent ? baseBg : bg;
    final onSurface = _contrast(warm, contrastBg) >= 4.5
        ? warm
        : (_contrast(0xFFFFFFFF, contrastBg) >=
                  _contrast(0xFF000000, contrastBg)
              ? 0xFFFFFFFF
              : 0xFF000000);

    final variantWarm = isDark ? 0xFFB9B2A9 : 0xFF5C554E;
    final onSurfaceVariant = _contrast(variantWarm, contrastBg) >= 4.5
        ? variantWarm
        : onSurface;

    final onAccent =
        _contrast(0xFFFFFFFF, accent) >= _contrast(0xFF000000, accent)
        ? 0xFFFFFFFF
        : 0xFF000000;

    int outline;
    int surfaceAlt;
    final transparent = theme == WidgetSurfaceTheme.transparent;
    if (transparent) {
      outline = (onSurface & 0x00FFFFFF) | 0x3D000000;
      surfaceAlt = isDark ? 0xCC111110 : 0xCCFAF9F7;
    } else {
      outline = (_mix(baseBg, onSurface, 0.16) & 0x00FFFFFF) | 0xFF000000;
      surfaceAlt =
          (_mix(baseBg, onSurface, isDark ? 0.07 : 0.05) & 0x00FFFFFF) |
          0xFF000000;
    }

    final accentSoft = (accent & 0x00FFFFFF) | 0x26000000;

    return WidgetPalette(
      bg: bg,
      surfaceAlt: surfaceAlt,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      accent: accent,
      onAccent: onAccent,
      accentSoft: accentSoft,
      isDark: isDark,
    );
  }

  static Future<WidgetPalette> load(
    WidgetSurfaceTheme theme, [
    SharedPreferences? prefs,
  ]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final brightness = p.getString('settings.brightness');
    final primaryHex = p.getString('settings.primaryColor');
    final backgroundHex = p.getString('settings.backgroundColor');
    bool systemDark = false;
    try {
      systemDark =
          PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    } catch (_) {}
    return WidgetPalette.resolve(
      theme: theme,
      brightness: brightness ?? 'light',
      primaryHex: primaryHex,
      backgroundHex: backgroundHex,
      systemDark: systemDark,
    );
  }
}

String argbHex(int argb) => WidgetPalette.argbHex(argb);

int _mix(int a, int b, double t) {
  final ar = (a >> 16) & 0xFF;
  final ag = (a >> 8) & 0xFF;
  final ab = a & 0xFF;
  final br = (b >> 16) & 0xFF;
  final bg_ = (b >> 8) & 0xFF;
  final bb = b & 0xFF;
  final r = (ar + (br - ar) * t).round().clamp(0, 255);
  final g = (ag + (bg_ - ag) * t).round().clamp(0, 255);
  final bbv = (ab + (bb - ab) * t).round().clamp(0, 255);
  return (r << 16) | (g << 8) | bbv;
}

double _contrast(int fg, int bg) {
  final l1 = _luminance(fg);
  final l2 = _luminance(bg);
  final lighter = l1 > l2 ? l1 : l2;
  final darker = l1 > l2 ? l2 : l1;
  return (lighter + 0.05) / (darker + 0.05);
}

double _luminance(int argb) {
  final a = (argb >> 24) & 0xFF;
  if (a == 0) return 0.0;
  final r = _channel((argb >> 16) & 0xFF);
  final g = _channel((argb >> 8) & 0xFF);
  final b = _channel(argb & 0xFF);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _channel(int c) {
  final v = c / 255.0;
  return v <= 0.03928
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}
