// Today home: the calm default surface. Local data renders immediately; no
// spinner is shown for Drift-backed content, and no row performs its own
// database query.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell/destinations.dart';
import '../../../core/design/components/app_page.dart';
import '../../../core/design/components/app_states.dart' hide AppSkeleton;
import '../../../core/design/components/sync_indicator.dart';
import '../../../core/design/layout.dart';
import '../../../core/design/tokens.dart';
import '../../../core/ui/app_motion.dart';
import '../../../core/time/device_date_format.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../core/ui/app_skeleton.dart';
import '../../../data/drift/app_database.dart';
import '../../../features/calendar/application/calendar_cache_coordinator.dart';
import '../../../features/calendar/presentation/event_details_sheet.dart';
import '../../../features/calendar/presentation/task_action_sheet.dart';
import '../../../features/habits/application/habits_providers.dart';
import '../../../features/sync/application/sync_providers.dart';
import '../../../features/sync/data/sync_engine.dart';
import '../../../features/tasks/application/tasks_providers.dart';
import '../../../features/tasks/presentation/quick_add_sheet.dart';
import '../../../domain/habits/habit_calendar_entry.dart';
import '../application/today_plan.dart';
import '../application/today_providers.dart';
import 'today_strings.dart';
import 'widgets/today_agenda.dart';
import 'widgets/today_countdowns.dart';
import 'widgets/today_habits.dart';
import 'widgets/today_header.dart';
import 'widgets/today_hero.dart';

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key, this.now});

  /// Fixed wall clock for tests and deterministic previews.
  final DateTime? now;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  /// Upper bound for the first-frame skeleton. A stream that never resolves
  /// must not leave the page stuck behind placeholders indefinitely.
  static const _grace = Duration(milliseconds: 600);

  late final ValueNotifier<DateTime> _minuteTick;
  Timer? _minuteTimer;
  Timer? _graceTimer;
  bool _graceElapsed = false;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _minuteTick = ValueNotifier<DateTime>(_now);
    _alignMinuteClock();
    _graceTimer = Timer(_grace, () {
      if (!mounted) return;
      setState(() => _graceElapsed = true);
    });
  }

  @override
  void dispose() {
    _graceTimer?.cancel();
    _minuteTimer?.cancel();
    _minuteTick.dispose();
    super.dispose();
  }

  void _alignMinuteClock() {
    final now = DateTime.now();
    final nextMinute = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    ).add(const Duration(minutes: 1));
    _minuteTimer = Timer(nextMinute.difference(now), () {
      _minuteTick.value = DateTime.now();
      // One periodic timer drives the rest of the screen's relative labels.
      _minuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        _minuteTick.value = DateTime.now();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = TodayStrings.of(context);
    final layout = AppLayoutScope.maybeOf(context) ?? AppLayout.compact;
    final range = ref.watch(todayRangeProvider);
    final occurrences = ref.watch(todayOccurrencesProvider);
    final allOccurrences = ref.watch(calendarRangeOccurrencesProvider(range));
    final tasks = ref.watch(todayTasksProvider);
    final openTasks = ref.watch(openTasksProvider(null));
    final habits = ref.watch(todayHabitEntriesProvider);
    final countdowns = ref.watch(todayCountdownsProvider);
    final taskLists = ref.watch(taskListsByIdProvider);
    final now = _now;
    final planSnapshot = buildTodayPlanSnapshot(
      occurrences: allOccurrences.value ?? const <OccurrenceCacheData>[],
      tasks: openTasks.value ?? const <Task>[],
      day: now,
    );

    final hasError = occurrences.hasError || tasks.hasError || habits.hasError;
    // Keep the first frame stable: async defaults must not flash the empty
    // state or swap the hero before core data resolves. The grace window only
    // bounds that first frame; streams keep loading and fill in as they emit.
    final initialLoading =
        !_graceElapsed &&
        ((occurrences.isLoading && !occurrences.hasValue) ||
            (tasks.isLoading && !tasks.hasValue) ||
            (habits.isLoading && !habits.hasValue) ||
            (countdowns.isLoading && !countdowns.hasValue));

    final events = occurrences.value ?? const <OccurrenceCacheData>[];
    final buckets =
        tasks.value ??
        const TodayTaskBuckets(today: <Task>[], overdue: <Task>[]);
    final habitEntries = habits.value ?? const [];
    final countdownItems = countdowns.value ?? const <TodayCountdown>[];
    final current = _currentEvent(events, now);
    final next = current == null ? _nextEvent(events, now) : null;

    return AppPage(
      header: TodayHeader(
        now: now,
        syncState: _syncState(ref.watch(combinedSyncStatusProvider)),
        plannedTaskMinutes: planSnapshot.plannedTaskMinutes,
        freeMinutes: planSnapshot.freeMinutes,
        onPlanDay: () => _openPlanDay(
          now: now,
          occurrences: allOccurrences.value ?? const <OccurrenceCacheData>[],
          tasks: openTasks.value ?? const <Task>[],
        ),
        onSettings: () => _open('/settings'),
        onSearch: () => _open('/search'),
        onOpenDestination: (branch) =>
            _open(AppDestination.pathForBranch(branch)),
      ),
      child: hasError
          ? AppErrorState(
              title: strings.couldNotLoad,
              onRetry: () {
                ref.invalidate(calendarCacheCoordinatorProvider);
                ref.invalidate(
                  calendarRangeOccurrencesProvider(
                    ref.read(todayRangeProvider),
                  ),
                );
                ref.invalidate(openTasksProvider(null));
              },
            )
          : initialLoading
          ? _loadingBody(layout)
          : SingleChildScrollView(
              key: ValueKey<String>(
                layout == AppLayout.expanded
                    ? 'today-wide-body'
                    : 'today-compact-body',
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  MotionEnter(
                    index: 0,
                    child: TodayHero(
                      now: now,
                      minuteTick: _minuteTick,
                      currentEvent: current,
                      nextEvent: next,
                      onOpenEvent: _openEvent,
                      onOpenFocus: () => _open(AppDestination.focus.path),
                    ),
                  ),
                  const SizedBox(height: DsSpace.x16),
                  if (layout == AppLayout.expanded)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          flex: 3,
                          child: MotionEnter(
                            index: 1,
                            child: _agendaOrEmpty(
                              strings,
                              events,
                              buckets,
                              taskLists,
                              now,
                              habitEntries.isEmpty,
                            ),
                          ),
                        ),
                        const SizedBox(width: DsSpace.x24),
                        SizedBox(
                          width: 300,
                          child: MotionEnter(
                            index: 2,
                            child: _sideColumn(
                              habitEntries,
                              countdownItems,
                              expanded: true,
                            ),
                          ),
                        ),
                      ],
                    )
                  else ...<Widget>[
                    MotionEnter(
                      index: 1,
                      child: _sideColumn(
                        habitEntries,
                        countdownItems,
                        expanded: false,
                      ),
                    ),
                    if (habitEntries.isNotEmpty || countdownItems.isNotEmpty)
                      const SizedBox(height: DsSpace.x16),
                    MotionEnter(
                      index: 2,
                      child: _agendaOrEmpty(
                        strings,
                        events,
                        buckets,
                        taskLists,
                        now,
                        habitEntries.isEmpty,
                      ),
                    ),
                  ],
                  const SizedBox(height: DsSpace.x48),
                ],
              ),
            ),
    );
  }

  Widget _loadingBody(AppLayout layout) {
    final hero = MotionEnter(index: 0, child: AppSkeleton.box(height: 112));
    final agenda = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppSkeleton.box(height: 20, width: 120),
        const SizedBox(height: DsSpace.x12),
        AppSkeleton.box(height: 56),
        const SizedBox(height: DsSpace.x8),
        AppSkeleton.box(height: 56),
        const SizedBox(height: DsSpace.x8),
        AppSkeleton.box(height: 56),
      ],
    );
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppSkeleton.box(height: 20, width: 100),
        const SizedBox(height: DsSpace.x12),
        AppSkeleton.box(height: 96),
      ],
    );
    return SingleChildScrollView(
      key: ValueKey<String>(
        layout == AppLayout.expanded ? 'today-wide-body' : 'today-compact-body',
      ),
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          hero,
          const SizedBox(height: DsSpace.x16),
          if (layout == AppLayout.expanded)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(flex: 3, child: agenda),
                const SizedBox(width: DsSpace.x24),
                SizedBox(width: 300, child: side),
              ],
            )
          else ...<Widget>[side, const SizedBox(height: DsSpace.x16), agenda],
          const SizedBox(height: DsSpace.x48),
        ],
      ),
    );
  }

  Widget _agendaOrEmpty(
    TodayStrings strings,
    List<OccurrenceCacheData> events,
    TodayTaskBuckets tasks,
    Map<String, TaskList> taskLists,
    DateTime now,
    bool habitsEmpty,
  ) {
    if (events.isEmpty && tasks.isEmpty && habitsEmpty) {
      return AppEmptyState(
        key: const ValueKey<String>('today-empty'),
        icon: Icons.wb_sunny_outlined,
        title: strings.emptyTitle,
        message: strings.emptyMessage,
        actionLabel: strings.addSomething,
        onAction: () => showQuickAdd(context),
      );
    }
    return TodayAgenda(
      events: events,
      tasks: tasks,
      taskLists: taskLists,
      todayDate: now,
      onEventTap: _openEvent,
      onTaskTap: _openTask,
      onToggleTask: _completeTask,
    );
  }

  Widget _sideColumn(
    List<HabitCalendarEntry> habitEntries,
    List<TodayCountdown> countdowns, {
    required bool expanded,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TodayHabits(
          entries: habitEntries,
          expanded: expanded,
          onAdvance: _advanceHabit,
          onDone: _toggleHabitDone,
        ),
        if (habitEntries.isNotEmpty && countdowns.isNotEmpty)
          const SizedBox(height: DsSpace.x16),
        TodayCountdowns(
          items: countdowns,
          onSeeAll: () => _open(AppDestination.countdowns.path),
        ),
      ],
    );
  }

  OccurrenceCacheData? _currentEvent(
    List<OccurrenceCacheData> events,
    DateTime now,
  ) {
    final nowMs = now.millisecondsSinceEpoch;
    for (final event in events) {
      if (event.endUtc - event.startUtc >= Duration.millisecondsPerDay) {
        continue;
      }
      if (event.startUtc <= nowMs && event.endUtc > nowMs) return event;
    }
    return null;
  }

  OccurrenceCacheData? _nextEvent(
    List<OccurrenceCacheData> events,
    DateTime now,
  ) {
    final nowMs = now.millisecondsSinceEpoch;
    OccurrenceCacheData? best;
    for (final event in events) {
      if (event.endUtc - event.startUtc >= Duration.millisecondsPerDay) {
        continue;
      }
      if (event.startUtc <= nowMs) continue;
      if (best == null || event.startUtc < best.startUtc) best = event;
    }
    return best;
  }

  AppSyncState _syncState(SyncStatus status) {
    return switch (status) {
      SyncStatus.synced => AppSyncState.synced,
      SyncStatus.syncing => AppSyncState.syncing,
      SyncStatus.offline => AppSyncState.offline,
      SyncStatus.error => AppSyncState.attention,
    };
  }

  void _open(String path) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    if (path == '/settings' || path == '/search' || path == '/alarm-settings') {
      router.push(path);
    } else {
      // Branch destinations belong to the shell's indexed stack.
      router.go(path);
    }
  }

  Future<void> _openEvent(OccurrenceCacheData event) async {
    await showEventDetails(
      context,
      event.eventId,
      occurrenceStartMs: event.startUtc,
    );
  }

  Future<void> _openTask(Task task) async {
    await showTaskActionSheet(
      context,
      taskId: task.id,
      occurrenceDate: ref.read(todayKeyProvider),
    );
  }

  Future<void> _completeTask(Task task) async {
    final strings = TodayStrings.of(context);
    try {
      await ref.read(taskRepositoryProvider).completeTask(task.id);
      AppFeedback.success();
      ref.read(occurrenceDirtyProvider.notifier).markDirty();
      if (!mounted) return;
      showUndoSnackBar(
        context,
        strings.taskCompleted,
        onUndo: () {
          ref.read(taskRepositoryProvider).uncompleteTask(task.id);
          ref.read(occurrenceDirtyProvider.notifier).markDirty();
        },
      );
    } catch (_) {
      if (mounted) showErrorSnackBar(context, strings.couldNotComplete);
    }
  }

  /// Chip body tap: advance by the habit's configured increment (default 1).
  /// Goal-less habits flip done through advanceHabit.
  Future<void> _advanceHabit(HabitCalendarEntry entry) async {
    final strings = TodayStrings.of(context);
    try {
      AppFeedback.tap();
      await ref
          .read(habitRepositoryProvider)
          .advanceHabit(entry.habitId, habitTodayKey(), entry.increment ?? 1.0);
      ref.invalidate(habitStreakProvider(entry.habitId));
    } catch (_) {
      if (mounted) showErrorSnackBar(context, strings.couldNotUpdateHabit);
    }
  }

  /// Leading circle tap: mark the day fully done, mirroring the habits screen.
  Future<void> _toggleHabitDone(HabitCalendarEntry entry) async {
    final strings = TodayStrings.of(context);
    try {
      AppFeedback.success();
      await ref
          .read(habitRepositoryProvider)
          .toggleHabitDone(entry.habitId, habitTodayKey());
      ref.invalidate(habitStreakProvider(entry.habitId));
    } catch (_) {
      if (mounted) showErrorSnackBar(context, strings.couldNotUpdateHabit);
    }
  }

  Future<void> _openPlanDay({
    required DateTime now,
    required List<OccurrenceCacheData> occurrences,
    required List<Task> tasks,
  }) async {
    final strings = TodayStrings.of(context);
    final suggestions = suggestTodayPlan(
      occurrences: occurrences,
      tasks: tasks,
      day: now,
    );
    if (suggestions.isEmpty) {
      if (mounted) showAppSnackBar(context, strings.noFreeSlots);
      return;
    }
    final confirmed = await showAppSheet<bool>(
      context,
      builder: (context) =>
          _PlanDayPreviewSheet(now: now, suggestions: suggestions),
    );
    if (confirmed != true || !mounted) return;
    await _applyPlan(suggestions, now);
  }

  Future<void> _applyPlan(
    List<TodayPlanSuggestion> suggestions,
    DateTime now,
  ) async {
    final strings = TodayStrings.of(context);
    final repo = ref.read(taskRepositoryProvider);
    final dayKey = planDayKey(now);
    var applied = 0;
    Object? failure;
    try {
      for (final suggestion in suggestions) {
        final start = planMinuteToIso(now, suggestion.startMinute);
        final end = planMinuteToIso(now, suggestion.endMinute);
        await repo.updateTask(
          suggestion.task.id,
          plannedDate: () => dayKey,
          plannedStart: () => start,
          plannedEnd: () => end,
        );
        applied++;
      }
    } catch (e) {
      failure = e;
    } finally {
      if (applied > 0) {
        ref.read(occurrenceDirtyProvider.notifier).markDirty();
      }
    }
    if (!mounted) return;
    if (failure == null) {
      AppFeedback.success();
      showAppSnackBar(context, strings.planApplied);
      return;
    }
    if (applied > 0) {
      AppFeedback.warning();
      showErrorSnackBar(
        context,
        strings.planApplyPartial(applied, suggestions.length),
      );
    } else {
      showErrorSnackBar(context, strings.couldNotApplyPlan);
    }
  }
}

class _PlanDayPreviewSheet extends StatelessWidget {
  const _PlanDayPreviewSheet({required this.now, required this.suggestions});

  final DateTime now;
  final List<TodayPlanSuggestion> suggestions;

  String _timeLabel(BuildContext context, int minute) {
    return DeviceDateFormat.time(
      context,
      DateTime(now.year, now.month, now.day, minute ~/ 60, minute % 60),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = TodayStrings.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.x16,
          DsSpace.x8,
          DsSpace.x16,
          DsSpace.x16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(strings.planPreviewTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: DsSpace.x12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: suggestions.length,
                separatorBuilder: (_, _) => const SizedBox(height: DsSpace.x8),
                itemBuilder: (context, index) {
                  final suggestion = suggestions[index];
                  final start = _timeLabel(context, suggestion.startMinute);
                  final end = _timeLabel(context, suggestion.endMinute);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      suggestion.task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('$start - $end'),
                  );
                },
              ),
            ),
            const SizedBox(height: DsSpace.x16),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                    ),
                  ),
                ),
                const SizedBox(width: DsSpace.x12),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey<String>('today-plan-apply'),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(strings.applyPlan),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
