import 'package:drift/native.dart';
import 'package:ephemeron/core/design/components/app_chips.dart';
import 'package:ephemeron/core/design/components/app_fields.dart';
import 'package:ephemeron/core/design/components/app_headers.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/ui/app_feedback.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/alarms/application/alarm_providers.dart';
import 'package:ephemeron/features/alarms/data/alarm_repository.dart';
import 'package:ephemeron/features/alarms/presentation/ring_screen.dart';
import 'package:ephemeron/features/auth/application/auth_providers.dart';
import 'package:ephemeron/features/auth/presentation/account_health_dot.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/sync/application/sync_providers/cloud_startup_lib.dart';
import 'package:ephemeron/features/settings/presentation/settings_screen.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_models.dart';
import 'package:ephemeron/features/weekly_review/application/weekly_review_providers.dart';
import 'package:ephemeron/features/weekly_review/presentation/weekly_review_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fixed startup backup status so the cloud backup row can be rendered
/// without running the real startup flow.
class _FixedGoogleAccounts extends GoogleAccountsNotifier {
  _FixedGoogleAccounts(this.accounts);

  final List<String> accounts;

  @override
  List<String> build() => accounts;
}

class _FixedMicrosoftAccounts extends MicrosoftAccountsNotifier {
  _FixedMicrosoftAccounts(this.accounts);

  final List<String> accounts;

  @override
  List<String> build() => accounts;
}

/// Fixed active-account notifiers whose restore is a no-op. The real
/// restore refreshes the account lists from secure storage, which would
/// wipe the fixed lists above whenever the platform/storage state leaked
/// from an earlier test lets the restore succeed instead of throwing.
class _FixedGoogleAccount extends GoogleAccountNotifier {
  @override
  String? build() => 'a@example.com';

  @override
  Future<void> restore() async {}
}

class _FixedMicrosoftAccount extends MicrosoftAccountNotifier {
  @override
  String? build() => 'b@example.com';

  @override
  Future<void> restore() async {}
}

class _FixedStartupCloudBackupStatus extends StartupCloudBackupStatusNotifier {
  _FixedStartupCloudBackupStatus(this.initial);

  final StartupCloudBackupStatus? initial;

  @override
  StartupCloudBackupStatus? build() => initial;
}

class _FakeAlarmRepo extends AlarmRepository {
  _FakeAlarmRepo() : super(AppDatabase.forTesting(NativeDatabase.memory()));

  int rebuildCalls = 0;
  bool? lastDueTomorrow;

  @override
  Future<int> rebuildWindow({bool dueTomorrowEnabled = true}) async {
    rebuildCalls++;
    lastDueTomorrow = dueTomorrowEnabled;
    return 0;
  }
}

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

Widget _settingsApp({
  List overrides = const [],
  double textScale = 1,
  EdgeInsets? padding,
  bool reduceMotion = false,
}) {
  return ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp(
      theme: _theme(),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(textScale),
            padding: padding ?? media.padding,
            disableAnimations: reduceMotion,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const SettingsScreen(),
    ),
  );
}

void _setViewport(
  WidgetTester tester, {
  double width = 600,
  double height = 6000,
}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpAccountSync(
  WidgetTester tester, {
  List overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        theme: _theme(),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AccountSyncScreen(),
      ),
    ),
  );
  await settle(tester);
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  List overrides = const [],
  double textScale = 1,
  EdgeInsets? padding,
  bool reduceMotion = false,
}) async {
  await tester.pumpWidget(
    _settingsApp(
      overrides: overrides,
      textScale: textScale,
      padding: padding,
      reduceMotion: reduceMotion,
    ),
  );
  await settle(tester);
}

Future<void> _openAdvanced(WidgetTester tester) async {
  final advanced = find.byKey(const ValueKey('settings-advanced'));
  final scrollable = find.byType(Scrollable).first;
  // Return to top, then scroll down so we can find the row even after a
  // bottom-of-page overflow sweep.
  await tester.fling(scrollable, const Offset(0, 4000), 8000);
  await settle(tester);
  await tester.scrollUntilVisible(
    advanced,
    250,
    scrollable: scrollable,
    maxScrolls: 80,
  );
  await settle(tester);
  await tester.ensureVisible(advanced);
  await settle(tester);
  await tester.tap(advanced);
  await settle(tester);
}

class _SnoozeAlarmRepo extends AlarmRepository {
  _SnoozeAlarmRepo(super.db, this.row);

  final AlarmsIndexData row;
  int snoozeCalls = 0;

  @override
  Future<AlarmsIndexData?> byRequestCode(int requestCode) async => row;

  @override
  Future<AlarmsIndexData?> latestFired() async => row;

  @override
  Future<void> snoozeRequest(int requestCode, {int minutes = 10}) async {
    snoozeCalls++;
  }

  @override
  Future<int> rebuildWindow({bool dueTomorrowEnabled = true}) async => 0;
}

WeeklyReviewSummary _weeklySummary() {
  return WeeklyReviewSummary(
    windowStart: DateTime(2026, 11, 22),
    windowEnd: DateTime(2026, 11, 28, 23, 59, 59, 999),
    completedTasks: const <Task>[],
    habitCompliance: const <WeeklyReviewHabitCompliance>[],
    focusByDay: List<WeeklyReviewDayFocus>.generate(
      7,
      (index) => WeeklyReviewDayFocus(
        day: DateTime(2026, 11, 22 + index),
        minutes: index == 0 ? 0 : index * 10,
      ),
    ),
    overdueTasks: const <Task>[],
    unscheduledTasks: const <Task>[],
    upcomingEvents: const <OccurrenceCacheData>[],
  );
}

Future<void> _pumpWeekly(
  WidgetTester tester, {
  bool reduceMotion = false,
}) async {
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => const WeeklyReviewScreen())],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        weeklyReviewProvider.overrideWith((ref) async => _weeklySummary()),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reduceMotion),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    ),
  );
  await settle(tester);
}

void main() {
  test('theme and accessibility settings round trip', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final repo = SettingsRepository(await SharedPreferences.getInstance());

    expect(repo.primaryColorHex, isNull);
    expect(repo.backgroundColorHex, isNull);
    expect(repo.localeCode, 'system');
    expect(repo.powerSavingMode, PowerSavingMode.auto);
    expect(repo.haptics, isTrue);
    expect(repo.streamEnabled, isFalse);
    expect(repo.dynamicColor, isFalse);
    expect(repo.uiDensity, 'comfortable');
    expect(repo.time24h, isTrue);
    expect(repo.navOrderV2, SettingsRepository.defaultNavOrderV2);

    await repo.setPrimaryColorHex('#112233');
    await repo.setBackgroundColorHex('#fbf7f0');
    await repo.setBrightness('amoled');
    await repo.setLocaleCode('pt');
    await repo.setPowerSavingMode(PowerSavingMode.off);
    await repo.setReduceAnimations(true);
    await repo.setHaptics(false);
    await repo.setStreamEnabled(true);
    await repo.setDynamicColor(true);
    await repo.setUiDensity('compact');
    await repo.setTime24h(false);
    await repo.setNavOrderV2(<int>[4, 0, 1, 2, 3, 5, 6, 7, 8]);

    expect(repo.primaryColorHex, '#112233');
    expect(repo.backgroundColorHex, '#fbf7f0');
    expect(repo.brightness, 'amoled');
    expect(repo.localeCode, 'pt');
    expect(repo.powerSavingMode, PowerSavingMode.off);
    expect(repo.reduceAnimations, isTrue);
    expect(repo.haptics, isFalse);
    expect(repo.streamEnabled, isTrue);
    expect(repo.dynamicColor, isTrue);
    expect(repo.uiDensity, 'compact');
    expect(repo.time24h, isFalse);
    expect(repo.navOrderV2, <int>[4, 0, 1, 2, 3, 5, 6, 7, 8]);
  });

  testWidgets('header applies the status bar inset exactly once', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester, padding: const EdgeInsets.only(top: 24));

    final title = find.descendant(
      of: find.byType(AppPageHeader),
      matching: find.text('Settings'),
    );
    expect(title, findsOneWidget);
    expect(tester.getTopLeft(title).dy, 24 + DsSpace.x12);
  });

  testWidgets('color presets and brightness show the current selection', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.primaryColor': '#E53935',
      'settings.backgroundColor': '#121212',
      'settings.brightness': 'dark',
    });
    await _pumpSettings(tester);

    expect(
      find.byKey(const ValueKey('primary-selected-#e53935')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<AppChip>(find.byKey(const ValueKey('brightness-dark')))
          .selected,
      isTrue,
    );
    await _openAdvanced(tester);
    expect(
      find.byKey(const ValueKey('background-selected-#121212')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('primary-color-#00897b')));
    await settle(tester);

    expect(
      find.byKey(const ValueKey('primary-selected-#00897b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('primary-selected-#e53935')),
      findsNothing,
    );
    expect(
      (await SharedPreferences.getInstance()).getString(
        'settings.primaryColor',
      ),
      '#00897b',
    );

    await tester.tap(find.byKey(const ValueKey('brightness-amoled')));
    await settle(tester);
    expect(
      tester
          .widget<AppChip>(find.byKey(const ValueKey('brightness-amoled')))
          .selected,
      isTrue,
    );
    expect(
      (await SharedPreferences.getInstance()).getString('settings.brightness'),
      'amoled',
    );

    await tester.tap(find.byKey(const ValueKey('brightness-system')));
    await settle(tester);
    expect(
      tester
          .widget<AppChip>(find.byKey(const ValueKey('brightness-system')))
          .selected,
      isTrue,
    );
    expect(
      (await SharedPreferences.getInstance()).getString('settings.brightness'),
      'system',
    );
  });

  testWidgets('custom hex fields show values and keep validation', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.primaryColor': '#112233',
    });
    await _pumpSettings(tester);
    await _openAdvanced(tester);

    final field = find.byKey(const ValueKey('primary-hex-field'));
    expect(tester.widget<TextField>(field).controller?.text, '#112233');

    await tester.enterText(field, 'not-a-color');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Enter a valid hex like #RRGGBB.'), findsOneWidget);

    await tester.enterText(field, '#445566');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);

    expect(tester.widget<TextField>(field).controller?.text, '#445566');
    expect(find.text('Enter a valid hex like #RRGGBB.'), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).getString(
        'settings.primaryColor',
      ),
      '#445566',
    );
  });

  testWidgets('due tomorrow reminder reflects stored value', (tester) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'alarms.taskDueTomorrowReminder': false,
    });
    final fakeAlarm = _FakeAlarmRepo();
    await _pumpSettings(
      tester,
      overrides: [alarmRepositoryProvider.overrideWithValue(fakeAlarm)],
    );

    final toggle = tester.widget<Switch>(
      find.byKey(const ValueKey('due-tomorrow-switch')),
    );
    expect(toggle.value, isFalse);
  });

  testWidgets('due tomorrow reminder toggle persists and rebuilds alarms', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeAlarm = _FakeAlarmRepo();
    await _pumpSettings(
      tester,
      overrides: [alarmRepositoryProvider.overrideWithValue(fakeAlarm)],
    );

    final switchKey = find.byKey(const ValueKey('due-tomorrow-switch'));
    expect(tester.widget<Switch>(switchKey).value, isTrue);

    await tester.tap(switchKey);
    await settle(tester);

    expect(tester.widget<Switch>(switchKey).value, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'alarms.taskDueTomorrowReminder',
      ),
      isFalse,
    );
    expect(fakeAlarm.rebuildCalls, 1);
    expect(fakeAlarm.lastDueTomorrow, isFalse);
  });

  testWidgets('appearance, time and stream controls persist', (tester) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.brightness': 'system',
      'settings.streamEnabled': true,
      'settings.dynamicColor': true,
      'settings.uiDensity': 'compact',
      'settings.time24h': false,
    });
    await _pumpSettings(tester);

    expect(
      tester
          .widget<AppChip>(find.byKey(const ValueKey('brightness-system')))
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<AppChip>(find.byKey(const ValueKey('density-compact')))
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('time-24h-switch')))
          .value,
      isFalse,
    );

    await _openAdvanced(tester);
    expect(
      tester.widget<Switch>(find.byKey(const ValueKey('stream-toggle'))).value,
      isTrue,
    );
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('dynamic-color-switch')))
          .value,
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('stream-toggle')));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getBool('settings.streamEnabled'),
      isFalse,
    );

    await tester.tap(find.byKey(const ValueKey('dynamic-color-switch')));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getBool('settings.dynamicColor'),
      isFalse,
    );

    // Tapping the row label (not only the small switch) toggles, and the
    // merged semantics node exposes a labelled tap/toggle target.
    await tester.tap(find.text('Show Stream'));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getBool('settings.streamEnabled'),
      isTrue,
    );
    final rowSemantics = tester
        .getSemantics(find.byKey(const ValueKey('settings-stream')))
        .getSemanticsData();
    expect(rowSemantics.label, contains('Show Stream'));
    expect(rowSemantics.hasAction(SemanticsAction.tap), isTrue);
    expect(rowSemantics.flagsCollection.isToggled.name, 'isTrue');

    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('brightness-dark')));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getString('settings.brightness'),
      'dark',
    );

    await tester.tap(find.byKey(const ValueKey('density-comfortable')));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getString('settings.uiDensity'),
      'comfortable',
    );

    await tester.tap(find.byKey(const ValueKey('time-24h-switch')));
    await settle(tester);
    expect(
      (await SharedPreferences.getInstance()).getBool('settings.time24h'),
      isTrue,
    );
  });

  testWidgets('navigation order shows the saved order and persists changes', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'settings.navOrderV2': <String>[
        '4',
        '0',
        '1',
        '2',
        '3',
        '5',
        '6',
        '7',
        '8',
      ],
    });
    await _pumpSettings(tester);
    await _openAdvanced(tester);

    expect(
      find.textContaining(
        'Current order: Focus > Today > Tasks > Calendar > Habits > Countdowns > Notes > Matrix > Stream',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('settings-nav-order')));
    await settle(tester);
    expect(find.byKey(const ValueKey('nav-order-item-4')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('nav-order-reset')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('nav-order-save')));
    await settle(tester);

    expect(
      (await SharedPreferences.getInstance()).getStringList(
        'settings.navOrderV2',
      ),
      <String>['0', '1', '2', '3', '4', '5', '6', '7', '8'],
    );
  });

  testWidgets('title-row search button navigates to global search', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final router = GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(
          path: '/settings',
          builder: (context, state) => SearchActionScope(
            onSearch: () => GoRouter.of(context).push('/search'),
            child: const SettingsScreen(),
          ),
        ),
        GoRoute(
          path: '/search',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('global-search'))),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          theme: _theme(),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settle(tester);

    final searchButton = find.byKey(const ValueKey('page-search'));
    expect(
      find.descendant(of: find.byType(AppPageHeader), matching: searchButton),
      findsOneWidget,
    );
    expect(find.byType(AppSearchField), findsNothing);
    expect(find.byKey(const ValueKey('settings-search-field')), findsNothing);

    await tester.tap(searchButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('global-search'), findsOneWidget);
  });

  testWidgets('settings screen does not overflow at 320dp and 200% text', (
    tester,
  ) async {
    _setViewport(tester, width: 320, height: 640);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester, textScale: 2);
    expect(tester.takeException(), isNull);

    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 40; i++) {
      await tester.drag(scrollable, const Offset(0, -250));
      await settle(tester);
    }
    expect(tester.takeException(), isNull);

    await _openAdvanced(tester);
    expect(tester.takeException(), isNull);
    final advScrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 40; i++) {
      await tester.drag(advScrollable, const Offset(0, -250));
      await settle(tester);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced subpage keeps every section reachable', (tester) async {
    _setViewport(tester, width: 600, height: 6000);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester);

    // Main page sections/capabilities.
    expect(
      find.byKey(const ValueKey('settings-accounts-sync')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-notification-permission')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-brightness')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-accent-color')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-density')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-reduce-motion')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-haptics')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-week-start')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-time-format')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-biometric')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-backup')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-advanced')), findsOneWidget);

    // Main page should not show advanced-only controls.
    expect(find.byKey(const ValueKey('settings-custom-accent')), findsNothing);
    expect(find.byKey(const ValueKey('settings-stream')), findsNothing);
    expect(find.byKey(const ValueKey('settings-nav-order')), findsNothing);
    expect(find.byKey(const ValueKey('settings-about-version')), findsNothing);

    await _openAdvanced(tester);
    expect(find.text('Advanced'), findsWidgets);

    // Advanced page sections/capabilities.
    expect(
      find.byKey(const ValueKey('settings-custom-accent')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-background-color')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-custom-background')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-dynamic-color')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-power-saving')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-language')), findsOneWidget);
    expect(find.text('Keyboard shortcuts'), findsWidgets);
    expect(find.byKey(const ValueKey('settings-stream')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-nav-order')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-home-widgets')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-about-privacy')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-about-licenses')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-about-version')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('settings-advanced')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-stream')), findsNothing);
  });

  testWidgets('advanced keywords surface advanced content in search', (
    tester,
  ) async {
    _setViewport(tester, width: 600, height: 6000);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: _theme(),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsScreen(initialQuery: 'language'),
        ),
      ),
    );
    await settle(tester);

    // Query matches advanced; advanced content should be reachable.
    expect(find.byKey(const ValueKey('settings-language')), findsOneWidget);
  });

  testWidgets(
    'denied exact alarm action stays reachable at 320dp and 200% text',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      _setViewport(tester, width: 320, height: 640);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('ephemeron/system'),
        (call) async => call.method == 'canPostNotifications' ? true : null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('ephemeron/alarms'),
        (call) async => call.method == 'canScheduleExact' ? false : null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('ephemeron/system'),
          null,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('ephemeron/alarms'),
          null,
        );
      });

      await _pumpSettings(tester, textScale: 2);
      expect(tester.takeException(), isNull);

      final tile = find.byKey(const ValueKey('settings-exact-alarm'));
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(tile, findsOneWidget);
      expect(
        find.byKey(const ValueKey('exact-alarm-open-settings')),
        findsOneWidget,
      );
      expect(find.text('Open settings'), findsOneWidget);
    },
  );

  testWidgets('settings rows keep a single tap handler behind PressableScale', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester);
    await _openAdvanced(tester);

    final row = find.byKey(const ValueKey('settings-nav-order'));
    // The key sits on the row; PressableScale is inside its build method.
    final pressable = find.descendant(
      of: row,
      matching: find.byType(PressableScale),
    );
    expect(pressable, findsOneWidget);
    expect(tester.widget<PressableScale>(pressable).onTap, isNull);
    final ink = find.descendant(of: pressable, matching: find.byType(InkWell));
    expect(ink, findsOneWidget);
    expect(tester.widget<InkWell>(ink).onTap, isNotNull);

    await tester.tap(row);
    await settle(tester);
    // Two handlers would push two sheets and duplicate this key.
    expect(find.byKey(const ValueKey('nav-order-item-4')), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('weekly focus bars scale visually and settle', (tester) async {
    await _pumpWeekly(tester);

    final bars = find.byType(TweenAnimationBuilder<double>);
    expect(bars, findsNWidgets(7));
    final first = bars.first;
    final opacity = find.descendant(of: first, matching: find.byType(Opacity));
    expect(opacity, findsOneWidget);
    expect(tester.widget<Opacity>(opacity).opacity, closeTo(1, 0.001));
    final transform = find.descendant(
      of: first,
      matching: find.byType(Transform),
    );
    expect(transform, findsOneWidget);
    expect(
      tester.widget<Transform>(transform).transform.getRow(1)[1],
      closeTo(4 / 56, 0.001),
    );
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cloud backup row does not claim a missing account for a not-due skip',
    (tester) async {
      _setViewport(tester);
      await _pumpSettings(
        tester,
        overrides: [
          cloudBackupConsentProvider.overrideWith((ref) async => true),
          startupCloudBackupStatusProvider.overrideWith(
            () => _FixedStartupCloudBackupStatus(
              const StartupCloudBackupStatus(
                status: 'Local automatic backup not due',
                outcome: CloudBackupStartupOutcome.skippedNotDue,
                provider: 'microsoft',
                uploaded: false,
                localBackupCreated: false,
              ),
            ),
          ),
        ],
      );

      expect(find.textContaining('No signed-in cloud provider'), findsNothing);
      expect(find.textContaining('Cloud backup off'), findsNothing);
    },
  );

  testWidgets('cloud backup row reports a missing signed-in provider', (
    tester,
  ) async {
    _setViewport(tester);
    await _pumpAccountSync(
      tester,
      overrides: [
        cloudBackupConsentProvider.overrideWith((ref) async => true),
        startupCloudBackupStatusProvider.overrideWith(
          () => _FixedStartupCloudBackupStatus(
            const StartupCloudBackupStatus(
              status: 'Cloud backup skipped: no signed-in provider',
              outcome: CloudBackupStartupOutcome.skippedNoAccount,
              provider: null,
              uploaded: false,
              localBackupCreated: true,
            ),
          ),
        ),
      ],
    );

    expect(find.textContaining('No signed-in cloud provider'), findsOneWidget);
  });

  testWidgets('reduced motion settles settings and weekly bars instantly', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester, reduceMotion: true);

    final enter = find.byType(MotionEnter).first;
    // Every opacity under the section entrance (entrance fade plus static
    // control opacities such as Switch) must be settled at fully opaque
    // with reduced motion.
    final opacities = find.descendant(
      of: enter,
      matching: find.byType(Opacity),
    );
    final settled = opacities.evaluate();
    expect(settled, isNotEmpty);
    for (var i = 0; i < settled.length; i++) {
      expect(tester.widget<Opacity>(opacities.at(i)).opacity, 1);
    }
    expect(tester.binding.transientCallbackCount, 0);

    // Different override sets need a fresh ProviderScope subtree.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpWeekly(tester, reduceMotion: true);
    final barOpacity = find.descendant(
      of: find.byType(TweenAnimationBuilder<double>).first,
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(barOpacity).opacity, closeTo(1, 0.001));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ring snooze action still fires once behind PressableScale', (
    tester,
  ) async {
    final previousHaptics = AppFeedback.hapticsEnabled;
    AppFeedback.hapticsEnabled = false;
    addTearDown(() => AppFeedback.hapticsEnabled = previousHaptics);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const alarmsChannel = MethodChannel('ephemeron/alarms');
    const systemChannel = MethodChannel('ephemeron/system');
    const wakelockChannel =
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
    messenger.setMockMethodCallHandler(alarmsChannel, (call) async => null);
    messenger.setMockMethodCallHandler(systemChannel, (call) async => null);
    messenger.setMockMessageHandler(
      wakelockChannel,
      (message) async =>
          const StandardMessageCodec().encodeMessage(const <Object?>[]),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(alarmsChannel, null);
      messenger.setMockMethodCallHandler(systemChannel, null);
      messenger.setMockMessageHandler(wakelockChannel, null);
    });

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final row = AlarmsIndexData(
      id: 'alarm-u6',
      sourceType: 'task',
      sourceId: 'task-u6',
      fireAtUtc: 0,
      requestCode: 77,
      state: 'fired',
      kind: 'alarm',
      title: 'Task alarm',
      preset: 'notification',
    );
    final repo = _SnoozeAlarmRepo(db, row);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        alarmRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    container.read(activeRingRequestProvider.notifier).set(77);
    final router = GoRouter(
      initialLocation: '/ring',
      routes: [
        GoRoute(path: '/ring', builder: (_, _) => const RingScreen()),
        GoRoute(
          path: '/tab0',
          builder: (_, _) => const Scaffold(body: Text('calendar')),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settle(tester);

    expect(find.byType(MotionEnter), findsWidgets);
    final button = find.widgetWithText(OutlinedButton, 'Snooze');
    final pressable = find.ancestor(
      of: button,
      matching: find.byType(PressableScale),
    );
    expect(pressable, findsOneWidget);
    expect(tester.widget<PressableScale>(pressable).onTap, isNull);

    await tester.tap(button);
    await settle(tester);
    expect(repo.snoozeCalls, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('inline google account shows reconnect when stale', (
    tester,
  ) async {
    _setViewport(tester);
    // Hermetic: ignore prefs/platform state leaked from earlier shard tests.
    // Linux keeps secure storage in memory (no plugin channels) and skips
    // the headless scheduler; the empty prefs reset the singleton.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pumpAccountSync(
      tester,
      overrides: [
        googleAccountsProvider.overrideWith(
          () => _FixedGoogleAccounts(const <String>['a@example.com']),
        ),
        googleAccountProvider.overrideWith(_FixedGoogleAccount.new),
        accountHealthProvider.overrideWith(
          (ref) async => const AccountHealthSnapshot(<AccountHealthEntry>[
            AccountHealthEntry(
              provider: CloudProvider.google,
              account: 'a@example.com',
              health: AccountHealth.needsReconnect,
            ),
            AccountHealthEntry(
              provider: CloudProvider.microsoft,
              account: 'b@example.com',
              health: AccountHealth.healthy,
            ),
          ]),
        ),
      ],
    );

    expect(find.text('Reconnect required'), findsOneWidget);
    final dot = tester.widget<AccountHealthDot>(
      find.byKey(const ValueKey('google-account-health-a@example.com')),
    );
    expect(dot.health, AccountHealth.needsReconnect);
  });

  testWidgets('inline microsoft account shows a healthy dot when usable', (
    tester,
  ) async {
    _setViewport(tester);
    // Hermetic: ignore prefs/platform state leaked from earlier shard tests.
    // Linux keeps secure storage in memory (no plugin channels) and skips
    // the headless scheduler; the empty prefs reset the singleton.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pumpAccountSync(
      tester,
      overrides: [
        microsoftAccountsProvider.overrideWith(
          () => _FixedMicrosoftAccounts(const <String>['b@example.com']),
        ),
        microsoftAccountProvider.overrideWith(_FixedMicrosoftAccount.new),
        accountHealthProvider.overrideWith(
          (ref) async => const AccountHealthSnapshot(<AccountHealthEntry>[
            AccountHealthEntry(
              provider: CloudProvider.microsoft,
              account: 'b@example.com',
              health: AccountHealth.healthy,
            ),
          ]),
        ),
      ],
    );

    expect(find.textContaining('needs reconnect'), findsNothing);
    final dot = tester.widget<AccountHealthDot>(
      find.byKey(const ValueKey('microsoft-account-health-b@example.com')),
    );
    expect(dot.health, AccountHealth.healthy);
  });

  testWidgets('accounts entry opens the dedicated accounts and sync screen', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpSettings(tester);
    expect(
      find.byKey(const ValueKey('settings-accounts-sync')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-accounts')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings-accounts-sync')));
    await settle(tester);

    expect(find.byKey(const ValueKey('account-sync-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('accounts-section')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-google-sync-interval')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-microsoft-sync-interval')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('account-sync-back')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('settings-accounts-sync')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('connect button offers Google and Microsoft choices', (
    tester,
  ) async {
    _setViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await _pumpAccountSync(tester);

    expect(find.text('Connect account'), findsOneWidget);
    await tester.tap(find.text('Connect account'));
    await settle(tester);

    expect(find.byKey(const ValueKey('connect-google')), findsOneWidget);
    expect(find.byKey(const ValueKey('connect-microsoft')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('connect-google')));
    await settle(tester);
    expect(find.byKey(const ValueKey('connect-google')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'manual sync surfaces a newer cloud backup with a review action',
    (tester) async {
      _setViewport(tester);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await _pumpAccountSync(
        tester,
        overrides: [
          syncAllProvider.overrideWith((ref) => () async {}),
          cloudBackupUpdateCheckProvider.overrideWith(
            (ref) =>
                () async => const CloudBackupEntry(
                  provider: CloudProvider.google,
                  remoteId: 'r-new',
                  name: 'ephemeron-backup-new.json',
                  modifiedUtc: 2,
                  size: 10,
                  etag: 'e',
                ),
          ),
        ],
      );
      await tester.tap(find.byTooltip('Sync now'));
      await settle(tester);
      expect(
        find.text('A newer cloud backup is available for review.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Review'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
