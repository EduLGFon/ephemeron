import 'package:ephemeron/features/settings/presentation/home_widgets_screen.dart';
import 'package:ephemeron/features/settings/presentation/widget_setup_dialogs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      ProviderScope(child: MaterialApp(home: const HomeWidgetsScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Home-screen widgets'), findsOneWidget);
    expect(find.text('Month calendar'), findsOneWidget);
  });
}
