import 'package:drift/drift.dart' hide Column;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/focus/application/focus_providers.dart';
import 'package:ephemeron/features/focus/data/focus_goal_store.dart';
import 'package:ephemeron/features/focus/domain/focus_goal.dart';
import 'package:ephemeron/features/focus/presentation/focus_screen.dart';
import 'package:ephemeron/features/focus/presentation/focus_stats_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

Future<void> _pumpFocus(
  WidgetTester tester, {
  int todayMinutes = 0,
  int weekMinutes = 0,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        focusTodayMinutesProvider.overrideWith((ref) async => todayMinutes),
        focusWeekMinutesProvider.overrideWith(
          (ref) async => List<int>.filled(7, 0)..[6] = weekMinutes,
        ),
      ],
      child: const MaterialApp(home: FocusScreen()),
    ),
  );
  await settle(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await settle(tester);
}

void main() {
  setUp(() {
    db = newTestDb();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  tearDown(() => db.close());

  test(
    'focus goal storage defaults, updates and clears additive keys',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final store = FocusGoalStore(prefs);
      expect(store.read().dailyMinutes, 0);
      expect(store.read().weeklyMinutes, 0);

      await store.write(const FocusGoals(dailyMinutes: 45, weeklyMinutes: 300));
      expect(prefs.getInt(FocusGoalStore.dailyKey), 45);
      expect(prefs.getInt(FocusGoalStore.weeklyKey), 300);
      final reloaded = FocusGoalStore(prefs).read();
      expect(reloaded.dailyMinutes, 45);
      expect(reloaded.weeklyMinutes, 300);

      await store.write(const FocusGoals(dailyMinutes: 60));
      expect(prefs.getInt(FocusGoalStore.dailyKey), 60);
      expect(prefs.containsKey(FocusGoalStore.weeklyKey), isFalse);

      await store.write(const FocusGoals());
      expect(prefs.containsKey(FocusGoalStore.dailyKey), isFalse);
      expect(prefs.containsKey(FocusGoalStore.weeklyKey), isFalse);
      expect(store.read().isOff, isTrue);
    },
  );

  test('invalid stored focus goals fall back to off', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      FocusGoalStore.dailyKey: 'not-a-number',
      FocusGoalStore.weeklyKey: -20,
    });
    final prefs = await SharedPreferences.getInstance();
    expect(FocusGoalStore(prefs).read().isOff, isTrue);
  });

  test('focus goal progress is partial and capped at 100 percent', () {
    expect(focusGoalProgress(targetMinutes: 0, completedMinutes: 30), 0);
    expect(focusGoalProgress(targetMinutes: 40, completedMinutes: 10), 0.25);
    expect(focusGoalPercent(targetMinutes: 40, completedMinutes: 10), 25);
    expect(focusGoalProgress(targetMinutes: 10, completedMinutes: 45), 1.0);
    expect(focusGoalPercent(targetMinutes: 10, completedMinutes: 45), 100);
    expect(focusGoalProgress(targetMinutes: 10, completedMinutes: -1), 0);
  });

  testWidgets('Focus and stats show capped daily and weekly goal progress', (
    WidgetTester tester,
  ) async {
    try {
      SharedPreferences.setMockInitialValues(<String, Object>{
        FocusGoalStore.dailyKey: 10,
        FocusGoalStore.weeklyKey: 100,
      });
      await _pumpFocus(tester, todayMinutes: 25, weekMinutes: 25);

      expect(find.text('Focus goals'), findsOneWidget);
      expect(find.text('25 / 10 min'), findsOneWidget);
      expect(find.text('25 / 100 min'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(const ValueKey('focus-goal-daily-progress')),
            )
            .value,
        1.0,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(const ValueKey('focus-goal-weekly-progress')),
            )
            .value,
        0.25,
      );

      await tester.tap(find.byTooltip('Monthly stats'));
      await settle(tester);
      final statsScreen = find.byType(FocusStatsScreen);
      expect(
        find.descendant(of: statsScreen, matching: find.text('Focus goals')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: statsScreen, matching: find.text('25 / 10 min')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.descendant(
                of: statsScreen,
                matching: find.byKey(
                  const ValueKey('focus-goal-daily-progress'),
                ),
              ),
            )
            .value,
        1.0,
      );
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('goal editor saves both targets and has a clear off state', (
    WidgetTester tester,
  ) async {
    try {
      await _pumpFocus(tester);
      expect(
        find.text('Goals are off. Set a daily or weekly target.'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Edit focus goals'));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('focus-goal-daily-input')),
        '45',
      );
      await tester.enterText(
        find.byKey(const ValueKey('focus-goal-weekly-input')),
        '300',
      );
      await tester.tap(find.text('Save'));
      await settle(tester);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(FocusGoalStore.dailyKey), 45);
      expect(prefs.getInt(FocusGoalStore.weeklyKey), 300);
      expect(find.text('0 / 45 min'), findsOneWidget);
      expect(find.text('0 / 300 min'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit focus goals'));
      await settle(tester);
      await tester.tap(find.text('Turn off goals'));
      await settle(tester);
      expect(prefs.containsKey(FocusGoalStore.dailyKey), isFalse);
      expect(prefs.containsKey(FocusGoalStore.weeklyKey), isFalse);
      expect(
        find.text('Goals are off. Set a daily or weekly target.'),
        findsOneWidget,
      );
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('routine launcher chooses active sections and logs completion', (
    WidgetTester tester,
  ) async {
    try {
      final habits = HabitRepository(db);
      final morning = await habits.createSection('Morning');
      final evening = await habits.createSection('Evening');
      await habits.createSection('Empty');
      await habits.createHabit(
        name: 'Read',
        sectionId: morning,
        goalAmount: 3,
        unit: 'count',
      );
      await habits.createHabit(name: 'Walk', sectionId: morning);
      final archivedId = await habits.createHabit(
        name: 'Archived habit',
        sectionId: morning,
      );
      await habits.archiveHabit(archivedId, true);
      final stretchId = await habits.createHabit(
        name: 'Stretch',
        sectionId: evening,
        goalAmount: 3,
        unit: 'count',
      );
      await habits.createHabit(name: 'No section');

      await _pumpFocus(tester);
      final openRoutine = find.text('Open routine');
      await tester.scrollUntilVisible(
        openRoutine,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(openRoutine);
      await settle(tester);
      expect(find.text('Read'), findsOneWidget);
      expect(find.text('Walk'), findsOneWidget);
      expect(find.text('Archived habit'), findsNothing);
      expect(find.text('No section'), findsNothing);
      expect(find.text('Empty'), findsNothing);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await settle(tester);
      await tester.tap(find.text('Evening').last);
      await settle(tester);
      expect(find.text('Stretch'), findsOneWidget);
      expect(find.text('Read'), findsNothing);

      final tile = find.widgetWithText(CheckboxListTile, 'Stretch');
      await tester.ensureVisible(tile);
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(Checkbox)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final today = habitDateKey(DateTime.now());
      var log = await habits.logFor(stretchId, today);
      expect(log?.done, isTrue);
      expect(log?.amount, 3);

      await tester.tap(
        find.descendant(of: tile, matching: find.byType(Checkbox)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      log = await habits.logFor(stretchId, today);
      expect(log?.done, isFalse);
      expect(log?.amount, 0);
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('completed time habit credits daily and weekly goals once', (
    WidgetTester tester,
  ) async {
    try {
      SharedPreferences.setMockInitialValues(<String, Object>{
        FocusGoalStore.dailyKey: 40,
        FocusGoalStore.weeklyKey: 200,
      });
      final habits = HabitRepository(db);
      final habitId = await habits.createHabit(
        name: 'Meditate',
        goalAmount: 25,
        unit: 'minutes',
      );
      final today = habitDateKey(DateTime.now());
      await habits.logDone(habitId, today);

      // 10 focus minutes plus the 25-minute completed habit, no link yet.
      await _pumpFocus(tester, todayMinutes: 10, weekMinutes: 10);
      expect(find.text('35 / 40 min'), findsOneWidget);
      expect(find.text('35 / 200 min'), findsOneWidget);

      // A linked 10-minute focus session already counts inside the focus
      // totals, so the habit credit drops to 15 instead of counting twice.
      final focusRepo = FocusRepository(db);
      final sessionId = await focusRepo.startSession(
        habitId: habitId,
        durationMin: 10,
        phase: 'focus',
      );
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      final startUtc = noon.toUtc().millisecondsSinceEpoch;
      await (db.update(
        db.focusSessions,
      )..where((t) => t.id.equals(sessionId))).write(
        FocusSessionsCompanion(
          startUtc: Value(startUtc),
          endUtc: Value(startUtc + 10 * 60000),
        ),
      );
      await settle(tester);
      expect(find.text('25 / 40 min'), findsOneWidget);
      expect(find.text('25 / 200 min'), findsOneWidget);

      // Unchecking the habit removes its credit entirely.
      await habits.setDone(habitId, today, false);
      await settle(tester);
      expect(find.text('10 / 40 min'), findsOneWidget);
      expect(find.text('10 / 200 min'), findsOneWidget);
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('skipped time habit contributes no goal credit', (
    WidgetTester tester,
  ) async {
    try {
      SharedPreferences.setMockInitialValues(<String, Object>{
        FocusGoalStore.dailyKey: 40,
        FocusGoalStore.weeklyKey: 200,
      });
      final habits = HabitRepository(db);
      final habitId = await habits.createHabit(
        name: 'Meditate',
        goalAmount: 25,
        unit: 'minutes',
      );
      final today = habitDateKey(DateTime.now());
      await habits.logDone(habitId, today);
      await habits.setSkipped(habitId, today, true);
      // Skipping preserves the done row but must still credit zero.
      final log = await habits.logFor(habitId, today);
      expect(log?.done, isTrue);
      expect(log?.amount, 25);

      await _pumpFocus(tester, todayMinutes: 10, weekMinutes: 10);
      expect(find.text('10 / 40 min'), findsOneWidget);
      expect(find.text('10 / 200 min'), findsOneWidget);
    } finally {
      await _unmount(tester);
    }
  });
}
