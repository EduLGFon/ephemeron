// Focus-minute targets are local preferences, not synced productivity data.
final class FocusGoals {
  const FocusGoals({int dailyMinutes = 0, int weeklyMinutes = 0})
    : dailyMinutes = dailyMinutes < 0
          ? 0
          : (dailyMinutes > maxDailyMinutes ? maxDailyMinutes : dailyMinutes),
      weeklyMinutes = weeklyMinutes < 0
          ? 0
          : (weeklyMinutes > maxWeeklyMinutes
                ? maxWeeklyMinutes
                : weeklyMinutes);

  static const maxDailyMinutes = 24 * 60;
  static const maxWeeklyMinutes = 7 * maxDailyMinutes;

  /// Zero means that goal is off.
  final int dailyMinutes;
  final int weeklyMinutes;

  bool get isOff => dailyMinutes == 0 && weeklyMinutes == 0;
}

/// Returns a bounded fraction for progress bars. Disabled goals have no
/// progress, and over-target minutes never exceed full completion.
double focusGoalProgress({
  required int targetMinutes,
  required int completedMinutes,
}) {
  if (targetMinutes <= 0 || completedMinutes <= 0) return 0;
  return (completedMinutes / targetMinutes).clamp(0.0, 1.0);
}

int focusGoalPercent({
  required int targetMinutes,
  required int completedMinutes,
}) {
  return (focusGoalProgress(
            targetMinutes: targetMinutes,
            completedMinutes: completedMinutes,
          ) *
          100)
      .round();
}
