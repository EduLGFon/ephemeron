import 'dart:async';

import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/app/shell/ephemeron_brand_mark.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:ephemeron/core/design/components/app_headers.dart';
import 'package:ephemeron/core/design/components/black_hole_mark.dart';
import 'package:ephemeron/core/design/components/ephemeron_mark.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('brand mark triggers sync once and ignores while pending', (
    tester,
  ) async {
    final completer = Completer<void>();
    var count = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncAllProvider.overrideWithValue(() {
            count++;
            return completer.future;
          }),
          combinedSyncStatusProvider.overrideWithValue(SyncStatus.synced),
        ],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: EphemeronBrandMark(size: 32))),
        ),
      ),
    );

    await tester.tap(find.byType(EphemeronBrandMark));
    await tester.pump();
    expect(count, 1);

    await tester.tap(find.byType(EphemeronBrandMark));
    await tester.pump();
    expect(count, 1);

    completer.complete();
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byType(EphemeronBrandMark));
    await tester.pump();
    expect(count, 2);
  });

  testWidgets('brand mark is static while sync is idle', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          combinedSyncStatusProvider.overrideWithValue(SyncStatus.synced),
        ],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: EphemeronBrandMark(size: 32))),
        ),
      ),
    );
    await tester.pump();
    final first = _brandMarkT(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_brandMarkT(tester), first);
  });

  testWidgets('brand mark animates while syncing', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          combinedSyncStatusProvider.overrideWithValue(SyncStatus.syncing),
        ],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: EphemeronBrandMark(size: 32))),
        ),
      ),
    );
    await tester.pump();
    final first = _brandMarkT(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_brandMarkT(tester), isNot(first));
  });

  test('mark particles are continuous across the loop seam', () {
    for (var i = 0; i < 8; i++) {
      final start = EphemeronMarkPainter.particleOffset(0, i, 100);
      final end = EphemeronMarkPainter.particleOffset(1, i, 100);
      expect((end - start).distance, lessThan(0.000001));
    }
  });

  testWidgets('black hole mark paints without exceptions when animating', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: true)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('black hole mark advances while animating', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: true)),
        ),
      ),
    );
    await tester.pump();
    final first = _blackHoleT(tester);
    await tester.pump(const Duration(milliseconds: 400));
    final second = _blackHoleT(tester);
    expect(second, isNot(first));
  });

  testWidgets('black hole mark survives repeated animation toggles', (
    tester,
  ) async {
    Widget mark(bool animating) => MaterialApp(
      home: Scaffold(
        body: Center(child: BlackHoleMark(size: 32, animating: animating)),
      ),
    );

    await tester.pumpWidget(mark(false));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(mark(true));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(mark(false));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(mark(true));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('black hole mark is static when not animating', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: false)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    expect(_blackHoleT(tester), EphemeronMarkPainter.restPhase);
  });

  testWidgets('black hole mark settles to the rest phase when stopped', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: true)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: false)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(_blackHoleT(tester), closeTo(EphemeronMarkPainter.restPhase, 1e-6));
  });

  testWidgets('black hole mark rest phase is deterministic across cycles', (
    tester,
  ) async {
    Widget mark(bool animating) => MaterialApp(
      home: Scaffold(
        body: Center(child: BlackHoleMark(size: 32, animating: animating)),
      ),
    );

    await tester.pumpWidget(mark(false));
    await tester.pump(const Duration(milliseconds: 200));
    final first = _blackHoleT(tester);

    await tester.pumpWidget(mark(true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(mark(false));
    await tester.pump(const Duration(milliseconds: 200));
    final second = _blackHoleT(tester);

    expect(first, closeTo(EphemeronMarkPainter.restPhase, 1e-6));
    expect(second, closeTo(EphemeronMarkPainter.restPhase, 1e-6));
    expect(first, closeTo(second, 1e-6));
  });

  testWidgets(
    'black hole mark resumes looping when sync restarts during settle',
    (tester) async {
      Widget mark(bool animating) => MaterialApp(
        home: Scaffold(
          body: Center(child: BlackHoleMark(size: 32, animating: animating)),
        ),
      );

      await tester.pumpWidget(mark(true));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(mark(false));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(mark(true));
      await tester.pump(const Duration(milliseconds: 16));
      final first = _blackHoleT(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final second = _blackHoleT(tester);
      expect(second, isNot(first));
    },
  );

  testWidgets('black hole mark shows the rest frame under reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(
            body: Center(child: BlackHoleMark(size: 32, animating: true)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(_blackHoleT(tester), EphemeronMarkPainter.restPhase);
  });

  testWidgets('compact page header shows mark unless leading is present', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: AppLayoutScope(
              layout: AppLayout.compact,
              child: EphemeronBrandScope(
                mark: const SizedBox(key: Key('mark'), width: 10, height: 10),
                child: Scaffold(
                  body: Column(
                    children: <Widget>[
                      AppPageHeader(title: const Text('Title')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('mark')), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: AppLayoutScope(
              layout: AppLayout.compact,
              child: EphemeronBrandScope(
                mark: const SizedBox(key: Key('mark'), width: 10, height: 10),
                child: const Scaffold(
                  body: AppPageHeader(
                    title: Text('Title'),
                    leading: BackButton(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('mark')), findsNothing);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: AppLayoutScope(
              layout: AppLayout.expanded,
              child: EphemeronBrandScope(
                mark: const SizedBox(key: Key('mark'), width: 10, height: 10),
                child: const Scaffold(
                  body: AppPageHeader(title: Text('Title')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('mark')), findsNothing);
  });

  testWidgets('expanded adaptive shell contains brand mark', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1000, 900)),
            child: AdaptiveShell(
              currentIndex: 0,
              content: const Center(child: Text('Body')),
              primary: const <int>[0, 1, 2, 3, 4],
              secondary: const <int>[5, 6, 7],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(EphemeronBrandMark), findsOneWidget);
  });
}

double _brandMarkT(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(EphemeronBrandMark),
      matching: find.byType(CustomPaint),
    ),
  );
  return (paint.painter! as EphemeronMarkPainter).t;
}

double _blackHoleT(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(BlackHoleMark),
      matching: find.byType(CustomPaint),
    ),
  );
  return (paint.painter! as BlackHoleMarkPainter).t;
}
