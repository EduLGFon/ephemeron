import 'dart:async';

import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/rows.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/calendar/application/calendar_cache_coordinator.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/today/application/today_providers.dart';
import 'package:ephemeron/features/today/presentation/today_screen.dart';
import 'package:ephemeron/features/today/presentation/widgets/today_header.dart';
import 'package:ephemeron/app/router/app_router.dart';
import 'package:ephemeron/features/search/presentation/search_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/core/design/components/sync_indicator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:go_router/go_router.dart';

import '../support/test_fixtures.dart';

class _Fixture {
  _Fixture(this.db, this.now, this.todayKey);

  final AppDatabase db;
  final DateTime now;
  final String todayKey;
}

_Fixture _fixture(AppDatabase db) {
  final base = DateTime.now();
  final now = DateTime(base.year, base.month, base.day, 9, 30);
  return _Fixture(db, now, dateKey(now));
}

OccurrenceCacheData _event(_Fixture fixture) {
  final start = DateTime(
    fixture.now.year,
    fixture.now.month,
    fixture.now.day,
    10,
  );
  final end = start.add(const Duration(hours: 1));
  return OccurrenceCacheData(
    id: 'occ-1',
    eventId: 'event-1',
    title: 'Standup',
    startUtc: start.toUtc().millisecondsSinceEpoch,
    endUtc: end.toUtc().millisecondsSinceEpoch,
    dayKey: fixture.todayKey,
    sourceType: 'event',
  );
}

OccurrenceCacheData _allDayEvent(_Fixture fixture) {
  // Date-only events are cached from UTC midnight to one ms before the next
  // midnight, so the span is 23h59m59.999s rather than a full 24h.
  final start = fixture.now.toUtc().millisecondsSinceEpoch - msPerHour;
  return OccurrenceCacheData(
    id: 'occ-all-day',
    eventId: 'event-all-day',
    title: 'Conference',
    startUtc: start,
    endUtc: start + msPerDay - 1,
    dayKey: fixture.todayKey,
    sourceType: 'event',
  );
}

Widget _app({
  required _Fixture fixture,
  required List<OccurrenceCacheData> occurrences,
  AppLayout layout = AppLayout.compact,
  double textScale = 1,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(fixture.db),
      deviceNowProvider.overrideWithValue(() => fixture.now),
      calendarRangeOccurrencesProvider.overrideWith(
        (ref, range) => Stream<List<OccurrenceCacheData>>.value(occurrences),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: AppLayoutScope(
          layout: layout,
          child: TodayScreen(now: fixture.now),
        ),
      ),
    ),
  );
}

Widget _reducedApp({
  required _Fixture fixture,
  required List<OccurrenceCacheData> occurrences,
  AppLayout layout = AppLayout.compact,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(fixture.db),
      deviceNowProvider.overrideWithValue(() => fixture.now),
      calendarRangeOccurrencesProvider.overrideWith(
        (ref, range) => Stream<List<OccurrenceCacheData>>.value(occurrences),
      ),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child ?? const SizedBox.shrink(),
      ),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1)),
        child: AppLayoutScope(
          layout: layout,
          child: TodayScreen(now: fixture.now),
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

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

void _mockPlatformChannels() {
  for (final name in const <String>['ephemeron/system', 'ephemeron/alarms']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (call) async => null);
  }
}

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  testWidgets('renders hero, agenda, habit and countdown without a spinner', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final taskRepo = TaskRepository(fixture.db);
    final habitRepo = HabitRepository(fixture.db);
    final countdownRepo = CountdownRepository(fixture.db);
    await taskRepo.createTask(
      title: 'Pay rent',
      dueDate: fixture.todayKey,
      dueTime: 600,
    );
    final habitId = await habitRepo.createHabit(
      name: 'Stretch',
      startDate: fixture.todayKey,
    );
    await countdownRepo.createCountdown(
      title: 'Trip',
      targetDate: dateKey(fixture.now.add(const Duration(days: 10))),
    );

    await tester.pumpWidget(
      _app(
        fixture: fixture,
        occurrences: <OccurrenceCacheData>[_event(fixture)],
      ),
    );
    await _settle(tester);

    expect(find.text('Standup'), findsWidgets);
    expect(find.textContaining('in 30 min'), findsOneWidget);
    expect(find.text('Pay rent'), findsOneWidget);
    expect(find.text('Stretch'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // A chip body tap toggles the goal-less habit for today and the stream
    // reflects it. The leading circle is a separate, fully-done target.
    await tester.tap(find.text('Stretch'));
    await _settle(tester);
    final log = await habitRepo.logFor(habitId, habitTodayKey());
    expect(log?.done, isTrue);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('shows the calm empty state when the day is clear', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);

    expect(find.text('A clear day'), findsOneWidget);
    expect(find.text('Add something'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    final clearHeroText = find.text('Nothing scheduled right now');
    expect(clearHeroText, findsOneWidget);
    final heroCenter = tester.getCenter(
      find.byKey(const ValueKey<String>('today-hero')),
    );
    final textCenter = tester.getCenter(clearHeroText);
    expect((textCenter.dx - heroCenter.dx).abs(), lessThanOrEqualTo(1.0));

    await _unmount(tester);
  });

  testWidgets('expanded layout uses the two-column body', (tester) async {
    _setSize(tester, const Size(1000, 900));
    final fixture = _fixture(db);
    await TaskRepository(fixture.db)
        .createTask(title: 'Pay rent', dueDate: fixture.todayKey);

    await tester.pumpWidget(
      _app(
        fixture: fixture,
        occurrences: <OccurrenceCacheData>[_event(fixture)],
        layout: AppLayout.expanded,
      ),
    );
    await _settle(tester);

    expect(
      find.byKey(const ValueKey<String>('today-wide-body')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('today-compact-body')),
      findsNothing,
    );

    await _unmount(tester);
  });

  testWidgets('renders at 320dp and 200% text without overflow', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 640));
    final fixture = _fixture(db);
    await TaskRepository(fixture.db)
        .createTask(title: 'Pay rent', dueDate: fixture.todayKey, dueTime: 600);
    await HabitRepository(fixture.db)
        .createHabit(name: 'Stretch', startDate: fixture.todayKey);
    await CountdownRepository(fixture.db).createCountdown(
      title: 'Trip',
      targetDate: dateKey(fixture.now.add(const Duration(days: 10))),
    );

    await tester.pumpWidget(
      _app(
        fixture: fixture,
        occurrences: <OccurrenceCacheData>[_event(fixture)],
        textScale: 2,
      ),
    );
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('today-compact-body')),
      findsOneWidget,
    );

    await _unmount(tester);
  });

  testWidgets('first frame is stable while data loads', (tester) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(fixture.db),
          deviceNowProvider.overrideWithValue(() => fixture.now),
          todayOccurrencesProvider.overrideWithValue(
            const AsyncValue<List<OccurrenceCacheData>>.loading(),
          ),
          todayTasksProvider.overrideWithValue(
            const AsyncValue<TodayTaskBuckets>.loading(),
          ),
          todayHabitEntriesProvider.overrideWithValue(
            const AsyncValue.loading(),
          ),
          todayCountdownsProvider.overrideWithValue(const AsyncValue.loading()),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1)),
            child: AppLayoutScope(
              layout: AppLayout.compact,
              child: TodayScreen(now: fixture.now),
            ),
          ),
        ),
      ),
    );
    // First frame only: providers are still loading, no settle.
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('today-compact-body')),
      findsOneWidget,
    );
    expect(find.text('A clear day'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('an unresolved occurrence stream cannot pin the skeleton', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final occurrences = StreamController<List<OccurrenceCacheData>>.broadcast();
    addTearDown(occurrences.close);

    Widget app() {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(fixture.db),
          deviceNowProvider.overrideWithValue(() => fixture.now),
          calendarRangeOccurrencesProvider.overrideWith(
            (ref, range) => occurrences.stream,
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1)),
            child: AppLayoutScope(
              layout: AppLayout.compact,
              child: TodayScreen(now: fixture.now),
            ),
          ),
        ),
      );
    }

    // The loading body's hero placeholder is the only 112px Container.
    final skeleton = find.byElementPredicate(
      (element) =>
          element.widget is Container &&
          element.renderObject is RenderBox &&
          (element.renderObject! as RenderBox).size.height == 112,
    );

    await tester.pumpWidget(app());
    await tester.pump();

    // First frame: the calm skeleton, never an empty-state flash.
    expect(skeleton, findsOneWidget);
    expect(find.byKey(const ValueKey<String>('today-hero')), findsNothing);
    expect(find.text('A clear day'), findsNothing);

    // Bounded pumps: the minute timer must not be driven to completion.
    await tester.pump(const Duration(milliseconds: 700));
    expect(skeleton, findsNothing);
    expect(find.byKey(const ValueKey<String>('today-hero')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('today-empty')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await _unmount(tester);

    // A screen unmounted inside the grace window leaves no timer behind.
    await tester.pumpWidget(app());
    await tester.pump();
    await _unmount(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chip tap advances one step and clears skip at goal', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final habitRepo = HabitRepository(fixture.db);
    final habitId = await habitRepo.createHabit(
      name: 'Read',
      startDate: fixture.todayKey,
      goalAmount: 3,
      increment: 1,
    );

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);
    expect(find.text('Read'), findsOneWidget);

    // Body tap advances by one increment; a partial step is not done.
    await tester.tap(find.text('Read'));
    await _settle(tester);
    var log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.amount, 1.0);
    expect(log?.done, isFalse);

    // A skipped day stays skipped until a step actually reaches the goal.
    await habitRepo.setSkipped(habitId, fixture.todayKey, true);
    await _settle(tester);
    await tester.tap(find.text('Read'));
    await _settle(tester);
    log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.amount, 2.0);
    expect(log?.done, isFalse);
    expect(log?.skipped, isTrue);

    await tester.tap(find.text('Read'));
    await _settle(tester);
    log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.amount, 3.0);
    expect(log?.done, isTrue);
    expect(log?.skipped, isFalse);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('leading circle marks fully done without a partial step', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final habitRepo = HabitRepository(fixture.db);
    final habitId = await habitRepo.createHabit(
      name: 'Meditate',
      startDate: fixture.todayKey,
      goalAmount: 5,
      increment: 1,
    );

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);

    final circle = find.byKey(ValueKey<String>('today-habit-done-$habitId'));
    expect(circle, findsOneWidget);

    // Circle tap fills the goal and marks the day done; no body step is taken.
    await tester.tap(circle);
    await _settle(tester);
    var log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.done, isTrue);
    expect(log?.amount, 5.0);

    // The same target toggles done off again.
    await tester.tap(circle);
    await _settle(tester);
    log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.done, isFalse);
    expect(log?.amount, 0.0);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('chip tap adds the configured increment per tap', (tester) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final habitRepo = HabitRepository(fixture.db);
    final habitId = await habitRepo.createHabit(
      name: 'Walk',
      startDate: fixture.todayKey,
      goalAmount: 6,
      increment: 2,
    );

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);

    await tester.tap(find.text('Walk'));
    await _settle(tester);
    var log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.amount, 2.0);
    expect(log?.done, isFalse);

    await tester.tap(find.text('Walk'));
    await _settle(tester);
    log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.amount, 4.0);
    expect(log?.done, isFalse);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('long-press on habit chip marks complete without adding a step', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final habitRepo = HabitRepository(fixture.db);
    final habitId = await habitRepo.createHabit(
      name: 'Meditate',
      startDate: fixture.todayKey,
      goalAmount: 5,
      increment: 1,
    );

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);

    await tester.longPress(find.text('Meditate'));
    await _settle(tester);

    final log = await habitRepo.logFor(habitId, fixture.todayKey);
    expect(log?.done, isTrue);
    expect(log?.amount, 5.0);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('hero content switch settles without AnimatedSize', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);

    await tester.pumpWidget(
      _app(
        fixture: fixture,
        occurrences: <OccurrenceCacheData>[_event(fixture)],
      ),
    );
    await _settle(tester);
    expect(find.byType(AnimatedSize), findsNothing);

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await _settle(tester);
    expect(find.byType(AnimatedSize), findsNothing);
    expect(find.byType(AppAnimatedSwitcher), findsWidgets);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('date change cross-fades', (tester) async {
    _setSize(tester, const Size(400, 800));
    final now1 = DateTime(2026, 1, 1, 9, 30);
    final now2 = DateTime(2026, 1, 2, 9, 30);

    Widget wrap(DateTime now) {
      return MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TodayHeader(now: now, syncState: AppSyncState.synced),
        ),
      );
    }

    await tester.pumpWidget(wrap(now1));
    await tester.pump();
    await tester.pumpWidget(wrap(now2));
    await tester.pump();
    expect(find.byType(AppAnimatedSwitcher), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-day plan change cross-fades the header', (tester) async {
    _setSize(tester, const Size(400, 800));
    final now = DateTime(2026, 1, 1, 9, 30);

    Widget wrap({required int planned, required int free}) {
      return MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TodayHeader(
            now: now,
            syncState: AppSyncState.synced,
            plannedTaskMinutes: planned,
            freeMinutes: free,
          ),
        ),
      );
    }

    await tester.pumpWidget(wrap(planned: 30, free: 60));
    await tester.pumpAndSettle();
    final switcher = find.byType(AppAnimatedSwitcher);
    expect(switcher, findsOneWidget);
    final initialKey = tester.widget<AppAnimatedSwitcher>(switcher).child.key;

    // An identical rebuild must keep the key and replay no animation.
    await tester.pumpWidget(wrap(planned: 30, free: 60));
    await tester.pump();
    expect(tester.widget<AppAnimatedSwitcher>(switcher).child.key, initialKey);
    expect(tester.binding.transientCallbackCount, 0);

    // The plan strings are part of the key, so a same-day change cross-fades.
    await tester.pumpWidget(wrap(planned: 45, free: 45));
    await tester.pump();
    final changedKey = tester.widget<AppAnimatedSwitcher>(switcher).child.key;
    expect(changedKey, isNot(initialKey));
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sync and attention icons share the header slot center', (
    tester,
  ) async {
    final now = DateTime(2026, 1, 1, 9, 30);
    for (final size in <Size>[const Size(400, 800), const Size(320, 800)]) {
      _setSize(tester, size);
      Future<void> pumpState(AppSyncState state) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: TodayHeader(now: now, syncState: state),
            ),
          ),
        );
        await tester.pump();
      }

      await pumpState(AppSyncState.syncing);
      final syncingCenter = tester.getCenter(find.byType(AppSyncIndicator));
      await pumpState(AppSyncState.attention);
      final attentionCenter = tester.getCenter(find.byType(AppSyncIndicator));
      expect(attentionCenter.dx, closeTo(syncingCenter.dx, 0.5));
      expect(attentionCenter.dy, closeTo(syncingCenter.dy, 0.5));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion leaves no pending frames', (tester) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);

    await tester.pumpWidget(
      _reducedApp(fixture: fixture, occurrences: const <OccurrenceCacheData>[]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('route transition is instant under reduced motion', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _mockPlatformChannels();
    GoRouter? router;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          calendarRangeOccurrencesProvider.overrideWith(
            (ref, range) => Stream<List<OccurrenceCacheData>>.value(
              const <OccurrenceCacheData>[],
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final r = ref.watch(appRouterProvider);
            router = r;
            return MaterialApp.router(
              routerConfig: r,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child ?? const SizedBox.shrink(),
              ),
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    router!.push('/search');
    // The page duration stays at 180 ms, but reduced motion bypasses the
    // transition widgets, so the destination is visible within a few frames.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(SearchScreen).evaluate().isNotEmpty) break;
    }
    expect(find.byType(SearchScreen), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('all-day occurrence is dated, never a Now or Next hero', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final fixture = _fixture(db);
    final allDay = _allDayEvent(fixture);

    await tester.pumpWidget(
      _app(fixture: fixture, occurrences: <OccurrenceCacheData>[allDay]),
    );
    await _settle(tester);

    // The 23h59m cached span must still be treated as an all-day row.
    final row = tester.widget<AppEventRow>(
      find.byKey(ValueKey<String>('today-event-${allDay.id}')),
    );
    expect(row.timeLabel, 'All day');
    expect(find.text('All day'), findsOneWidget);
    // A date-level event has no clock slot in the Now/Next hero.
    expect(find.text('NOW'), findsNothing);
    expect(find.text('NEXT'), findsNothing);
    expect(find.byKey(const ValueKey<String>('hero-clear')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _unmount(tester);
  });

  testWidgets('header keeps Plan day and sync but no Settings or More', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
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
            onPlanDay: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('today-plan-day')),
      findsOneWidget,
    );
    expect(find.byType(AppSyncIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('today-settings')), findsNothing);
    expect(find.byKey(const ValueKey<String>('today-more')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
