import 'package:drift/drift.dart' show Value;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/app_chips.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/features/focus/application/focus_providers.dart';
import 'package:ephemeron/features/focus/presentation/focus_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

void _mockPlatformChannels({bool failWakelock = false}) {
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
    (message) async => const StandardMessageCodec().encodeMessage(
      failWakelock
          ? const <Object?>['error', 'no wakelock', null]
          : const <Object?>[],
    ),
  );
  // Handlers installed on the default messenger persist across widget tests in
  // this file, so reset them before the next file runs.
  addTearDown(() {
    messenger.setMockMethodCallHandler(alarms, null);
    messenger.setMockMethodCallHandler(system, null);
    messenger.setMockMessageHandler(wakelockToggle, null);
  });
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDownAll(() => db.close());

  testWidgets('running session finishes from the screen', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    await repo.startSession(durationMin: 25);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Finish'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Focus time remaining')),
      findsOneWidget,
    );
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(
      list.padding!.resolve(TextDirection.ltr).bottom,
      greaterThanOrEqualTo(64),
    );
    await tester.tap(find.text('Finish'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Stop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(await repo.currentSession(), isNull);
    // Unmount and settle inside the test body so Drift's stream-close
    // timer fires before the pending-timer check.
    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('start view scroll end clears the floating quick-create pill', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final list = tester.widget<ListView>(find.byType(ListView));
    final padding = list.padding!.resolve(TextDirection.ltr);
    expect(padding.bottom, greaterThanOrEqualTo(64));
    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('cold-start pending next phase starts a break session', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.read(pendingFocusNextProvider.notifier).set('break');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final session = await repo.currentSession();
    expect(session, isNotNull);
    expect(session!.phase, 'break');
    expect(container.read(pendingFocusNextProvider), isNull);

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('cold-start pending next from a finished session starts break', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'expired-focus',
            startUtc: now - const Duration(minutes: 30).inMilliseconds,
            targetEndUtc: Value(
              now - const Duration(minutes: 5).inMilliseconds,
            ),
            phase: const Value('focus'),
            createdAt: now - const Duration(minutes: 30).inMilliseconds,
            updatedAt: now,
          ),
        );
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.read(pendingFocusNextProvider.notifier).set('break');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final session = await repo.currentSession();
    expect(session, isNotNull);
    expect(session!.id, isNot('expired-focus'));
    expect(session.phase, 'break');
    expect(container.read(pendingFocusNextProvider), isNull);

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('start and stop mirror the focus alarm in alarms_index', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pump(const Duration(milliseconds: 100));
    final start = find.byIcon(Icons.play_arrow);
    expect(start, findsOneWidget);
    await tester.tap(start);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final session = await repo.currentSession();
    expect(session, isNotNull);
    final current = session!;
    final scheduled = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.equals(current.id))).getSingle();
    expect(scheduled.id, current.id);
    expect(scheduled.sourceType, 'focus');
    expect(scheduled.state, 'scheduled');
    expect(scheduled.kind, 'alarm');
    expect(scheduled.fireAtUtc, current.targetEndUtc);
    expect(scheduled.phase, current.phase ?? 'focus');
    expect(scheduled.body, isNotNull);
    expect(scheduled.body, isNotEmpty);
    expect(scheduled.title, isNotNull);

    await tester.tap(find.text('Finish'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Stop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final cancelled = await (db.select(
      db.alarmsIndex,
    )..where((a) => a.sourceId.equals(current.id))).getSingle();
    expect(cancelled.state, 'cancelled');
    expect(await repo.currentSession(), isNull);

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('running focus shows linked habit live goal progress', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Deep work',
      startDate: habitDateKey(DateTime.now()),
      goalAmount: 10,
      unit: 'min',
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'linked',
            habitId: Value(habitId),
            startUtc: now - 5 * 60000,
            targetEndUtc: Value(now + 20 * 60000),
            phase: const Value('focus'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Deep work'), findsOneWidget);
    final progress = tester.widget<Text>(
      find.textContaining(RegExp(r'\d+\.\d%')),
    );
    final pct = double.parse(
      RegExp(r'(\d+\.\d)%').firstMatch(progress.data!)!.group(1)!,
    );
    expect(pct, greaterThanOrEqualTo(49.5));
    expect(pct, lessThan(52.0));
    expect(find.textContaining('/ 10 min'), findsOneWidget);
    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('finishing focus credits minute progress and undo restores it', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Run',
      startDate: habitDateKey(DateTime.now()),
      goalAmount: 10,
      unit: 'min',
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'credit',
            habitId: Value(habitId),
            startUtc: now - 6 * 60000,
            targetEndUtc: Value(now + 19 * 60000),
            phase: const Value('focus'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Finish'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Stop'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final today = habitDateKey(DateTime.now());
    var log = await habits.logFor(habitId, today);
    expect(log?.amount, 6);
    expect(log?.done, isFalse);

    await tester.tap(find.text('Undo'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    log = await habits.logFor(habitId, today);
    expect(log?.amount, 0);
    expect(log?.done, isFalse);

    await tester.pumpWidget(Container());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
  });

  testWidgets('finishing a break does not credit the linked habit', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final habits = HabitRepository(db);
    final habitId = await habits.createHabit(
      name: 'Run',
      startDate: habitDateKey(DateTime.now()),
      goalAmount: 10,
      unit: 'min',
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'break',
            habitId: Value(habitId),
            startUtc: now - 6 * 60000,
            targetEndUtc: Value(now + 4 * 60000),
            phase: const Value('break'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Finish'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Stop'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final today = habitDateKey(DateTime.now());
    expect(await habits.logFor(habitId, today), isNull);
    expect(find.textContaining('Credited'), findsNothing);

    await tester.pumpWidget(Container());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
  });

  testWidgets('pause finishes the segment and resume keeps the remainder', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'paused',
            startUtc: now - const Duration(minutes: 5).inMilliseconds,
            targetEndUtc: Value(
              now + const Duration(minutes: 20).inMilliseconds,
            ),
            phase: const Value('focus'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Pause'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(await repo.currentSession(), isNull);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.textContaining('left'), findsOneWidget);

    await tester.tap(find.text('Resume'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final resumed = await repo.currentSession();
    expect(resumed, isNotNull);
    expect(resumed!.phase, 'focus');
    final remaining = resumed.targetEndUtc! - resumed.startUtc;
    expect(
      remaining,
      closeTo(const Duration(minutes: 20).inMilliseconds, 2000),
    );

    await tester.pumpWidget(Container());
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  });

  testWidgets('setup shows clock for focus, break, and stopwatch modes', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Default focus mode shows a countdown clock.
    expect(find.byType(FocusTimeFace), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Focus time remaining: 25:00')),
      findsOneWidget,
    );

    await tester.tap(find.text('Break'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(FocusTimeFace), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Focus time remaining: 05:00')),
      findsOneWidget,
    );

    await tester.tap(find.text('Stopwatch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(FocusTimeFace), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Focus elapsed time: 00:00')),
      findsOneWidget,
    );

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('running break session shows clock', (WidgetTester tester) async {
    _mockPlatformChannels();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            id: 'break-running',
            startUtc: now - const Duration(minutes: 1).inMilliseconds,
            targetEndUtc: Value(
              now + const Duration(minutes: 4).inMilliseconds,
            ),
            phase: const Value('break'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(FocusTimeFace), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Focus time remaining')),
      findsOneWidget,
    );

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('start to running state cross-fades and back', (tester) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await settle(tester);

    final switcher = find.byType(AppAnimatedSwitcher);
    expect(switcher, findsOneWidget);
    expect(
      tester.widget<AppAnimatedSwitcher>(switcher).child.key,
      const ValueKey<String>('focus-start'),
    );

    // Drive the repository instead of tapping Start: the real tap awaits
    // alarm prerequisites, platform channels and DND settings, which can keep
    // a bounded test waiting. _refresh(ref) after the tap invalidates this
    // same provider, so the switcher transition is identical.
    final id = await repo.startSession(durationMin: 25);
    final runningKey = ValueKey<String>('focus-running-$id');
    container.invalidate(currentFocusSessionProvider);
    for (var i = 0; i < 5; i++) {
      await tester.pump(Duration.zero);
      if (tester.widget<AppAnimatedSwitcher>(switcher).child.key ==
          runningKey) {
        break;
      }
    }
    expect(tester.widget<AppAnimatedSwitcher>(switcher).child.key, runningKey);

    // Sample the cross-fade while both children are still in the tree.
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey<String>('focus-start')), findsOneWidget);
    expect(find.byKey(runningKey), findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('focus-start')), findsNothing);

    // Toggling back to the start state cross-fades the other way.
    await repo.finishSession(id);
    container.invalidate(currentFocusSessionProvider);
    for (var i = 0; i < 5; i++) {
      await tester.pump(Duration.zero);
      if (tester.widget<AppAnimatedSwitcher>(switcher).child.key ==
          const ValueKey<String>('focus-start')) {
        break;
      }
    }
    expect(
      tester.widget<AppAnimatedSwitcher>(switcher).child.key,
      const ValueKey<String>('focus-start'),
    );
    await settle(tester);
    expect(await repo.currentSession(), isNull);

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets(
    'reduced motion shows focus state instantly with no pending frames',
    (WidgetTester tester) async {
      _mockPlatformChannels();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.focusSessions)
          .insert(
            FocusSessionsCompanion.insert(
              id: 'rm-running',
              startUtc: now - const Duration(minutes: 1).inMilliseconds,
              targetEndUtc: Value(
                now + const Duration(minutes: 24).inMilliseconds,
              ),
              phase: const Value('focus'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: FocusScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Finish'), findsOneWidget);
      expect(find.byType(FocusTimeFace), findsOneWidget);
      // No pending animation frames from motion primitives.
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(Container());
      await settle(tester);
    },
  );

  testWidgets('keep screen on reverts and reports platform failure', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels(failWakelock: true);
    final repo = FocusRepository(db);
    await repo.startSession(durationMin: 25);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final chip = find.widgetWithText(AppFilterChip, 'Keep screen on');
    expect(tester.widget<AppFilterChip>(chip).selected, isFalse);

    await tester.tap(chip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<AppFilterChip>(chip).selected, isFalse);
    expect(
      find.text('Keep screen on is not supported on this device.'),
      findsOneWidget,
    );

    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('keep screen on actions fit a 600px viewport', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = FocusRepository(db);
    await repo.startSession(durationMin: 25);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Keep screen on'), findsOneWidget);
    final finish = find.text('Finish');
    expect(finish, findsOneWidget);
    expect(tester.getCenter(finish).dy, lessThan(600));
    await tester.tap(finish);
    await tester.pump();
    expect(find.text('Stop'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pumpWidget(Container());
    await settle(tester);
  });

  testWidgets('running focus keep screen on chip toggles', (
    WidgetTester tester,
  ) async {
    _mockPlatformChannels();
    final repo = FocusRepository(db);
    await repo.startSession(durationMin: 25);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: FocusScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final chip = find.widgetWithText(AppFilterChip, 'Keep screen on');
    expect(chip, findsOneWidget);
    expect(tester.widget<AppFilterChip>(chip).selected, isTrue);

    await tester.tap(chip);
    await tester.pump();
    expect(tester.widget<AppFilterChip>(chip).selected, isFalse);

    await tester.tap(chip);
    await tester.pump();
    expect(tester.widget<AppFilterChip>(chip).selected, isTrue);

    await tester.pumpWidget(Container());
    await settle(tester);
  });
}
