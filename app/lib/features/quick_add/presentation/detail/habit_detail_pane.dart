// Habit detail/action pane rendered inside the FAB pill in detail mode.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/time/device_date_format.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../domain/habits/date_key.dart';
import '../../../../domain/habits/habit_calendar_entry.dart';
import '../../../calendar/presentation/habit_progress.dart';
import '../../../habits/application/habits_providers.dart';

class HabitDetailPane extends ConsumerWidget {
  const HabitDetailPane({
    super.key,
    required this.habitId,
    required this.onEdit,
    required this.onClose,
    this.dayKey,
    this.occurrenceStartMs,
  });

  final String habitId;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final String? dayKey;
  final int? occurrenceStartMs;

  String _effectiveDayKey() {
    if (dayKey != null && dayKey!.isNotEmpty) return dayKey!;
    if (occurrenceStartMs != null) {
      return habitDateKey(
        DateTime.fromMillisecondsSinceEpoch(occurrenceStartMs!),
      );
    }
    return habitDateKey(DateTime.now());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dk = _effectiveDayKey();
    final habitAsync = ref.watch(habitByIdProvider(habitId));
    final logs = ref
        .watch(habitLogsProvider(habitId))
        .maybeWhen(data: (v) => v, orElse: () => const <HabitLog>[]);
    final habit = habitAsync.asData?.value;
    if (habit == null) {
      if (habitAsync.isLoading) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('Habit not found')),
      );
    }
    final log = _logFor(logs, dk);
    final done = log?.done ?? false;
    final skipped = log?.skipped ?? false;
    final amount = log?.amount ?? 0.0;
    final goal = (habit.goalAmount ?? 0) > 0 ? habit.goalAmount : null;
    final step = habit.increment ?? 1.0;
    final repo = ref.read(habitRepositoryProvider);

    final date = DeviceDateFormat.date(context, parseKey(dk));
    final timeMinutes = parseHabitTimeMinutes(habit.reminderTime);
    final time = timeMinutes == null
        ? null
        : TimeOfDay(
            hour: timeMinutes ~/ 60,
            minute: timeMinutes % 60,
          ).format(context);
    final when = time == null ? date : '$date - $time';

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              children: [
                IconButton(icon: const Icon(Icons.close), onPressed: onClose),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.edit),
                  label: const Text('Edit'),
                  onPressed: onEdit,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  habit.name,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(when, style: Theme.of(context).textTheme.bodySmall),
                if (goal != null) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (amount / goal).clamp(0.0, 1.0),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    habitProgressText(amount, goal, unit: habit.unit),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(done ? Icons.undo_rounded : Icons.check_rounded),
            title: Text(done ? 'Mark as not concluded' : 'Mark as concluded'),
            onTap: () => repo.setDone(habitId, dk, !done),
          ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: Text(habitStepLabel(step, habit.unit)),
            subtitle: goal == null
                ? null
                : Text(habitProgressText(amount, goal, unit: habit.unit)),
            onTap: () => repo.addAmount(habitId, dk, step),
          ),
          if (goal != null)
            ListTile(
              leading: const Icon(Icons.remove_rounded),
              title: Text(
                'Subtract ${formatHabitAmount(step)}'
                '${habitUnitSuffix(habit.unit)}',
              ),
              onTap: () => repo.subtractAmount(habitId, dk, step),
            ),
          ListTile(
            leading: Icon(
              skipped ? Icons.play_arrow_rounded : Icons.pause_rounded,
            ),
            title: Text(skipped ? 'Unskip for today' : 'Skip for today'),
            onTap: () => repo.setSkipped(habitId, dk, !skipped),
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new_rounded),
            title: const Text('Open habits'),
            onTap: () {
              final router = GoRouter.maybeOf(context);
              onClose();
              router?.go('/tab3');
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

HabitLog? _logFor(List<HabitLog> logs, String dayKey) {
  for (final log in logs) {
    if (log.dayKey == dayKey) return log;
  }
  return null;
}
