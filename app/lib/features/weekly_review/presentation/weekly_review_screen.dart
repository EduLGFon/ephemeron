import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/destinations.dart';
import '../../../app/shell/shell_branch_navigation.dart';
import '../../../core/design/components/app_buttons.dart';
import '../../../core/design/components/app_headers.dart';
import '../../../core/design/components/app_page.dart';
import '../../../core/design/components/app_states.dart';
import '../../../core/design/components/app_surface.dart';
import '../../../core/design/tokens.dart';
import '../../../core/time/time.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_motion.dart';
import '../../../data/drift/app_database.dart';
import '../../tasks/application/tasks_providers.dart';
import '../application/weekly_review_models.dart';
import '../application/weekly_review_providers.dart';

class WeeklyReviewScreen extends ConsumerWidget {
  const WeeklyReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final review = ref.watch(weeklyReviewProvider);
    return AppPage(
      header: AppPageHeader(
        leading: AppIconButton(
          icon: Icons.arrow_back,
          tooltip: 'Back',
          semanticLabel: 'Back',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Weekly review'),
        subtitle: const Text('Last 7 days and what is next'),
      ),
      child: review.when(
        loading: () => const AppSkeletonList(rows: 6),
        error: (_, _) => AppErrorState(
          title: 'Could not load weekly review',
          message: 'Try again in a moment.',
          onRetry: () => ref.invalidate(weeklyReviewProvider),
        ),
        data: (summary) => _WeeklyReviewBody(summary: summary),
      ),
    );
  }
}

class _WeeklyReviewBody extends ConsumerWidget {
  const _WeeklyReviewBody({required this.summary});

  final WeeklyReviewSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dateFormat = DateFormat.MMMd();
    final range =
        '${dateFormat.format(summary.windowStart)} - ${dateFormat.format(summary.windowEnd)}';
    final empty =
        summary.completedCount == 0 &&
        summary.totalFocusMinutes == 0 &&
        summary.habitCompliance.isEmpty &&
        summary.overdueCount == 0 &&
        summary.unscheduledCount == 0 &&
        summary.upcomingCount == 0;
    return AppAnimatedSwitcher(
      child: KeyedSubtree(
        key: ValueKey(
          'week-${dateKey(summary.windowStart)}-${empty ? 'empty' : 'data'}',
        ),
        child: ListView(
          padding: const EdgeInsets.only(bottom: DsSpace.x48),
          children: <Widget>[
            Text(
              range,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: DsSpace.x16),
            if (empty)
              const MotionEnter(
                child: AppEmptyState(
                  icon: Icons.auto_awesome_outlined,
                  title: 'Nothing to review yet',
                  message: 'Your completed tasks, habits, focus, and upcoming events will show up here.',
                ),
              )
            else ...<Widget>[
              const SectionTitle(title: 'Wins'),
              AppSurface(
                child: Column(
                  children: <Widget>[
                    _MetricRow(
                      icon: Icons.check_circle_outline,
                      label: 'Tasks completed',
                      value: '${summary.completedCount}',
                    ),
                    const Divider(height: DsSpace.x24),
                    _MetricRow(
                      icon: Icons.timer_outlined,
                      label: 'Focus minutes',
                      value: '${summary.totalFocusMinutes}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: DsSpace.x16),
              const SectionTitle(title: 'Health'),
              AppSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _MetricRow(
                      icon: Icons.repeat_outlined,
                      label: 'Habit compliance',
                      value: summary.habitCompliance.isEmpty
                          ? 'No active habits'
                          : '${(summary.averageHabitCompliance * 100).round()}%',
                    ),
                    const SizedBox(height: DsSpace.x12),
                    _FocusWeekBars(days: summary.focusByDay),
                    if (summary.habitCompliance.isNotEmpty) ...<Widget>[
                      const Divider(height: DsSpace.x24),
                      for (final habit in summary.habitCompliance.take(5))
                        Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.x8),
                          child: _HabitComplianceRow(habit: habit),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: DsSpace.x16),
              const SectionTitle(title: 'Next week'),
              AppSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _MetricRow(
                      icon: Icons.warning_amber_outlined,
                      label: 'Overdue tasks',
                      value: '${summary.overdueCount}',
                    ),
                    _MetricRow(
                      icon: Icons.inbox_outlined,
                      label: 'Unscheduled tasks',
                      value: '${summary.unscheduledCount}',
                    ),
                    _MetricRow(
                      icon: Icons.event_outlined,
                      label: 'Upcoming events',
                      value: '${summary.upcomingCount}',
                    ),
                    const SizedBox(height: DsSpace.x12),
                    Wrap(
                      spacing: DsSpace.x8,
                      runSpacing: DsSpace.x8,
                      children: <Widget>[
                        AppButton(
                          label: 'Open Tasks',
                          variant: AppButtonVariant.ghost,
                          onPressed: () => _openShellBranch(
                            context,
                            ref,
                            AppDestination.tasks.branch,
                            AppDestination.tasks.path,
                          ),
                        ),
                        AppButton(
                          label: 'Open Calendar',
                          variant: AppButtonVariant.ghost,
                          onPressed: () => _openShellBranch(
                            context,
                            ref,
                            AppDestination.calendar.branch,
                            AppDestination.calendar.path,
                          ),
                        ),
                      ],
                    ),
                    if (summary.overdueTasks.isNotEmpty) ...<Widget>[
                      const Divider(height: DsSpace.x24),
                      Text(
                        'Reschedule overdue',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: DsSpace.x8),
                      Wrap(
                        spacing: DsSpace.x8,
                        runSpacing: DsSpace.x8,
                        children: <Widget>[
                          AppButton(
                            label: 'Move to today',
                            onPressed: () =>
                                _reschedule(context, ref, DateTime.now()),
                          ),
                          AppButton(
                            label: 'Move to tomorrow',
                            variant: AppButtonVariant.secondary,
                            onPressed: () {
                              final now = DateTime.now();
                              _reschedule(
                                context,
                                ref,
                                DateTime(now.year, now.month, now.day + 1),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: DsSpace.x12),
                      for (final task in summary.overdueTasks.take(5))
                        Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.x4),
                          child: Text(
                            task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      if (summary.overdueTasks.length > 5)
                        Text(
                          '+${summary.overdueTasks.length - 5} more',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                    if (summary.upcomingEvents.isNotEmpty) ...<Widget>[
                      const Divider(height: DsSpace.x24),
                      Text(
                        'Upcoming events',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: DsSpace.x8),
                      for (final event in summary.upcomingEvents.take(5))
                        _UpcomingEventRow(event: event),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Leaves the root-pushed review route and switches the existing shell
  /// branch instead of replacing the whole router stack with context.go.
  void _openShellBranch(
    BuildContext context,
    WidgetRef ref,
    int branch,
    String fallbackPath,
  ) {
    final navigate = ref.read(shellBranchNavigatorProvider).callback;
    if (context.canPop()) context.pop();
    if (navigate != null) {
      navigate(branch);
    } else {
      context.go(fallbackPath);
    }
  }

  Future<void> _reschedule(
    BuildContext context,
    WidgetRef ref,
    DateTime day,
  ) async {
    final rescheduler = ref.read(weeklyReviewRescheduleProvider);
    final overdue = summary.overdueTasks;
    final label = dateKey(day.toLocal()) == dateKey(DateTime.now().toLocal())
        ? 'today'
        : 'tomorrow';
    try {
      final result = await rescheduler.rescheduleOverdue(
        tasks: overdue,
        day: day,
      );
      // The widget may have been unmounted while the (async) reschedule ran;
      // its Ref is disposed by then, so guard before touching it again.
      if (!context.mounted) return;
      ref.invalidate(weeklyReviewProvider);
      ref.invalidate(openTasksProvider(null));
      if (result.failed == 0) {
        showAppSnackBar(
          context,
          'Rescheduled ${result.rescheduled} task(s) to $label',
        );
      } else {
        showAppSnackBar(
          context,
          'Rescheduled ${result.rescheduled} task(s) to $label; ${result.failed} could not be rescheduled',
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      ref.invalidate(weeklyReviewProvider);
      ref.invalidate(openTasksProvider(null));
      showAppSnackBar(
        context,
        'Could not reschedule overdue tasks. Please try again.',
      );
    }
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.x4),
      child: Row(
        children: <Widget>[
          Icon(
            icon,
            size: DsIcon.sm,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: DsSpace.x8),
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _FocusWeekBars extends StatelessWidget {
  const _FocusWeekBars({required this.days});

  final List<WeeklyReviewDayFocus> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxMinutes = days.fold<int>(
      1,
      (max, day) => day.minutes > max ? day.minutes : max,
    );
    final labels = DateFormat.E();
    final reduced = AppMotion.reduced(context);
    final duration = AppMotion.duration(context, DsMotion.normal);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        for (final day in days)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // Fixed 56px slot: the bar only scales visually, never
                  // changes its layout height.
                  SizedBox(
                    height: 56,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: RepaintBoundary(
                        child: TweenAnimationBuilder<double>(
                          key: ValueKey('focus-bar-${dateKey(day.day)}'),
                          tween: Tween<double>(begin: reduced ? 1 : 0, end: 1),
                          duration: duration,
                          curve: DsMotion.decelerate,
                          builder: (context, value, child) {
                            final target = day.minutes <= 0
                                ? 4 / 56
                                : day.minutes / maxMinutes;
                            return Opacity(
                              opacity: 0.45 + 0.55 * value,
                              child: Transform.scale(
                                scaleY: target * value,
                                alignment: Alignment.bottomCenter,
                                child: child,
                              ),
                            );
                          },
                          child: Container(
                            height: 56,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: day.minutes <= 0
                                  ? theme.colorScheme.outlineVariant
                                  : theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: DsSpace.x4),
                  Text(
                    labels.format(day.day).substring(0, 1),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _HabitComplianceRow extends StatelessWidget {
  const _HabitComplianceRow({required this.habit});

  final WeeklyReviewHabitCompliance habit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = (habit.compliance7 * 100).round();
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            habit.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: DsSpace.x8),
        Text(
          '$pct%',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _UpcomingEventRow extends StatelessWidget {
  const _UpcomingEventRow({required this.event});

  final OccurrenceCacheData event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = DateTime.fromMillisecondsSinceEpoch(event.startUtc).toLocal();
    final time = DateFormat.MMMd().add_Hm().format(start);
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.x4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              event.title ?? 'Untitled event',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(width: DsSpace.x8),
          Text(
            time,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
