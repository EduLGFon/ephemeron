import 'dart:async';

import 'package:drift/native.dart';
import 'package:ephemeron/app/router/app_router.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/ui/app_loading.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home, {bool disableAnimations = false}) {
  return ProviderScope(
    child: MaterialApp(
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

Future<ProviderContainer> _shellContainer({
  required Future<SettingsRepository> settingsFuture,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      settingsRepositoryProvider.overrideWith((ref) => settingsFuture),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  return container;
}

void main() {
  group('AppLoadingMoment', () {
    testWidgets('pumps and exposes Loading semantics', (tester) async {
      await tester.pumpWidget(_app(const AppLoadingMoment()));
      await tester.pump();
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    });

    testWidgets('honors reduced motion (static frame)', (tester) async {
      await tester.pumpWidget(
        _app(const AppLoadingMoment(), disableAnimations: true),
      );
      await tester.pump();
      // Static final frame: no animation builders, label present.
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    });
  });

  group('AppShell loading gate', () {
    testWidgets('shows loading while settings are loading', (tester) async {
      final completer = Completer<SettingsRepository>();
      final container = await _shellContainer(settingsFuture: completer.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(appRouterProvider),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    });

    testWidgets('resolved settings exit to shell', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      final container = await _shellContainer(
        settingsFuture: Future.value(repo),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(appRouterProvider),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.bySemanticsLabel('Loading'), findsNothing);
    });

    testWidgets('runtime refresh with existing value keeps shell', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      final container = await _shellContainer(
        settingsFuture: Future.value(repo),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(appRouterProvider),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.bySemanticsLabel('Loading'), findsNothing);

      // Simulate a runtime invalidation while a value is present.
      container.invalidate(settingsRepositoryProvider);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.bySemanticsLabel('Loading'), findsNothing);
    });
  });
}
