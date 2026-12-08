// Shared goal progress for the Focus and stats screens.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_buttons.dart';
import '../../../core/design/components/app_surface.dart';
import '../../../core/design/tokens.dart';
import '../../../core/design/typography.dart';
import '../application/focus_providers.dart';
import '../domain/focus_goal.dart';
import 'focus_goal_editor.dart';
import 'focus_strings.dart';

class FocusGoalCard extends ConsumerStatefulWidget {
  const FocusGoalCard({super.key});

  @override
  ConsumerState<FocusGoalCard> createState() => _FocusGoalCardState();
}

class _FocusGoalCardState extends ConsumerState<FocusGoalCard>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A suspend can span local midnight: restart the day boundary so goal
    // windows roll over on resume (the midnight timer self-fires as well).
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(focusGoalDayProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final strings = FocusStrings.of(context);
    final goalsAsync = ref.watch(focusGoalsProvider);
    final todayAsync = ref.watch(focusGoalTodayMinutesProvider);
    final weekAsync = ref.watch(focusGoalWeekTotalMinutesProvider);
    final goals = goalsAsync.value;
    return AppSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  strings.goalsTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              AppIconButton(
                icon: Icons.edit_outlined,
                tooltip: strings.editGoals,
                semanticLabel: strings.editGoals,
                onPressed: goals == null
                    ? null
                    : () => showFocusGoalEditor(context, goals),
              ),
            ],
          ),
          goalsAsync.when(
            loading: () => const LinearProgressIndicator(minHeight: 4),
            error: (_, _) => Row(
              children: [
                Expanded(child: Text(strings.goalsLoadError)),
                AppButton(
                  label: strings.retry,
                  variant: AppButtonVariant.ghost,
                  onPressed: () => ref.invalidate(focusGoalsProvider),
                ),
              ],
            ),
            data: (value) {
              if (value.isOff) {
                return Text(
                  strings.goalsOff,
                  style: Theme.of(context).textTheme.bodyMedium,
                );
              }
              return Column(
                children: [
                  _GoalLine(
                    label: strings.dailyGoal,
                    targetMinutes: value.dailyMinutes,
                    completedMinutes: todayAsync.value,
                    progressKey: const ValueKey('focus-goal-daily-progress'),
                  ),
                  const SizedBox(height: DsSpace.x12),
                  _GoalLine(
                    label: '${strings.weeklyGoal} · ${strings.rollingWeek}',
                    targetMinutes: value.weeklyMinutes,
                    completedMinutes: weekAsync.value,
                    progressKey: const ValueKey('focus-goal-weekly-progress'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _GoalLine extends StatelessWidget {
  const _GoalLine({
    required this.label,
    required this.targetMinutes,
    required this.completedMinutes,
    required this.progressKey,
  });

  final String label;
  final int targetMinutes;
  final int? completedMinutes;
  final Key progressKey;

  @override
  Widget build(BuildContext context) {
    final strings = FocusStrings.of(context);
    final theme = Theme.of(context);
    if (targetMinutes <= 0) {
      return Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            strings.goalOff,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }
    final completed = completedMinutes ?? 0;
    final percent = focusGoalPercent(
      targetMinutes: targetMinutes,
      completedMinutes: completed,
    );
    final progress = completedMinutes == null
        ? strings.noValue
        : strings.goalProgress(completed, targetMinutes);
    return Semantics(
      label: completedMinutes == null
          ? '$label: ${strings.noValue}'
          : '$label: ${strings.goalPercent(percent)}, $progress',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(label)),
                Text(
                  completedMinutes == null
                      ? strings.noValue
                      : strings.goalPercent(percent),
                  style: DsType.numeric(theme.textTheme.labelMedium!),
                ),
              ],
            ),
            const SizedBox(height: DsSpace.x4),
            LinearProgressIndicator(
              key: progressKey,
              value: focusGoalProgress(
                targetMinutes: targetMinutes,
                completedMinutes: completed,
              ),
              minHeight: 8,
              borderRadius: BorderRadius.circular(DsRadius.r8),
            ),
            const SizedBox(height: DsSpace.x4),
            Text(progress, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
