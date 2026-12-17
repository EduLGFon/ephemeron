import 'package:ephemeron/data/services/widget_palette.dart';
import 'package:ephemeron/data/services/widget_surface_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('WidgetPalette argbHex uppercase', () {
    expect(WidgetPalette.argbHex(0xFFC2410C), '#FFC2410C');
    expect(argbHex(0x00000000), '#00000000');
  });

  test('WidgetPalette.resolve app defaults', () {
    final p = WidgetPalette.resolve(theme: WidgetSurfaceTheme.app);
    expect(p.isDark, isFalse);
    expect(p.extra.keys.toSet(), {
      'bg',
      'surface_alt',
      'on_surface',
      'on_surface_variant',
      'outline',
      'accent',
      'on_accent',
      'accent_soft',
      'is_dark',
    });
    expect(p.extra['is_dark'], '0');
  });

  test('WidgetPalette.load reads prefs', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.brightness': 'dark',
      'settings.primaryColor': '#FF0000FF',
    });
    final p = await WidgetPalette.load(WidgetSurfaceTheme.app);
    expect(p.isDark, isTrue);
    expect(p.accent, 0xFF0000FF);
  });
  test('WidgetPalette.resolve dark app', () {
    final p = WidgetPalette.resolve(
      theme: WidgetSurfaceTheme.app,
      brightness: 'dark',
    );
    expect(p.isDark, isTrue);
    expect(p.bg, 0xFF111110);
    expect(p.onSurface, 0xFFF3F0EC);
  });

  test('WidgetPalette.resolve amoled app', () {
    final p = WidgetPalette.resolve(
      theme: WidgetSurfaceTheme.app,
      brightness: 'amoled',
    );
    expect(p.isDark, isTrue);
    expect(p.bg, 0xFF000000);
    expect(p.onSurface, 0xFFF3F0EC);
  });

  test('WidgetPalette.resolve transparent light', () {
    final p = WidgetPalette.resolve(
      theme: WidgetSurfaceTheme.transparent,
      brightness: 'light',
    );
    expect(p.isDark, isFalse);
    expect(p.bg, 0x00000000);
    expect(p.onSurface, 0xFF1B1917);
    expect(p.onSurfaceVariant, 0xFF5C554E);
    expect(p.surfaceAlt, 0xCCFAF9F7);
  });

  test('WidgetPalette.resolve transparent dark', () {
    final p = WidgetPalette.resolve(
      theme: WidgetSurfaceTheme.transparent,
      brightness: 'dark',
    );
    expect(p.isDark, isTrue);
    expect(p.bg, 0x00000000);
    expect(p.onSurface, 0xFFF3F0EC);
    expect(p.onSurfaceVariant, 0xFFB9B2A9);
    expect(p.surfaceAlt, 0xCC111110);
  });

  test('WidgetPalette.resolve custom background', () {
    final p = WidgetPalette.resolve(
      theme: WidgetSurfaceTheme.app,
      backgroundHex: '#FF102030',
    );
    expect(p.bg, 0xFF102030);
    expect(p.surfaceAlt, 0xFF1C2B3A);
    expect(p.outline, 0xFF364451);
    expect(p.onSurface, 0xFFFFFFFF);
  });
}
