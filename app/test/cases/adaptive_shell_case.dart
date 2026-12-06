import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/app/shell/modal_visibility.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

Widget _harness({
  required List<int> primary,
  List<int> secondary = const <int>[5, 6, 7],
  int currentIndex = 0,
  double textScale = 1,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
  ValueChanged<int>? onSelected,
  VoidCallback? onMore,
  VoidCallback? onSettings,
  Widget? content,
}) {
  return ProviderScope(
    overrides: [appDatabaseProvider.overrideWithValue(db)],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(textScale),
          padding: padding,
          viewInsets: viewInsets,
        ),
        child: AdaptiveShell(
          currentIndex: currentIndex,
          content: content ?? const Center(child: Text('Body')),
          primary: primary,
          secondary: secondary,
          onDestinationSelected: onSelected ?? (_) {},
          onMore: onMore ?? () {},
          onSettings: onSettings ?? () {},
        ),
      ),
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

NavigationBar _bar(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar));

/// Opacity of the label fade inside the destination that shows [label].
double _labelOpacity(WidgetTester tester, String label) =>
    _labelFade(tester, label).opacity.value;

FadeTransition _labelFade(WidgetTester tester, String label) {
  return tester.widget<FadeTransition>(
    find
        .ancestor(of: find.text(label), matching: find.byType(FadeTransition))
        .first,
  );
}

late AppDatabase db;

void main() {
  setUpAll(() async {
    db = newTestDb();
  });
  setUp(() {});
  tearDownAll(() async {
    await db.close();
  });
  setUp(() async {
    await resetTestDb(db);
  });
  testWidgets('compact width uses bottom navigation and a quick-create pill', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Focus'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('medium width uses a navigation rail', (tester) async {
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('expanded width uses a labelled sidebar', (tester) async {
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byKey(const ValueKey<String>('shell-sidebar')), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Ephemeron'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('primary destinations follow the persisted order', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[4, 0, 1, 2, 3]));

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      bar.destinations.map((d) => (d as NavigationDestination).label).toList(),
      <String>['Focus', 'Today', 'Tasks', 'Calendar', 'Habits', 'More'],
    );

    int? selected;
    await tester.pumpWidget(
      _harness(
        primary: const <int>[4, 0, 1, 2, 3],
        onSelected: (value) => selected = value,
      ),
    );
    await tester.tap(find.text('Tasks'));
    await tester.pump();
    expect(selected, 1);
  });

  testWidgets('Stream appears only when enabled in the secondary list', (
    tester,
  ) async {
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(find.text('Stream'), findsNothing);

    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7, 8],
      ),
    );
    expect(find.text('Stream'), findsOneWidget);
    expect(find.text('Countdowns'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
  });

  testWidgets('320dp at 200% text hides labels instead of clipping', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 640));
    await tester.pumpWidget(
      _harness(primary: const <int>[0, 1, 2, 3, 4], textScale: 2),
    );

    expect(tester.takeException(), isNull);
    final bar = _bar(tester);
    expect(bar.destinations, hasLength(6));
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.alwaysHide,
      reason: 'narrow widths must not wrap six destination labels',
    );
    for (final label in <String>[
      'Today',
      'Tasks',
      'Calendar',
      'Habits',
      'Focus',
      'More',
    ]) {
      expect(find.text(label), findsOneWidget);
      expect(_labelOpacity(tester, label), 0, reason: '$label stays hidden');
    }
    // Hiding labels must not drop tooltips or semantics.
    final tooltips = tester
        .widgetList<Tooltip>(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.byType(Tooltip),
          ),
        )
        .map((tooltip) => tooltip.message)
        .toList();
    expect(tooltips, hasLength(6));
    expect(tooltips, contains('Today (1)'));
    expect(tooltips, contains('More (C)'));
    // The faded label stays in the semantics tree for screen readers.
    expect(_labelFade(tester, 'Today').alwaysIncludeSemantics, isTrue);
  });

  testWidgets('411dp at normal text keeps compact labels visible', (
    tester,
  ) async {
    _setSize(tester, const Size(411, 891));
    await tester.pumpWidget(
      _harness(primary: const <int>[0, 1, 2, 3, 4], textScale: 1),
    );

    expect(tester.takeException(), isNull);
    final bar = _bar(tester);
    expect(bar.destinations, hasLength(6));
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.alwaysShow,
      reason: 'labels must remain visible at normal phone widths',
    );
    for (final label in <String>['Today', 'Tasks', 'Calendar', 'More']) {
      expect(find.text(label), findsOneWidget);
      expect(_labelOpacity(tester, label), 1, reason: '$label stays visible');
    }
  });

  testWidgets('selected indicator stays inside the bar at 320dp/200%', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 640));
    for (final slot in <int>[0, 4]) {
      await tester.pumpWidget(
        _harness(
          primary: const <int>[0, 1, 2, 3, 4],
          currentIndex: slot,
          textScale: 2,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final bar = tester.getRect(find.byType(NavigationBar));
      final indicator = tester.getRect(
        find.byType(NavigationIndicator).at(slot),
      );
      // Six destinations leave a slot narrower than the 64dp Material default,
      // so the indicator is clamped to the slot and must stay on screen for
      // both the first and last destination.
      expect(indicator.left, greaterThanOrEqualTo(bar.left));
      expect(indicator.right, lessThanOrEqualTo(bar.right));
      expect(indicator.width, lessThanOrEqualTo(bar.width / 6 + 0.01));
      expect(indicator.width, greaterThan(0));
    }
  });

  testWidgets('compact bar keeps destinations above the bottom inset', (
    tester,
  ) async {
    _setSize(tester, const Size(411, 891));
    // Three-button Android navigation bars reserve about this much space.
    const gestureInset = 48.0;
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        padding: const EdgeInsets.only(bottom: gestureInset),
      ),
    );

    final bar = tester.getRect(find.byType(NavigationBar));
    final icon = tester.getRect(find.byIcon(Icons.today_outlined));
    // NavigationBar owns a bottom SafeArea; its content must stay clear of the
    // gesture area instead of painting under it.
    expect(icon.bottom, lessThanOrEqualTo(bar.bottom - gestureInset));
  });

  testWidgets('pushed pages keep a back affordance over the shell', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        content: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Pushed')),
                    body: const Text('Pushed body'),
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Pushed body'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Body'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets(
    'medium width surfaces secondary destinations beyond the compact bar cap',
    (tester) async {
      _setSize(tester, const Size(700, 900));
      await tester.pumpWidget(
        _harness(
          primary: const <int>[0, 1, 2, 3, 4],
          secondary: const <int>[5, 6, 7],
        ),
      );

      expect(find.byType(NavigationRail), findsOneWidget);
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      // All 8 destinations fit at this height, exceeding the compact
      // barSlotCount=5 cap, plus the Settings trailing slot. More is
      // hidden because no screen is left out.
      expect(rail.destinations.length, 8 + 1);
      expect(find.text('More'), findsNothing);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Countdowns'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('Matrix'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('slot-count fitting shrinks with available height', (
    tester,
  ) async {
    // Tall enough for every destination to fit.
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7],
      ),
    );
    final tallRail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    final tallCount = tallRail.destinations.length;
    // Every screen fits at full height, so More stays hidden.
    expect(find.text('More'), findsNothing);

    // Smaller height leaves room for fewer destination slots.
    _setSize(tester, const Size(700, 420));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7],
      ),
    );
    final shortRail = tester.widget<NavigationRail>(
      find.byType(NavigationRail),
    );
    expect(shortRail.destinations.length, lessThan(tallCount));
    expect(shortRail.scrollable, isTrue);
    // Overflowed screens stay reachable through More.
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Screens bar semantics label is present on navigation chrome', (
    tester,
  ) async {
    Finder screensBar() => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Screens bar',
    );

    // Compact: bottom navigation bar is named.
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);

    // Medium: navigation rail is named.
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);

    // Expanded: sidebar is named.
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pill hides under sheets opened on a nested branch navigator', (
    tester,
  ) async {
    // Regression: branch screens open sheets on their nested Navigator,
    // which leaves the shell route current. The pill must hide via modal
    // visibility, not just ModalRoute.isCurrent.
    _setSize(tester, const Size(400, 800));
    final visibility = ModalVisibility();
    // One observer per Navigator (a RouteObserver tracks a single
    // Navigator); both report to the same visibility, like GoRouter's
    // root, shell and branch navigators do in the app.
    final rootObserver = ModalRouteObserver(visibility);
    final branchObserver = ModalRouteObserver(visibility);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          modalVisibilityProvider.overrideWith(() => visibility),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [rootObserver],
          home: MediaQuery(
            data: const MediaQueryData(),
            child: AdaptiveShell(
              currentIndex: 0,
              content: Navigator(
                observers: [branchObserver],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => Center(
                    child: TextButton(
                      key: const ValueKey<String>('open-branch-sheet'),
                      onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        builder: (_) => const Text(
                          'Branch sheet',
                          key: ValueKey<String>('branch-sheet'),
                        ),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
              primary: const <int>[0, 1],
              secondary: const <int>[],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddPill), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('open-branch-sheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Branch sheet'), findsOneWidget);
    expect(
      find.byType(QuickAddPill),
      findsNothing,
      reason: 'pill hides under nested-navigator sheets',
    );

    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    expect(find.text('Branch sheet'), findsNothing);
    expect(
      find.byType(QuickAddPill),
      findsOneWidget,
      reason: 'pill returns after the sheet closes',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('pill hides under dialogs opened on a nested branch navigator', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final visibility = ModalVisibility();
    final rootObserver = ModalRouteObserver(visibility);
    final branchObserver = ModalRouteObserver(visibility);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          modalVisibilityProvider.overrideWith(() => visibility),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [rootObserver],
          home: MediaQuery(
            data: const MediaQueryData(),
            child: AdaptiveShell(
              currentIndex: 0,
              content: Navigator(
                observers: [branchObserver],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => Center(
                    child: TextButton(
                      key: const ValueKey<String>('open-branch-dialog'),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const Text(
                          'Branch dialog',
                          key: ValueKey<String>('branch-dialog'),
                        ),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
              primary: const <int>[0, 1],
              secondary: const <int>[],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddPill), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('open-branch-dialog')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Branch dialog'), findsOneWidget);
    expect(
      find.byType(QuickAddPill),
      findsNothing,
      reason: 'pill hides under nested-navigator dialogs',
    );
    expect(tester.takeException(), isNull);
  });
}
