import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/services/headless_widget_push.dart';
import 'package:ephemeron/data/services/home_widget_data_binder.dart';
import 'package:ephemeron/data/services/home_widget_service.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'binder habits pushes summary, list, streak, completion, heatmap',
    () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final todayKey = _key(today);
      final yesterdayKey = _key(today.subtract(const Duration(days: 1)));

      SharedPreferences.setMockInitialValues({
        'habit_widget_theme': 'dark',
        'habit_widget_completion_window': 30,
        'widget_config_HabitStreakWidgetProvider': 'h1',
        'widget_config_HabitCompletionRateWidgetProvider': 'h1',
        'widget_config_HabitHeatmapWidgetProvider': 'h1',
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final svc = _FakeWidgetService();
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          homeWidgetServiceProvider.overrideWithValue(svc),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final repo = container.read(habitRepositoryProvider);
      final h1 = await repo.createHabit(
        name: 'A habit',
        frequency: 'daily',
        startDate: _key(today.subtract(const Duration(days: 40))),
      );
      final h2 = await repo.createHabit(
        name: 'B habit',
        frequency: 'daily',
        startDate: _key(today.subtract(const Duration(days: 40))),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('widget_config_HabitStreakWidgetProvider', h1);
      await prefs.setString(
        'widget_config_HabitCompletionRateWidgetProvider',
        h1,
      );
      await prefs.setString('widget_config_HabitHeatmapWidgetProvider', h1);

      await repo.logDone(h1, todayKey);
      await repo.logDone(h1, yesterdayKey);
      await repo.logDone(h2, todayKey);

      await container.read(homeWidgetDataBinderProvider).refreshAll();

      expect(svc.byPrefix['habits_today_title'], 'Habits today');
      expect(svc.byPrefix['habits_today_body'], '2 of 2 done');
      expect(svc.byPrefix['habits_today_count'], '2/2');
      expect(svc.byPrefix['habits_today_progress'], '100');
      expect(svc.byPrefix['habits_today_subtitle'], 'Done today');
      expect(svc.byPrefix['habits_today_theme'], 'dark');

      final items = svc.collections['habits_today_collection_items'];
      expect(items, isNotNull);
      expect(items!, contains('"id":"$h1"'));
      expect(items, contains('"title":"A habit"'));
      expect(items, contains('"done":"1"'));

      expect(svc.byPrefix['habit_streak_title'], 'Streak');
      expect(svc.byPrefix['habit_streak_value'], '2 days');
      expect(svc.byPrefix['habit_streak_subtitle'], 'A habit · done today');
      expect(svc.byPrefix['habit_streak_theme'], 'dark');

      expect(svc.byPrefix['habit_completion_rate_title'], 'Completion');
      expect(
        svc.byPrefix['habit_completion_rate_subtitle'],
        'A habit · last 30 days',
      );
      expect(svc.byPrefix['habit_completion_rate_theme'], 'dark');
      expect(svc.byPrefix['habit_completion_rate_value'], isNotEmpty);

      expect(svc.byPrefix['habit_heatmap_title'], 'Heatmap');
      expect(svc.byPrefix['habit_heatmap_subtitle'], 'A habit');
      expect(svc.byPrefix['habit_heatmap_theme'], 'dark');
      final cells = svc.byPrefix['habit_heatmap_cells'];
      expect(cells, isNotNull);
      expect(cells!.length, 84);
      expect(cells.contains('1'), isTrue);
    },
  );

  test(
    'headless habit push computes summary, streak, completion, heatmap',
    () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterdayKey = _key(today.subtract(const Duration(days: 1)));

      SharedPreferences.setMockInitialValues({
        'habit_widget_theme': 'light',
        'habit_widget_completion_window': 7,
        'widget_config_HabitStreakWidgetProvider': '',
        'widget_config_HabitCompletionRateWidgetProvider': '',
        'widget_config_HabitHeatmapWidgetProvider': '',
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async => db.close());
      final repo = HabitRepository(db);
      final id = await repo.createHabit(
        name: 'Walk',
        frequency: 'daily',
        startDate: _key(today.subtract(const Duration(days: 10))),
      );
      await repo.logDone(id, yesterdayKey);

      // Should not throw; plugin calls are best-effort in tests.
      await pushHabitWidgets(db);
    },
  );
}

String _key(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _FakeWidgetService extends HomeWidgetService {
  final Map<String, String> byPrefix = <String, String>{};
  final Map<String, String> collections = <String, String>{};

  @override
  Future<void> updateByPrefix({
    required String keyPrefix,
    String? title,
    String? body,
    String? imagePath,
  }) async {
    if (title != null) byPrefix['${keyPrefix}_title'] = title;
    if (body != null) byPrefix['${keyPrefix}_body'] = body;
  }

  @override
  Future<void> setData(String keyPrefix, Map<String, String> values) async {
    for (final e in values.entries) {
      byPrefix['${keyPrefix}_${e.key}'] = e.value;
    }
  }

  @override
  Future<void> updateCollection({
    required String keyPrefix,
    required String provider,
    required List<Map<String, String>> items,
    String? title,
  }) async {
    if (title != null) byPrefix['${keyPrefix}_title'] = title;
    collections['${keyPrefix}_items'] = HomeWidgetService.encodeItems(items);
  }
}
