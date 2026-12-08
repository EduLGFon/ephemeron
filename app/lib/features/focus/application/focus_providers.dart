import 'package:ephemeron/core/time/time.dart';
// Riverpod providers for focus. UI reads only from Drift streams;
// the running session is a Future invalidated on start/finish.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:async';

import '../../../core/db/db_provider.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/focus_repository.dart';
import '../../../data/repositories/habit_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/habits/date_key.dart';
import '../../settings/application/settings_providers.dart';
import '../data/focus_goal_store.dart';
import '../domain/focus_goal.dart';
import '../domain/focus_goal_credit.dart';

final focusRepositoryProvider = Provider<FocusRepository>((ref) {
  return FocusRepository(ref.watch(appDatabaseProvider));
});

final focusGoalStoreProvider = FutureProvider<FocusGoalStore>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  return FocusGoalStore(prefs);
});

final focusGoalsProvider =
    AsyncNotifierProvider<FocusGoalsNotifier, FocusGoals>(
      FocusGoalsNotifier.new,
    );

class FocusGoalsNotifier extends AsyncNotifier<FocusGoals> {
  @override
  Future<FocusGoals> build() async {
    final store = await ref.watch(focusGoalStoreProvider.future);
    return store.read();
  }

  Future<void> save(FocusGoals goals) async {
    final previous = state.value ?? const FocusGoals();
    state = AsyncData(goals);
    try {
      final store = await ref.read(focusGoalStoreProvider.future);
      await store.write(goals);
    } catch (_) {
      state = AsyncData(previous);
      rethrow;
    }
  }
}

final currentFocusSessionProvider = FutureProvider<FocusSession?>((ref) {
  return ref.watch(focusRepositoryProvider).currentSession();
});

final recentFocusSessionsProvider = StreamProvider<List<FocusSession>>((ref) {
  return ref.watch(focusRepositoryProvider).watchRecent();
});

int _dayStartUtc(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch;

final focusTodayMinutesProvider = FutureProvider<int>((ref) {
  final now = DateTime.now().toUtc();
  return ref
      .watch(focusRepositoryProvider)
      .totalFocusMinutes(
        _dayStartUtc(now),
        now.millisecondsSinceEpoch + msPerMinute,
      );
});

final breakTodayMinutesProvider = FutureProvider<int>((ref) {
  final now = DateTime.now().toUtc();
  return ref
      .watch(focusRepositoryProvider)
      .totalBreakMinutes(
        _dayStartUtc(now),
        now.millisecondsSinceEpoch + msPerMinute,
      );
});

/// Qualifying focus minutes per day for the last 7 days, oldest first.
final focusWeekMinutesProvider = FutureProvider<List<int>>((ref) async {
  final repo = ref.watch(focusRepositoryProvider);
  final now = DateTime.now().toUtc();
  final out = <int>[];
  for (var i = 6; i >= 0; i--) {
    final day = now.subtract(Duration(days: i));
    final start = _dayStartUtc(day);
    out.add(await repo.totalFocusMinutes(start, start + msPerDay));
  }
  return out;
});

/// Weekly goals use the same rolling seven-day window as the Focus chart.
final focusWeekTotalMinutesProvider = FutureProvider<int>((ref) async {
  final days = await ref.watch(focusWeekMinutesProvider.future);
  return days.fold<int>(0, (total, minutes) => total + minutes);
});

/// Break minutes per day for the last 7 days, oldest first.
final breakWeekMinutesProvider = FutureProvider<List<int>>((ref) async {
  final repo = ref.watch(focusRepositoryProvider);
  final now = DateTime.now().toUtc();
  final out = <int>[];
  for (var i = 6; i >= 0; i--) {
    final day = now.subtract(Duration(days: i));
    final start = _dayStartUtc(day);
    out.add(await repo.totalBreakMinutes(start, start + msPerDay));
  }
  return out;
});

List<int> _monthBuckets(
  DateTime month,
  List<FocusSession> sessions,
  int toUtc,
  bool Function(FocusSession s, int atUtc) include,
) {
  final daysInMonth = DateTime.utc(month.year, month.month + 1, 0).day;
  final out = List<int>.filled(daysInMonth, 0);
  final from = DateTime.utc(month.year, month.month, 1).millisecondsSinceEpoch;
  for (final s in sessions) {
    if (!include(s, toUtc)) continue;
    final start = s.startUtc.clamp(from, toUtc);
    final clampedEnd = (s.endUtc ?? toUtc).clamp(from, toUtc);
    if (clampedEnd <= start) continue;
    // Attribute clipped minutes to the start day (simple, documented).
    final day = DateTime.fromMillisecondsSinceEpoch(start, isUtc: true).day;
    out[day - 1] += ((clampedEnd - start) / msPerMinute).floor();
  }
  return out;
}

/// Qualifying focus minutes per day for [year]/[month], index 0 = day 1.
final focusMonthMinutesProvider = FutureProvider.family<List<int>, DateTime>((
  ref,
  month,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final from = DateTime.utc(month.year, month.month, 1).millisecondsSinceEpoch;
  final to = DateTime.utc(
    month.year,
    month.month + 1,
    1,
  ).millisecondsSinceEpoch;
  final sessions = await repo.sessionsInRange(from, to);
  return _monthBuckets(
    month,
    sessions,
    to,
    (s, at) => FocusRepository.isQualifyingFocusSession(s, atUtc: at),
  );
});

/// Break minutes per day for [year]/[month], index 0 = day 1.
final breakMonthMinutesProvider = FutureProvider.family<List<int>, DateTime>((
  ref,
  month,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final from = DateTime.utc(month.year, month.month, 1).millisecondsSinceEpoch;
  final to = DateTime.utc(
    month.year,
    month.month + 1,
    1,
  ).millisecondsSinceEpoch;
  final sessions = await repo.sessionsInRange(from, to);
  return _monthBuckets(
    month,
    sessions,
    to,
    (s, _) => FocusRepository.isBreakSession(s),
  );
});

/// Minutes grouped by a session key in the last 30 days.
/// Returns entries of (label, minutes) sorted desc, capped to 8 rows.
Future<List<(String, int)>> _groupMinutes(
  FocusRepository repo,
  String? Function(FocusSession s) keyOf,
  Map<String, String> labels,
  String fallback, {
  required bool Function(FocusSession s, int atUtc) include,
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final from = now - 30 * msPerDay;
  final sessions = await repo.sessionsInRange(from, now);
  final totals = <String, int>{};
  for (final s in sessions) {
    if (!include(s, now)) continue;
    final end = s.endUtc ?? now;
    if (end <= s.startUtc) continue;
    final key = keyOf(s) ?? fallback;
    totals[key] =
        (totals[key] ?? 0) + ((end - s.startUtc) / msPerMinute).floor();
  }
  final rows = [
    for (final e in totals.entries) (labels[e.key] ?? e.key, e.value),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  return rows.take(8).toList();
}

final focusStatsByTaskProvider = FutureProvider<List<(String, int)>>((
  ref,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final tasks = await ref.watch(linkableTasksProvider.future);
  final labels = {for (final t in tasks) t.id: t.title};
  return _groupMinutes(
    repo,
    (s) => s.taskId,
    labels,
    '(no task)',
    include: (s, at) => FocusRepository.isQualifyingFocusSession(s, atUtc: at),
  );
});

final breakStatsByTaskProvider = FutureProvider<List<(String, int)>>((
  ref,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final tasks = await ref.watch(linkableTasksProvider.future);
  final labels = {for (final t in tasks) t.id: t.title};
  return _groupMinutes(
    repo,
    (s) => s.taskId,
    labels,
    '(no task)',
    include: (s, _) => FocusRepository.isBreakSession(s),
  );
});

final focusStatsByHabitProvider = FutureProvider<List<(String, int)>>((
  ref,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final habits = await ref.watch(linkableHabitsProvider.future);
  final labels = {for (final h in habits) h.id: h.name};
  return _groupMinutes(
    repo,
    (s) => s.habitId,
    labels,
    '(no habit)',
    include: (s, at) => FocusRepository.isQualifyingFocusSession(s, atUtc: at),
  );
});

final breakStatsByHabitProvider = FutureProvider<List<(String, int)>>((
  ref,
) async {
  final repo = ref.watch(focusRepositoryProvider);
  final habits = await ref.watch(linkableHabitsProvider.future);
  final labels = {for (final h in habits) h.id: h.name};
  return _groupMinutes(
    repo,
    (s) => s.habitId,
    labels,
    '(no habit)',
    include: (s, _) => FocusRepository.isBreakSession(s),
  );
});

/// Minutes by time of day (local hour): morning 5-12, afternoon 12-18,
/// evening 18-23, night 23-5. Last 30 days.
FutureProvider<List<(String, int)>> _timeOfDayProvider(
  bool Function(FocusSession s, int atUtc) include,
) {
  return FutureProvider<List<(String, int)>>((ref) async {
    final repo = ref.watch(focusRepositoryProvider);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final sessions = await repo.sessionsInRange(now - 30 * msPerDay, now);
    final totals = <String, int>{
      'Morning': 0,
      'Afternoon': 0,
      'Evening': 0,
      'Night': 0,
    };
    for (final s in sessions) {
      if (!include(s, now)) continue;
      final end = s.endUtc ?? now;
      if (end <= s.startUtc) continue;
      final hour = DateTime.fromMillisecondsSinceEpoch(s.startUtc)
          .toLocal()
          .hour;
      final bucket = hour >= 5 && hour < 12
          ? 'Morning'
          : hour >= 12 && hour < 18
          ? 'Afternoon'
          : hour >= 18 && hour < 23
          ? 'Evening'
          : 'Night';
      totals[bucket] =
          totals[bucket]! + ((end - s.startUtc) / msPerMinute).floor();
    }
    return totals.entries.map((e) => (e.key, e.value)).toList();
  });
}

final focusStatsByTimeOfDayProvider = _timeOfDayProvider(
  (s, at) => FocusRepository.isQualifyingFocusSession(s, atUtc: at),
);

final breakStatsByTimeOfDayProvider = _timeOfDayProvider(
  (s, _) => FocusRepository.isBreakSession(s),
);

/// Injectable wall clock for the goal-day boundary. Tests override this to
/// freeze or advance the local date.
final focusGoalClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Current local day key, re-emitted at the next local midnight so the goal
/// windows roll over. The one-shot midnight timer also fires on app resume
/// after suspend; [FocusGoalCard] additionally invalidates this on resume.
final focusGoalDayProvider = StreamProvider<String>((ref) {
  final clock = ref.watch(focusGoalClockProvider);
  final controller = StreamController<String>();
  Timer? timer;
  void schedule() {
    final now = clock();
    controller.add(habitDateKey(now));
    final wait = nextLocalMidnight(now).difference(now);
    timer = Timer(
      wait <= Duration.zero ? const Duration(seconds: 1) : wait,
      schedule,
    );
  }

  schedule();
  ref.onDispose(() {
    timer?.cancel();
    unawaited(controller.close());
  });
  return controller.stream.distinct();
});

/// Minutes of one linked focus session inside [fromUtc, toUtc).
/// Uses [focusWindowAtUtc] so the subtracted minutes match the focus totals
/// exactly, including running sessions near the qualifying boundary;
/// non-qualifying sessions contribute nothing.
int _linkedSessionMinutes(
  FocusSession s,
  int fromUtc,
  int toUtc, {
  required int nowUtc,
}) {
  final atUtc = focusWindowAtUtc(nowUtc: nowUtc, windowEndUtc: toUtc);
  if (!FocusRepository.isQualifyingFocusSession(s, atUtc: atUtc)) return 0;
  final start = s.startUtc.clamp(fromUtc, toUtc);
  final end = (s.endUtc ?? atUtc).clamp(fromUtc, toUtc);
  if (end <= start) return 0;
  return ((end - start) / msPerMinute).floor();
}

/// UTC window covering local [dayKey] (YYYY-MM-DD).
(int, int) _localDayWindowUtc(String dayKey) {
  final d = parseKey(dayKey);
  final start = DateTime(d.year, d.month, d.day);
  final end = start.add(const Duration(days: 1));
  return (
    start.toUtc().millisecondsSinceEpoch,
    end.toUtc().millisecondsSinceEpoch,
  );
}

/// Credited time-habit minutes per local day for the rolling 7-day goal
/// window, oldest first. A done minute-unit log contributes its minutes minus
/// qualifying linked focus minutes for the same habit and day (clamped at
/// zero), so linked sessions are never double counted. Stream-based: the goal
/// card refreshes when a habit is toggled or a session finishes.
final focusGoalHabitCreditWeekProvider = StreamProvider<List<int>>((ref) {
  final repo = HabitRepository(ref.watch(appDatabaseProvider));
  final clock = ref.watch(focusGoalClockProvider);
  ref.listen(focusGoalDayProvider, (prev, next) {
    final previous = prev?.value;
    final current = next.value;
    if (previous != null && current != null && previous != current) {
      // The local date rolled over: the UTC-day focus totals were computed
      // for the previous date, so refresh them alongside the credit window.
      ref.invalidate(focusTodayMinutesProvider);
      ref.invalidate(focusWeekMinutesProvider);
      ref.invalidate(focusWeekTotalMinutesProvider);
    }
  });
  final todayKey =
      ref.watch(focusGoalDayProvider).value ?? habitDateKey(clock());
  final dayKeys = goalWeekDayKeysFor(parseKey(todayKey));
  final windows = [for (final key in dayKeys) _localDayWindowUtc(key)];
  return repo
      .watchFocusGoalCredit(
        dayKeys: dayKeys,
        windowStartUtc: windows.first.$1,
        windowEndUtc: windows.last.$2,
      )
      .map((rows) {
        final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch;
        final linked = <String, int>{};
        for (final session in rows.sessions) {
          final habitId = session.habitId;
          if (habitId == null) continue;
          for (var i = 0; i < dayKeys.length; i++) {
            final minutes = _linkedSessionMinutes(
              session,
              windows[i].$1,
              windows[i].$2,
              nowUtc: nowUtc,
            );
            if (minutes <= 0) continue;
            final key = habitDayCreditKey(habitId, dayKeys[i]);
            linked[key] = (linked[key] ?? 0) + minutes;
          }
        }
        return [
          for (var i = 0; i < dayKeys.length; i++)
            totalCreditedHabitMinutes(
              logs: [
                for (final log in rows.logs)
                  if (log.dayKey == dayKeys[i])
                    (
                      habitId: log.habitId,
                      dayKey: log.dayKey,
                      amount: log.amount,
                      done: log.done,
                      skipped: log.skipped,
                      unit: rows.unitsByHabit[log.habitId],
                    ),
              ],
              linkedFocusMinutesByHabitDay: linked,
            ),
        ];
      });
});

/// Daily Focus-goal minutes: today's focus sessions plus completed
/// minute-unit habit credit for the local day. The history metric
/// [focusTodayMinutesProvider] is unchanged.
final focusGoalTodayMinutesProvider = FutureProvider<int>((ref) async {
  final focus = await ref.watch(focusTodayMinutesProvider.future);
  final credits = await ref.watch(focusGoalHabitCreditWeekProvider.future);
  return focus + (credits.isEmpty ? 0 : credits.last);
});

/// Weekly Focus-goal minutes: rolling-7-day focus total plus habit credit.
/// The Focus history metric [focusWeekMinutesProvider] is unchanged.
final focusGoalWeekTotalMinutesProvider = FutureProvider<int>((ref) async {
  final focus = await ref.watch(focusWeekTotalMinutesProvider.future);
  final credits = await ref.watch(focusGoalHabitCreditWeekProvider.future);
  return focus + credits.fold<int>(0, (total, minutes) => total + minutes);
});

/// Open tasks linkable to a session.
final linkableTasksProvider = StreamProvider<List<Task>>((ref) {
  return TaskRepository(ref.watch(appDatabaseProvider)).watchOpen();
});

/// Active habits linkable to a session.
final linkableHabitsProvider = StreamProvider<List<Habit>>((ref) {
  return HabitRepository(ref.watch(appDatabaseProvider))
      .watchHabits(archived: false);
});

/// Pending next-session request from a notification/widget action: 'break' or
/// 'focus'. Consumed by the focus UI to complete the current timed session if
/// needed and start the requested phase.
class PendingFocusNextNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? value) => state = value;
}

final pendingFocusNextProvider =
    NotifierProvider<PendingFocusNextNotifier, String?>(
      PendingFocusNextNotifier.new,
    );
