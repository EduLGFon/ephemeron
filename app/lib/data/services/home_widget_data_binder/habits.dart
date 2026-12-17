part of '../home_widget_data_binder.dart';

extension HomeWidgetDataBinderHabits on HomeWidgetDataBinder {
  Future<void> _refreshHabits() async {
    try {
      final repo = ref.read(habitRepositoryProvider);
      final habits = await repo.watchHabits(archived: false).first;
      final options = await _loadHabitWidgetOptions();
      final theme = options.theme;
      final themeKey = theme.key;
      final paletteExtra = await widgetPaletteExtra(theme);
      final windowDays = options.completionWindowDays;

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final todayKey = habitDateKey(today);

      final List<dynamic> scheduledToday = <dynamic>[];
      final todayDoneById = <String, bool>{};
      for (final dynamic h in habits) {
        final spec = repo.specOf(h);
        if (!_isHabitScheduled(spec, today)) continue;
        scheduledToday.add(h);
        final log = await repo.logFor(h.id, todayKey);
        todayDoneById[h.id] = _isHabitDone(h, log);
      }

      final doneCount = scheduledToday
          .where((h) => todayDoneById[h.id] == true)
          .length;
      final totalCount = scheduledToday.length;

      await _refreshHabitsTodaySummary(
        themeKey: themeKey,
        paletteExtra: paletteExtra,
        doneCount: doneCount,
        totalCount: totalCount,
      );
      await _refreshHabitsTodayCollection(
        themeKey: themeKey,
        paletteExtra: paletteExtra,
        scheduledToday: scheduledToday,
        todayDoneById: todayDoneById,
      );
      await _refreshHabitStreak(
        repo: repo,
        habits: habits,
        today: today,
        todayKey: todayKey,
        themeKey: themeKey,
        paletteExtra: paletteExtra,
        todayDoneById: todayDoneById,
      );
      await _refreshHabitCompletionRate(
        repo: repo,
        habits: habits,
        todayKey: todayKey,
        themeKey: themeKey,
        paletteExtra: paletteExtra,
        windowDays: windowDays,
      );
      await _refreshHabitHeatmap(
        repo: repo,
        habits: habits,
        today: today,
        todayKey: todayKey,
        themeKey: themeKey,
        paletteExtra: paletteExtra,
      );
    } catch (_) {}
  }

  Future<void> _refreshHabitsTodaySummary({
    required String themeKey,
    required Map<String, String> paletteExtra,
    required int doneCount,
    required int totalCount,
  }) async {
    final body = totalCount == 0
        ? 'No habits today.'
        : '$doneCount of $totalCount done';
    final progress = totalCount == 0
        ? 0
        : ((doneCount * 100) / totalCount).round().clamp(0, 100);
    await _svc.setData('habits_today', {
      ...paletteExtra,
      'count': '$doneCount/$totalCount',
      'progress': '$progress',
      'theme': themeKey,
      'subtitle': totalCount == 0 ? 'No habits scheduled today' : 'Done today',
    });
    await _svc.updateByPrefix(
      keyPrefix: 'habits_today',
      title: 'Habits today',
      body: body,
    );
    _mark('habits_today');
  }

  Future<void> _refreshHabitsTodayCollection({
    required String themeKey,
    required Map<String, String> paletteExtra,
    required List<dynamic> scheduledToday,
    required Map<String, bool> todayDoneById,
  }) async {
    final items = scheduledToday
        .map(
          (dynamic h) => <String, String>{
            'id': h.id,
            'title': h.name,
            'done': todayDoneById[h.id] == true ? '1' : '0',
          },
        )
        .toList();
    await _svc.updateCollection(
      keyPrefix: 'habits_today_collection',
      provider: 'HabitsTodayCollectionProvider',
      title: 'Habits today',
      items: items,
    );
    await _svc.setData('habits_today_collection', {
      ...paletteExtra,
      'theme': themeKey,
    });
    _mark('habits_today_collection');
  }

  Future<void> _refreshHabitStreak({
    required dynamic repo,
    required List<dynamic> habits,
    required DateTime today,
    required String todayKey,
    required String themeKey,
    required Map<String, String> paletteExtra,
    required Map<String, bool> todayDoneById,
  }) async {
    final boundId = await _config('HabitStreakWidgetProvider');
    dynamic habit = _findHabitById(habits, boundId);
    habit ??= await _bestStreakHabit(repo, habits, todayKey);

    if (habit == null) {
      await _svc.setData('habit_streak', {
        ...paletteExtra,
        'value': '0 days',
        'subtitle': 'No habits.',
        'progress': '',
        'theme': themeKey,
      });
      await _svc.updateByPrefix(
        keyPrefix: 'habit_streak',
        title: 'Streak',
        body: 'No habits.',
      );
      _mark('habit_streak');
      return;
    }

    final streak = await repo.streaks(habit.id, todayKey);
    final current = streak.current;
    final doneToday =
        todayDoneById[habit.id] ??
        await _isDoneToday(repo, habit, today, todayKey);
    final status = doneToday ? 'done today' : 'not done today';
    final subtitle = '${habit.name} · $status';
    final body = subtitle;
    await _svc.setData('habit_streak', {
      ...paletteExtra,
      'value': _formatDays(current),
      'subtitle': subtitle,
      'progress': '',
      'theme': themeKey,
    });
    await _svc.updateByPrefix(
      keyPrefix: 'habit_streak',
      title: 'Streak',
      body: body,
    );
    _mark('habit_streak');
  }

  Future<void> _refreshHabitCompletionRate({
    required dynamic repo,
    required List<dynamic> habits,
    required String todayKey,
    required String themeKey,
    required Map<String, String> paletteExtra,
    required int windowDays,
  }) async {
    final boundId = await _config('HabitCompletionRateWidgetProvider');
    final boundHabit = _findHabitById(habits, boundId);
    final windowLabel = 'last $windowDays days';

    double ratio;
    String subtitle;
    if (boundHabit != null) {
      final stats = await repo.watchHabitStats(boundHabit.id, todayKey).first;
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
        final stats = await repo.watchHabitStats(h.id, todayKey).first;
        if (stats == null) continue;
        sum += windowDays == 30 ? stats.compliance30 : stats.compliance7;
        count++;
      }
      ratio = count == 0 ? 0.0 : sum / count;
      subtitle = 'All habits · $windowLabel';
    }

    final percent = _formatCompliancePercent(ratio);
    final progress = (ratio.clamp(0.0, 1.0) * 100).round().clamp(0, 100);
    await _svc.setData('habit_completion_rate', {
      ...paletteExtra,
      'value': percent,
      'subtitle': subtitle,
      'progress': '$progress',
      'theme': themeKey,
    });
    await _svc.updateByPrefix(
      keyPrefix: 'habit_completion_rate',
      title: 'Completion',
      body: percent,
    );
    _mark('habit_completion_rate');
  }

  Future<void> _refreshHabitHeatmap({
    required dynamic repo,
    required List<dynamic> habits,
    required DateTime today,
    required String todayKey,
    required String themeKey,
    required Map<String, String> paletteExtra,
  }) async {
    final boundId =
        await _config('HabitHeatmapWidgetProvider') ??
        await _config('HabitStreakWidgetProvider');
    dynamic habit = _findHabitById(habits, boundId);
    habit ??= habits.isEmpty ? null : habits.first;

    String subtitle;
    String cells;
    if (habit == null) {
      subtitle = 'No habits.';
      cells = '0' * 84;
    } else {
      subtitle = habit.name;
      final logs = await repo.watchLogs(habit.id).first;
      cells = _buildHeatmapCells(habit: habit, logs: logs, today: today);
    }

    await _svc.setData('habit_heatmap', {
      ...paletteExtra,
      'subtitle': subtitle,
      'cells': cells,
      'theme': themeKey,
    });
    await _svc.updateByPrefix(
      keyPrefix: 'habit_heatmap',
      title: 'Heatmap',
      body: subtitle,
    );
    _mark('habit_heatmap');
  }
}

class _HabitWidgetOptionsSnapshot {
  const _HabitWidgetOptionsSnapshot({
    required this.theme,
    required this.completionWindowDays,
  });
  final WidgetSurfaceTheme theme;
  final int completionWindowDays;
}

Future<_HabitWidgetOptionsSnapshot> _loadHabitWidgetOptions() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final rawTheme = prefs.getString('habit_widget_theme');
    final theme = WidgetSurfaceTheme.parse(rawTheme);
    final rawWindow = prefs.getInt('habit_widget_completion_window') ?? 7;
    final window = rawWindow == 30 ? 30 : 7;
    return _HabitWidgetOptionsSnapshot(
      theme: theme,
      completionWindowDays: window,
    );
  } catch (_) {
    return const _HabitWidgetOptionsSnapshot(
      theme: WidgetSurfaceTheme.app,
      completionWindowDays: 7,
    );
  }
}

dynamic _findHabitById(List<dynamic> habits, String? id) {
  if (id == null || id.isEmpty) return null;
  for (final dynamic h in habits) {
    if (h.id == id) return h;
  }
  return null;
}

Future<dynamic> _bestStreakHabit(
  dynamic repo,
  List<dynamic> habits,
  String todayKey,
) async {
  dynamic best;
  var bestCurrent = -1;
  for (final dynamic h in habits) {
    final s = await repo.streaks(h.id, todayKey);
    if (best == null ||
        s.current > bestCurrent ||
        (s.current == bestCurrent && h.name.compareTo(best.name) < 0)) {
      best = h;
      bestCurrent = s.current;
    }
  }
  return best;
}

Future<bool> _isDoneToday(
  dynamic repo,
  dynamic habit,
  DateTime today,
  String todayKey,
) async {
  final log = await repo.logFor(habit.id, todayKey);
  return _isHabitDone(habit, log);
}

bool _isHabitDone(dynamic habit, dynamic log) {
  if (log == null) return false;
  if (log.done) return true;
  final goal = habit.goalAmount ?? 0;
  return goal > 0 && log.amount >= goal;
}

String _formatDays(int n) => n == 1 ? '1 day' : '$n days';

String _formatCompliancePercent(double ratio) {
  final pct = (ratio.clamp(0.0, 1.0) * 100).round();
  return '$pct%';
}

String _buildHeatmapCells({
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
    byDay[l.dayKey] = l;
  }
  final goal = habit.goalAmount ?? 0;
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
      final key = habitDateKey(day);
      final log = byDay[key];
      final done =
          log != null && (log.done || (goal > 0 && log.amount >= goal));
      buf.write(done ? '1' : '0');
    }
  }
  return buf.toString();
}

bool _isHabitScheduled(dynamic spec, DateTime day) {
  final String? startDate = spec.startDate as String?;
  final DateTime? start = startDate == null ? null : parseKey(startDate);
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
