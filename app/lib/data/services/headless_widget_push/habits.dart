part of '../headless_widget_push.dart';

/// Re-reads habits and pushes habit widgets.
Future<void> pushHabitWidgets(AppDatabase db) async {
  try {
    final repo = HabitRepository(db);
    final habits = await repo.watchHabits(archived: false).first;
    final options = await _loadHabitWidgetOptionsHeadless();
    final theme = options.theme;
    final themeKey = theme.key;
    final paletteExtra = await headlessWidgetPaletteExtra(theme);
    final windowDays = options.completionWindowDays;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayKey = _habitDateKeyHeadless(today);

    final List<dynamic> scheduledToday = <dynamic>[];
    final Map<String, bool> todayDoneById = <String, bool>{};
    for (final dynamic h in habits) {
      final spec = repo.specOf(h);
      if (!_isHabitScheduledHeadless(spec, today)) continue;
      scheduledToday.add(h);
      final log = await repo.logFor(h.id as String, todayKey);
      todayDoneById[h.id as String] = _isHabitDoneHeadless(h, log);
    }

    await _pushHabitsTodaySummaryHeadless(
      themeKey: themeKey,
      paletteExtra: paletteExtra,
      scheduledToday: scheduledToday,
      todayDoneById: todayDoneById,
    );
    await _pushHabitsTodayCollectionHeadless(
      themeKey: themeKey,
      paletteExtra: paletteExtra,
      scheduledToday: scheduledToday,
      todayDoneById: todayDoneById,
    );
    await _pushHabitStreakHeadless(
      repo: repo,
      habits: habits,
      today: today,
      todayKey: todayKey,
      themeKey: themeKey,
      paletteExtra: paletteExtra,
      todayDoneById: todayDoneById,
    );
    await _pushHabitCompletionRateHeadless(
      repo: repo,
      habits: habits,
      todayKey: todayKey,
      themeKey: themeKey,
      paletteExtra: paletteExtra,
      windowDays: windowDays,
    );
    await _pushHabitHeatmapHeadless(
      repo: repo,
      habits: habits,
      today: today,
      todayKey: todayKey,
      themeKey: themeKey,
      paletteExtra: paletteExtra,
    );
  } catch (_) {}
}

Future<void> _pushHabitsTodaySummaryHeadless({
  required String themeKey,
  required Map<String, String> paletteExtra,
  required List<dynamic> scheduledToday,
  required Map<String, bool> todayDoneById,
}) async {
  final totalCount = scheduledToday.length;
  final doneCount = scheduledToday
      .where((dynamic h) => todayDoneById[h.id as String] == true)
      .length;
  final body = totalCount == 0
      ? 'No habits today.'
      : '$doneCount of $totalCount done';
  final progress = totalCount == 0
      ? 0
      : ((doneCount * 100) / totalCount).round().clamp(0, 100);
  await _push(
    'habits_today',
    'HabitsTodayWidgetProvider',
    'Habits today',
    body,
    extra: <String, String>{
      ...paletteExtra,
      'count': '$doneCount/$totalCount',
      'progress': '$progress',
      'theme': themeKey,
      'subtitle': totalCount == 0 ? 'No habits scheduled today' : 'Done today',
    },
  );
}

Future<void> _pushHabitsTodayCollectionHeadless({
  required String themeKey,
  required Map<String, String> paletteExtra,
  required List<dynamic> scheduledToday,
  required Map<String, bool> todayDoneById,
}) async {
  try {
    final items = scheduledToday
        .map(
          (dynamic h) => <String, String>{
            'id': h.id as String,
            'title': h.name as String,
            'done': todayDoneById[h.id as String] == true ? '1' : '0',
          },
        )
        .toList();
    await HomeWidget.saveWidgetData<String>(
      'habits_today_collection_items',
      encodeCollectionItems(items),
    );
    await HomeWidget.saveWidgetData<String>(
      'habits_today_collection_title',
      'Habits today',
    );
    await HomeWidget.saveWidgetData<String>(
      'habits_today_collection_theme',
      themeKey,
    );
    for (final entry in paletteExtra.entries) {
      await HomeWidget.saveWidgetData<String>(
        'habits_today_collection_${entry.key}',
        entry.value,
      );
    }
    await HomeWidget.updateWidget(
      androidName: 'HabitsTodayCollectionProvider',
      qualifiedAndroidName:
          'com.spotnik.ephemeron.HabitsTodayCollectionProvider',
    );
  } catch (_) {}
}

Future<void> _pushHabitStreakHeadless({
  required HabitRepository repo,
  required List<dynamic> habits,
  required DateTime today,
  required String todayKey,
  required String themeKey,
  required Map<String, String> paletteExtra,
  required Map<String, bool> todayDoneById,
}) async {
  final boundId = await readWidgetBinding('HabitStreakWidgetProvider');
  dynamic habit = _findHabitByIdHeadless(habits, boundId);
  habit ??= await _bestStreakHabitHeadless(repo, habits, todayKey);

  if (habit == null) {
    await _push(
      'habit_streak',
      'HabitStreakWidgetProvider',
      'Streak',
      'No habits.',
      extra: <String, String>{
        ...paletteExtra,
        'value': '0 days',
        'subtitle': 'No habits.',
        'progress': '',
        'theme': themeKey,
      },
    );
    return;
  }

  final ({int current, int best}) streak = await repo.streaks(
    habit.id as String,
    todayKey,
  );
  final int current = streak.current;
  final bool doneToday =
      todayDoneById[habit.id as String] ??
      _isHabitDoneHeadless(
        habit,
        await repo.logFor(habit.id as String, todayKey),
      );
  final status = doneToday ? 'done today' : 'not done today';
  final subtitle = '${habit.name} · $status';
  await _push(
    'habit_streak',
    'HabitStreakWidgetProvider',
    'Streak',
    subtitle,
    extra: <String, String>{
      ...paletteExtra,
      'value': _formatDaysHeadless(current),
      'subtitle': subtitle,
      'progress': '',
      'theme': themeKey,
    },
  );
}

Future<void> _pushHabitCompletionRateHeadless({
  required HabitRepository repo,
  required List<dynamic> habits,
  required String todayKey,
  required String themeKey,
  required Map<String, String> paletteExtra,
  required int windowDays,
}) async {
  final boundId = await readWidgetBinding('HabitCompletionRateWidgetProvider');
  final dynamic boundHabit = _findHabitByIdHeadless(habits, boundId);
  final windowLabel = 'last $windowDays days';

  double ratio;
  String subtitle;
  if (boundHabit != null) {
    final stats = await repo
        .watchHabitStats(boundHabit.id as String, todayKey)
        .first;
    ratio = stats == null
        ? 0.0
        : (windowDays == 30 ? stats.compliance30 : stats.compliance7);
    subtitle = '${boundHabit.name} · $windowLabel';
  } else if (habits.isEmpty) {
    ratio = 0.0;
    subtitle = 'No habits.';
  } else {
    var sum = 0.0;
    var count = 0;
    for (final dynamic h in habits) {
      final stats = await repo.watchHabitStats(h.id as String, todayKey).first;
      if (stats == null) continue;
      sum += windowDays == 30 ? stats.compliance30 : stats.compliance7;
      count++;
    }
    ratio = count == 0 ? 0.0 : sum / count;
    subtitle = 'All habits · $windowLabel';
  }

  final percent = _formatCompliancePercentHeadless(ratio);
  final progress = (ratio.clamp(0.0, 1.0) * 100).round().clamp(0, 100);
  await _push(
    'habit_completion_rate',
    'HabitCompletionRateWidgetProvider',
    'Completion',
    percent,
    extra: <String, String>{
      ...paletteExtra,
      'value': percent,
      'subtitle': subtitle,
      'progress': '$progress',
      'theme': themeKey,
    },
  );
}

Future<void> _pushHabitHeatmapHeadless({
  required HabitRepository repo,
  required List<dynamic> habits,
  required DateTime today,
  required String todayKey,
  required String themeKey,
  required Map<String, String> paletteExtra,
}) async {
  final boundId =
      await readWidgetBinding('HabitHeatmapWidgetProvider') ??
      await readWidgetBinding('HabitStreakWidgetProvider');
  dynamic habit = _findHabitByIdHeadless(habits, boundId);
  habit ??= habits.isEmpty ? null : habits.first;

  String subtitle;
  String cells;
  if (habit == null) {
    subtitle = 'No habits.';
    cells = '0' * 84;
  } else {
    subtitle = habit.name as String;
    final logs = await repo.watchLogs(habit.id as String).first;
    cells = _buildHeatmapCellsHeadless(
      habit: habit,
      logs: logs as List<dynamic>,
      today: today,
    );
  }

  await _push(
    'habit_heatmap',
    'HabitHeatmapWidgetProvider',
    'Heatmap',
    subtitle,
    extra: <String, String>{
      ...paletteExtra,
      'subtitle': subtitle,
      'cells': cells,
      'theme': themeKey,
    },
  );
}

class _HabitWidgetOptionsSnapshotHeadless {
  const _HabitWidgetOptionsSnapshotHeadless({
    required this.theme,
    required this.completionWindowDays,
  });
  final WidgetSurfaceTheme theme;
  final int completionWindowDays;
}

Future<_HabitWidgetOptionsSnapshotHeadless>
_loadHabitWidgetOptionsHeadless() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final rawTheme = prefs.getString('habit_widget_theme');
    final theme = WidgetSurfaceTheme.parse(rawTheme);
    final rawWindow = prefs.getInt('habit_widget_completion_window') ?? 7;
    final window = rawWindow == 30 ? 30 : 7;
    return _HabitWidgetOptionsSnapshotHeadless(
      theme: theme,
      completionWindowDays: window,
    );
  } catch (_) {
    return const _HabitWidgetOptionsSnapshotHeadless(
      theme: WidgetSurfaceTheme.app,
      completionWindowDays: 7,
    );
  }
}

dynamic _findHabitByIdHeadless(List<dynamic> habits, String? id) {
  if (id == null || id.isEmpty) return null;
  for (final dynamic h in habits) {
    if (h.id == id) return h;
  }
  return null;
}

Future<dynamic> _bestStreakHabitHeadless(
  HabitRepository repo,
  List<dynamic> habits,
  String todayKey,
) async {
  dynamic best;
  var bestCurrent = -1;
  for (final dynamic h in habits) {
    final ({int current, int best}) s = await repo.streaks(
      h.id as String,
      todayKey,
    );
    final int current = s.current;
    if (best == null ||
        current > bestCurrent ||
        (current == bestCurrent &&
            (h.name as String).compareTo(best.name as String) < 0)) {
      best = h;
      bestCurrent = current;
    }
  }
  return best;
}

bool _isHabitDoneHeadless(dynamic habit, dynamic log) {
  if (log == null) return false;
  if (log.done == true) return true;
  final double goal = (habit.goalAmount as double?) ?? 0;
  return goal > 0 && (log.amount as double) >= goal;
}

String _formatDaysHeadless(int n) => n == 1 ? '1 day' : '$n days';

String _formatCompliancePercentHeadless(double ratio) {
  final pct = (ratio.clamp(0.0, 1.0) * 100).round();
  return '$pct%';
}

String _buildHeatmapCellsHeadless({
  required dynamic habit,
  required List<dynamic> logs,
  required DateTime today,
}) {
  final todayDate = DateTime(today.year, today.month, today.day);
  final todayMonday = DateTime(
    todayDate.year,
    todayDate.month,
    todayDate.day - ((todayDate.weekday - 1) % 7),
  );
  final startMonday = todayMonday.subtract(const Duration(days: 7 * 11));
  final byDay = <String, dynamic>{};
  for (final dynamic l in logs) {
    byDay[l.dayKey as String] = l;
  }
  final double goal = (habit.goalAmount as double?) ?? 0;
  final buf = StringBuffer();
  for (var col = 0; col < 12; col++) {
    for (var row = 0; row < 7; row++) {
      final day = DateTime(
        startMonday.year,
        startMonday.month,
        startMonday.day + col * 7 + row,
      );
      if (day.isAfter(todayDate)) {
        buf.write('0');
        continue;
      }
      final key = _habitDateKeyHeadless(day);
      final log = byDay[key];
      final done =
          log != null &&
          (log.done == true || (goal > 0 && (log.amount as double) >= goal));
      buf.write(done ? '1' : '0');
    }
  }
  return buf.toString();
}

String _habitDateKeyHeadless(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime _parseDateKeyHeadless(String key) {
  final p = key.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

bool _isHabitScheduledHeadless(dynamic spec, DateTime day) {
  final String? startDate = spec.startDate as String?;
  final DateTime? start = startDate == null
      ? null
      : _parseDateKeyHeadless(startDate);
  if (start != null && day.isBefore(start)) return false;
  final String frequency = spec.frequency as String;
  switch (frequency) {
    case 'weekdays':
      final int weekdaysMask = spec.weekdaysMask as int;
      return (weekdaysMask & (1 << ((day.weekday - 1) % 7))) != 0;
    case 'interval':
      final int intervalDays = spec.intervalDays as int;
      if (intervalDays < 1 || startDate == null) return true;
      return day.difference(start!).inDays % intervalDays == 0;
    case 'weekly':
      return true;
    default:
      return true;
  }
}
