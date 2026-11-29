import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/app/shell/destinations.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/application/calendar_state.dart';
import 'package:ephemeron/features/calendar/presentation/calendar_screen/calendar_header.dart';
import 'package:ephemeron/features/countdowns/presentation/countdowns_screen.dart';
import 'package:ephemeron/features/habits/presentation/habits_screen.dart';
import 'package:ephemeron/features/focus/presentation/focus_screen.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:ephemeron/features/tasks/presentation/matrix_screen.dart';
import 'package:ephemeron/features/today/presentation/widgets/today_header.dart';
import 'package:ephemeron/core/design/components/app_buttons.dart';
import 'package:ephemeron/core/design/components/sync_indicator.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

class _FixedWindow extends CalendarState {
  _FixedWindow(this.window);
  final CalendarWindow window;

  @override
  CalendarWindow build() => window;
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _mockPlatformChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const alarms = MethodChannel('ephemeron/alarms');
  const system = MethodChannel('ephemeron/system');
  const wakelockToggle =
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
  messenger.setMockMethodCallHandler(alarms, (call) async => null);
  messenger.setMockMethodCallHandler(
    system,
    (call) async => call.method == 'canPostNotifications' ? true : null,
  );
  messenger.setMockMessageHandler(
    wakelockToggle,
    (message) async =>
        const StandardMessageCodec().encodeMessage(const <Object?>[]),
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(alarms, null);
    messenger.setMockMethodCallHandler(system, null);
    messenger.setMockMessageHandler(wakelockToggle, null);
  });
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(Container());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() async {
    await resetTestDb(db);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  tearDownAll(() async => db.close());

  testWidgets('expanded sidebar exposes shell-search and fires onSearch', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(1280, 900));
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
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
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('compact layout has no shell-search control', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(400, 900));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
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
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('TodayHeader search action and more menu', (
    WidgetTester tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TodayHeader(
            now: DateTime(2026, 1, 1, 9, 30),
            syncState: AppSyncState.synced,
            onSettings: () {},
            onSearch: () => calls++,
            onOpenDestination: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('today-search')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('today-search')));
    await tester.pump();
    expect(calls, 1);

    await tester.tap(find.byKey(const ValueKey<String>('today-more')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final secondaryTitle = AppDestination.byId(
      AppDestination.secondaryIds.first,
    ).title;
    expect(find.text(secondaryTitle), findsOneWidget);
    expect(find.text('Search'), findsNothing);
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('CalendarHeader search control', (WidgetTester tester) async {
    _setSize(tester, const Size(400, 800));
    final window = CalendarWindow(
      anchor: DateTime(2026, 11, 4),
      view: CalendarViewKind.month,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          combinedSyncStatusProvider.overrideWithValue(SyncStatus.offline),
          calendarStateProvider.overrideWith(() => _FixedWindow(window)),
        ],
        child: MaterialApp(
          home: Scaffold(body: CalendarHeader(window: window)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final key = const ValueKey<String>('calendar-search');
    expect(find.byKey(key), findsOneWidget);
    final button = tester.widget<AppIconButton>(find.byKey(key));
    expect(button.semanticLabel, 'Search');
    expect(button.tooltip, 'Search');
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('Focus screen exposes focus-search', (WidgetTester tester) async {
    _mockPlatformChannels();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('focus-search')), findsOneWidget);
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('Countdowns screen exposes countdowns-search', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: CountdownsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey<String>('countdowns-search')),
      findsOneWidget,
    );
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets('Matrix screen exposes matrix-search', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: MatrixScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey<String>('matrix-search')), findsOneWidget);
    await _dispose(tester);
    await settle(tester);
  });

  testWidgets(
    'Habits screen exposes habits-search at compact and medium widths',
    (WidgetTester tester) async {
      for (final size in const <Size>[Size(500, 900), Size(800, 900)]) {
        _setSize(tester, size);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: HabitsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final key = const ValueKey<String>('habits-search');
        expect(find.byKey(key), findsOneWidget);
        final button = tester.widget<AppIconButton>(find.byKey(key));
        expect(button.semanticLabel, 'Search');
        expect(button.tooltip, 'Search');
        await _dispose(tester);
        await settle(tester);
      }
    },
  );
}
