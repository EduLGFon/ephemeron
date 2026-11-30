import 'package:ephemeron/core/design/components/sync_indicator.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

Widget _app(Widget home, {bool disableAnimations = false}) {
  return AppLayoutScope(
    layout: AppLayout.compact,
    child: MaterialApp(
      theme: _theme(),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(disableAnimations: disableAnimations),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: home,
    ),
  );
}

double _rotationAt(WidgetTester tester, int index) {
  final finder = find.descendant(
    of: find.byType(AppSyncIndicator),
    matching: find.byType(CustomPaint),
  );
  return (tester.widget<CustomPaint>(finder.at(index)).painter as dynamic)
          .rotation
      as double;
}

void main() {
  testWidgets('syncing arc keeps looping past one period', (tester) async {
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Center(child: AppSyncIndicator(state: AppSyncState.syncing)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final first = _rotationAt(tester, 0);
    // Past DsMotion.slow (240ms). A one-shot TweenAnimationBuilder would be
    // frozen by now, while a repeating controller must still change value.
    await tester.pump(const Duration(milliseconds: 250));
    final second = _rotationAt(tester, 0);
    expect(second, isNot(equals(first)));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion does not tick perpetually', (tester) async {
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Center(child: AppSyncIndicator(state: AppSyncState.syncing)),
        ),
        disableAnimations: true,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every state shares the same centered icon slot', (tester) async {
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Stack(
            children: <Widget>[
              Positioned.fill(
                child: Center(
                  child: AppSyncIndicator(
                    key: Key('syncing'),
                    state: AppSyncState.syncing,
                  ),
                ),
              ),
              Positioned.fill(
                child: Center(
                  child: AppSyncIndicator(
                    key: Key('attention'),
                    state: AppSyncState.attention,
                  ),
                ),
              ),
              Positioned.fill(
                child: Center(
                  child: AppSyncIndicator(
                    key: Key('offline'),
                    state: AppSyncState.offline,
                  ),
                ),
              ),
              Positioned.fill(
                child: Center(
                  child: AppSyncIndicator(
                    key: Key('synced'),
                    state: AppSyncState.synced,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final syncing = tester.getCenter(find.byKey(const Key('syncing')));
    for (final key in <String>['attention', 'offline', 'synced']) {
      expect(tester.getCenter(find.byKey(Key(key))), equals(syncing));
    }
    expect(tester.takeException(), isNull);
  });
}
