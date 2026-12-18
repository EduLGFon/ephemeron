import 'dart:io';

import 'package:ephemeron/data/services/widget_config_store.dart';
import 'package:ephemeron/features/settings/presentation/widget_setup_dialogs.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/features/settings/presentation/home_widgets_screen.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProviderScope _scope(Widget child) {
  return ProviderScope(
    overrides: [
      taskListsProvider.overrideWith((ref) => Stream.value(const [])),
      habitsProvider.overrideWith((ref, archived) => Stream.value(const [])),
    ],
    child: child,
  );
}

Widget _host(Future<void> Function(BuildContext, WidgetRef) action) {
  return _scope(
    MaterialApp(
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => ElevatedButton(
            onPressed: () async {
              try {
                await action(context, ref);
              } catch (_) {
                // ignore
              }
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phase1 display names are friendly', () {
    expect(
      homeWidgetDisplayName('MonthCalendarWidgetProvider'),
      'Month calendar',
    );
    expect(homeWidgetDisplayName('MatrixWidgetProvider'), 'Matrix');
    expect(
      homeWidgetDisplayName('MatrixCountsWidgetProvider'),
      'Matrix counts',
    );
    expect(homeWidgetDisplayName('HabitsTodayWidgetProvider'), 'Habits today');
    expect(
      homeWidgetDisplayName('HabitsTodayCollectionProvider'),
      'Habits today list',
    );
    expect(homeWidgetDisplayName('HabitStreakWidgetProvider'), 'Habit streak');
    expect(
      homeWidgetDisplayName('HabitCompletionRateWidgetProvider'),
      'Habit completion',
    );
    expect(
      homeWidgetDisplayName('HabitHeatmapWidgetProvider'),
      'Habit heatmap',
    );
  });

  testWidgets('home widgets screen builds', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _scope(MaterialApp(home: const HomeWidgetsScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Home-screen widgets'), findsOneWidget);
    expect(find.text('Month calendar'), findsOneWidget);
    expect(
      find.text('Monthly calendar with events and agenda'),
      findsOneWidget,
    );
  });

  testWidgets('month setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        await HomeWidgetSetupDialogs.configureMonth(ctx, ref);
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('month_widget_theme'), 'app');
  });

  testWidgets('matrix setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        final store = await ref.read(widgetConfigStoreProvider.future);
        await HomeWidgetSetupDialogs.configureMatrix(
          ctx,
          ref,
          store,
          'MatrixWidgetProvider',
        );
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs2 = await SharedPreferences.getInstance();
    expect(prefs2.getString('matrix_widget_mode'), 'priority');
  });

  testWidgets('habits today setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        await HomeWidgetSetupDialogs.configureHabitsToday(ctx, ref);
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs3 = await SharedPreferences.getInstance();
    expect(prefs3.getString('habit_widget_theme'), 'app');
  });

  testWidgets('habit streak setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        final store = await ref.read(widgetConfigStoreProvider.future);
        await HomeWidgetSetupDialogs.configureHabitStreak(ctx, ref, store);
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs4 = await SharedPreferences.getInstance();
    expect(prefs4.getString('habit_widget_theme'), 'app');
  });

  testWidgets('habit completion setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        final store = await ref.read(widgetConfigStoreProvider.future);
        await HomeWidgetSetupDialogs.configureHabitCompletionRate(
          ctx,
          ref,
          store,
        );
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs5 = await SharedPreferences.getInstance();
    expect(prefs5.getInt('habit_widget_completion_window'), 7);
  });

  testWidgets('habit heatmap setup dialog saves', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      _host((ctx, ref) async {
        final store = await ref.read(widgetConfigStoreProvider.future);
        await HomeWidgetSetupDialogs.configureHabitHeatmap(ctx, ref, store);
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final prefs6 = await SharedPreferences.getInstance();
    expect(prefs6.getString('habit_widget_theme'), 'app');
  });
  test('app shell schedules widget refresh on settings change', () {
    final source = File('lib/app/shell/app_shell.dart').readAsStringSync();
    expect(
      source,
      contains("""ref.listen(
      settingsRepositoryProvider,
      (prev, next) => _scheduleWidgetRefresh(),
    );"""),
    );
  });
}
