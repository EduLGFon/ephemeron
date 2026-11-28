import 'package:shared_preferences/shared_preferences.dart';

import '../domain/focus_goal.dart';

/// Additive SharedPreferences storage for focus goals. Invalid legacy values
/// fail closed to the off state instead of blocking the Focus screen.
class FocusGoalStore {
  FocusGoalStore(this._prefs);

  static const dailyKey = 'focus.goal.daily_minutes';
  static const weeklyKey = 'focus.goal.weekly_minutes';

  final SharedPreferences _prefs;

  FocusGoals read() {
    return FocusGoals(
      dailyMinutes: _readMinutes(dailyKey, FocusGoals.maxDailyMinutes),
      weeklyMinutes: _readMinutes(weeklyKey, FocusGoals.maxWeeklyMinutes),
    );
  }

  int _readMinutes(String key, int max) {
    final value = _prefs.get(key);
    if (value is! int || value < 0 || value > max) return 0;
    return value;
  }

  Future<void> write(FocusGoals goals) async {
    final normalized = FocusGoals(
      dailyMinutes: goals.dailyMinutes,
      weeklyMinutes: goals.weeklyMinutes,
    );
    if (normalized.dailyMinutes == 0) {
      await _prefs.remove(dailyKey);
    } else {
      await _prefs.setInt(dailyKey, normalized.dailyMinutes);
    }
    if (normalized.weeklyMinutes == 0) {
      await _prefs.remove(weeklyKey);
    } else {
      await _prefs.setInt(weeklyKey, normalized.weeklyMinutes);
    }
  }
}
