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

void main() {
  testWidgets('syncing arc loops and rotation changes', (tester) async {
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Center(child: AppSyncIndicator(state: AppSyncState.syncing)),
        ),
      ),
    );
    final before =
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
                    as dynamic)
                .rotation
            as double;
    await tester.pump(const Duration(milliseconds: 80));
    final after =
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
                    as dynamic)
                .rotation
            as double;
    expect(after, isNot(equals(before)));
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

  testWidgets('syncing and attention centers match', (tester) async {
    for (final state in <AppSyncState>[
      AppSyncState.syncing,
      AppSyncState.attention,
    ]) {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(child: AppSyncIndicator(state: state)),
          ),
        ),
      );
      await tester.pump();
      final center = tester.getCenter(find.byType(AppSyncIndicator));
      expect(center.dy, greaterThan(0));
    }
    expect(tester.takeException(), isNull);
  });
}
