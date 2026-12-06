import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:ephemeron/core/design/components/app_headers.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

late AppDatabase db;

void main() {
  setUpAll(() => db = newTestDb());
  tearDownAll(() async => db.close());
  testWidgets('expanded sidebar exposes shell-search and fires onSearch', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(1280, 900));
    addTearDown(() => disposeWidgetTree(tester));
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveShell(
            currentIndex: 0,
            content: const SizedBox(),
            primary: const <int>[0, 1, 2, 3, 4],
            secondary: const <int>[5, 6, 7],
            onDestinationSelected: (_) {},
            onMore: () {},
            onSettings: () {},
            onSearch: () => calls++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('shell-search')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('shell-search')));
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('compact layout has no shell-search control', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(400, 900));
    addTearDown(() => disposeWidgetTree(tester));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveShell(
            currentIndex: 0,
            content: const SizedBox(),
            primary: const <int>[0, 1, 2, 3, 4],
            secondary: const <int>[5, 6, 7],
            onDestinationSelected: (_) {},
            onMore: () {},
            onSettings: () {},
            onSearch: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('shell-search')), findsNothing);
  });

  for (final width in const <double>[500, 800]) {
    testWidgets('page-search at far right at width $width', (
      WidgetTester tester,
    ) async {
      _setSize(tester, Size(width, 900));
      addTearDown(() => disposeWidgetTree(tester));
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AppLayoutScope(
            layout: layoutForWidth(width),
            child: SearchActionScope(
              onSearch: () => calls++,
              child: const Scaffold(body: AppPageHeader(title: Text('Title'))),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final searchKey = const ValueKey<String>('page-search');
      expect(find.byKey(searchKey), findsOneWidget);
      final searchRect = tester.getRect(find.byKey(searchKey));
      final titleRect = tester.getRect(find.text('Title'));
      expect(searchRect.left, greaterThan(titleRect.right));
      await tester.tap(find.byKey(searchKey));
      await tester.pump();
      expect(calls, 1);
    });
  }

  testWidgets('page-search absent in expanded layout', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(1280, 900));
    addTearDown(() => disposeWidgetTree(tester));
    await tester.pumpWidget(
      MaterialApp(
        home: AppLayoutScope(
          layout: AppLayout.expanded,
          child: SearchActionScope(
            onSearch: () {},
            child: const Scaffold(body: AppPageHeader(title: Text('Title'))),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('page-search')), findsNothing);
  });
}
