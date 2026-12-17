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
}
