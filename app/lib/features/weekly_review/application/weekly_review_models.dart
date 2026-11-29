import '../../../data/drift/app_database.dart';

class WeeklyReviewDayFocus {
  const WeeklyReviewDayFocus({required this.day, required this.minutes});

  final DateTime day;
  final int minutes;
}

class WeeklyReviewHabitCompliance {
  const WeeklyReviewHabitCompliance({
    required this.habitId,
    required this.name,
    required this.compliance7,
  });

  final String habitId;
  final String name;
  final double compliance7;
}

class WeeklyReviewSummary {
  const WeeklyReviewSummary({
    required this.windowStart,
    required this.windowEnd,
    required this.completedTasks,
    required this.habitCompliance,
    required this.focusByDay,
    required this.overdueTasks,
    required this.unscheduledTasks,
    required this.upcomingEvents,
  });

  final DateTime windowStart;
  final DateTime windowEnd;
  final List<Task> completedTasks;
  final List<WeeklyReviewHabitCompliance> habitCompliance;
  final List<WeeklyReviewDayFocus> focusByDay;
  final List<Task> overdueTasks;
  final List<Task> unscheduledTasks;
  final List<OccurrenceCacheData> upcomingEvents;

  int get completedCount => completedTasks.length;
  int get overdueCount => overdueTasks.length;
  int get unscheduledCount => unscheduledTasks.length;
  int get upcomingCount => upcomingEvents.length;

  int get totalFocusMinutes =>
      focusByDay.fold<int>(0, (sum, day) => sum + day.minutes);

  double get averageHabitCompliance {
    if (habitCompliance.isEmpty) return 0;
    final total = habitCompliance.fold<double>(
      0,
      (sum, item) => sum + item.compliance7,
    );
    return total / habitCompliance.length;
  }
}
