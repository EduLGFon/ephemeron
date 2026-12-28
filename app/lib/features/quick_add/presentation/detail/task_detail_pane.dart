// Task detail/action pane rendered inside the FAB pill in detail mode.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/time/device_date_format.dart';
import '../../../../core/time/time.dart';
import '../../../../core/ui/app_feedback.dart';
import '../../../../core/db/db_provider.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../data/repositories/task_repository.dart';
import '../../../../domain/tasks/eisenhower.dart' show matrixPriorityLabel;
import '../../../tasks/application/tasks_providers.dart';
import '../../../sync/application/pending_operations.dart';
import '../../../tasks/presentation/task_source_picker.dart';
import '../../../today/application/today_plan.dart';
import '../../../today/presentation/today_strings.dart';
import '../../../calendar/application/calendar_providers.dart';
import '../../application/quick_add_draft.dart' show QuickAddKind;
import '../open_quick_add.dart';
import 'detail_not_found.dart';

class TaskDetailPane extends ConsumerWidget {
  const TaskDetailPane({
    super.key,
    required this.taskId,
    required this.onEdit,
    required this.onClose,
    this.occurrenceDate,
    this.occurrenceStartMs,
  });

  final String taskId;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final String? occurrenceDate;
  final int? occurrenceStartMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(appDatabaseProvider);
    final repo = ref.watch(taskRepositoryProvider);
    final stream = (db.select(
      db.tasks,
    )..where((t) => t.id.equals(taskId))).watchSingleOrNull();

    return StreamBuilder<Task?>(
      stream: stream,
      builder: (context, snap) {
        final task = snap.data;
        if (task == null) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DetailNotFound(label: 'Task not found', onClose: onClose);
        }
        if (task.deletedAt != null) {
          return DetailNotFound(label: 'Task not found', onClose: onClose);
        }
        var occ = occurrenceDate ?? repo.currentTaskOccurrenceKey(task);
        if (occurrenceDate == null && occurrenceStartMs != null) {
          final d = DateTime.fromMillisecondsSinceEpoch(
            occurrenceStartMs!,
            isUtc: true,
          );
          occ =
              '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        }
        return _TaskDetailPaneBody(
          taskId: taskId,
          occurrenceDate: occ,
          onEdit: onEdit,
          onClose: onClose,
        );
      },
    );
  }
}

class _TaskDetailPaneBody extends _TaskDetailBase
    with _TaskDetailActions, _TaskDetailSections, _TaskDetailView {
  const _TaskDetailPaneBody({
    required this.taskId,
    required this.occurrenceDate,
    required this.onEdit,
    required this.onClose,
  });

  @override
  final String taskId;
  @override
  final String occurrenceDate;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return buildDetail(context, ref, onEdit: onEdit, onClose: onClose);
  }
}

// Mixins below.
mixin _TaskDetailActions on _TaskDetailBase {
  bool _isFutureOccurrence(Task task) {
    String? effective;
    if (task.plannedStart != null && task.plannedStart!.isNotEmpty) {
      effective = task.plannedStart!.length >= 10
          ? task.plannedStart!.substring(0, 10)
          : task.plannedStart;
    } else if (task.plannedDate != null) {
      effective = task.plannedDate;
    } else {
      effective = task.dueDate;
    }
    if (effective == null) return false;
    return occurrenceDate.compareTo(effective) > 0;
  }

  Future<void> _runAndClose(
    BuildContext context, {
    required Future<void> Function() action,
    required String message,
    VoidCallback? onUndo,
    bool warning = false,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await action();
    } catch (_) {
      if (messenger != null && context.mounted) {
        showErrorSnackBar(context, 'Could not update task.');
      }
      return;
    }
    if (warning) {
      AppFeedback.warning();
    } else {
      AppFeedback.success();
    }
    if (messenger == null || !context.mounted) return;
    if (onUndo != null) {
      showUndoSnackBar(context, message, onUndo: onUndo);
    } else {
      showAppSnackBar(context, message);
    }
  }
}

mixin _TaskDetailSections on _TaskDetailBase, _TaskDetailActions {
  Widget _buildHeader(
    BuildContext context,
    Task task, {
    required String sourceLabel,
    required String when,
    required bool isFuture,
    required VoidCallback onEdit,
    required VoidCallback onClose,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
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
          Text(
            task.title,
            style: Theme.of(context).textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            '$sourceLabel  •  $when',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (isFuture) ...[
            const SizedBox(height: 6),
            Text(
              'Future occurrence',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildStatusActions(
    BuildContext context,
    TaskRepository repo,
    Task task, {
    required bool isRecurring,
    required bool isProjectedOccurrence,
    required bool done,
    required bool wontDo,
    required int? previousCompletedAt,
  }) {
    if (isProjectedOccurrence) {
      return [
        StreamBuilder<TaskOccurrenceState?>(
          stream: repo.watchTaskOccurrenceState(task, occurrenceDate),
          builder: (context, stateSnap) {
            final state = stateSnap.data;
            if (state == null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.check_rounded),
                    title: const Text('Mark as concluded'),
                    onTap: () => _runAndClose(
                      context,
                      action: () =>
                          repo.completeTaskOccurrence(task, occurrenceDate),
                      message: 'Occurrence completed',
                      onUndo: () =>
                          repo.uncompleteTaskOccurrence(task, occurrenceDate),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.block_rounded),
                    title: const Text("Won't do"),
                    onTap: () => _runAndClose(
                      context,
                      action: () =>
                          repo.markWontDoTaskOccurrence(task, occurrenceDate),
                      message: "Marked won't do",
                      warning: true,
                      onUndo: () =>
                          repo.uncompleteTaskOccurrence(task, occurrenceDate),
                    ),
                  ),
                ],
              );
            }
            final completedAt = state.completedAt == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    state.completedAt!,
                    isUtc: true,
                  );
            return ListTile(
              leading: const Icon(Icons.undo_rounded),
              title: const Text('Mark as not concluded'),
              onTap: () => _runAndClose(
                context,
                action: () =>
                    repo.uncompleteTaskOccurrence(task, occurrenceDate),
                message: 'Occurrence reopened',
                onUndo: () {
                  if (state.status == 'wont_do') {
                    repo.markWontDoTaskOccurrence(
                      task,
                      occurrenceDate,
                      at: completedAt,
                    );
                  } else {
                    repo.completeTaskOccurrence(
                      task,
                      occurrenceDate,
                      at: completedAt,
                    );
                  }
                },
              ),
            );
          },
        ),
      ];
    }
    return [
      ListTile(
        leading: Icon(done ? Icons.undo_rounded : Icons.check_rounded),
        title: Text(done ? 'Mark as not concluded' : 'Mark as concluded'),
        onTap: () => _runAndClose(
          context,
          action: () =>
              done ? repo.uncompleteTask(taskId) : repo.completeTask(taskId),
          message: done ? 'Task reopened' : 'Completed "${task.title}"',
          onUndo: done
              ? () => repo.completeTask(taskId)
              : () => repo.uncompleteTask(taskId),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.block_rounded),
        title: const Text("Won't do"),
        enabled: !wontDo,
        onTap: wontDo
            ? null
            : () => _runAndClose(
                context,
                action: () => repo.markWontDo(taskId),
                message: "Marked won't do",
                warning: true,
                onUndo: () async {
                  await repo.updateTask(taskId, wontDo: false);
                  if (previousCompletedAt != null) {
                    await repo.completeTask(
                      taskId,
                      at: DateTime.fromMillisecondsSinceEpoch(
                        previousCompletedAt,
                        isUtc: true,
                      ),
                    );
                  } else {
                    await repo.uncompleteTask(taskId);
                  }
                },
              ),
      ),
      if (isRecurring)
        ListTile(
          leading: const Icon(Icons.skip_next),
          title: const Text('Skip occurrence'),
          onTap: () => _runAndClose(
            context,
            action: () => repo.skipOccurrence(taskId),
            message: 'Skipped occurrence',
          ),
        ),
    ];
  }

  Widget _buildSubtasks(BuildContext context, TaskRepository repo) {
    return StreamBuilder<List<Task>>(
      stream: repo.watchSubtasks(taskId),
      builder: (context, subSnap) {
        final subs = subSnap.data ?? const <Task>[];
        if (subs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('No subtasks'),
          );
        }
        return Column(
          children: [
            for (final s in subs)
              Builder(
                builder: (context) {
                  return ListTile(
                    leading: IconButton(
                      icon: Icon(
                        s.completedAt != null
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                      ),
                      onPressed: () async {
                        final completing = s.completedAt == null;
                        AppFeedback.success();
                        await (completing
                            ? repo.completeTask(s.id)
                            : repo.uncompleteTask(s.id));
                        if (!context.mounted) return;
                        showUndoSnackBar(
                          context,
                          completing ? 'Subtask completed' : 'Subtask reopened',
                          onUndo: () {
                            if (completing) {
                              repo.uncompleteTask(s.id);
                            } else {
                              repo.completeTask(s.id);
                            }
                          },
                        );
                      },
                    ),
                    title: Text(s.title),
                    onTap: () {
                      openQuickAddDetailContext(
                        context,
                        kind: QuickAddKind.task,
                        entityId: s.id,
                      );
                    },
                  );
                },
              ),
          ],
        );
      },
    );
  }
}

mixin _TaskDetailView
    on _TaskDetailBase, _TaskDetailActions, _TaskDetailSections {
  Future<void> _rescheduleTask(
    BuildContext context,
    WidgetRef ref,
    Task task, {
    required int days,
  }) async {
    final repo = ref.read(taskRepositoryProvider);
    final target = addCalendarDays(DateTime.now(), days);
    final key = planDayKey(target);
    final dateLabel = DeviceDateFormat.shortDate(context, target);
    try {
      final startIso = task.plannedStart;
      if (startIso != null && startIso.length >= 10) {
        final previousEnd = task.plannedEnd;
        final startDate = DateTime.tryParse(startIso.substring(0, 10));
        final endDate = previousEnd == null || previousEnd.length < 10
            ? null
            : DateTime.tryParse(previousEnd.substring(0, 10));
        final span = startDate == null || endDate == null
            ? 0
            : calendarDaysBetween(startDate, endDate);
        final newStart = '$key${startIso.substring(10)}';
        final newEnd = previousEnd == null
            ? null
            : '${planDayKey(addCalendarDays(target, span))}${previousEnd.substring(10)}';
        await repo.updateTask(
          taskId,
          plannedStart: () => newStart,
          plannedEnd: () => newEnd,
        );
        if (!context.mounted) return;
        showUndoSnackBar(
          context,
          'Rescheduled to $dateLabel',
          onUndo: () => repo.updateTask(
            taskId,
            plannedStart: () => startIso,
            plannedEnd: () => previousEnd,
          ),
        );
      } else if (task.plannedDate != null) {
        final previous = task.plannedDate;
        await repo.updateTask(taskId, plannedDate: () => key);
        if (!context.mounted) return;
        showUndoSnackBar(
          context,
          'Rescheduled to $dateLabel',
          onUndo: () => repo.updateTask(taskId, plannedDate: () => previous),
        );
      } else {
        final previous = task.dueDate;
        await repo.updateTask(taskId, dueDate: () => key);
        if (!context.mounted) return;
        showUndoSnackBar(
          context,
          'Rescheduled to $dateLabel',
          onUndo: () => repo.updateTask(taskId, dueDate: () => previous),
        );
      }
      AppFeedback.success();
    } catch (_) {
      if (context.mounted) showErrorSnackBar(context, 'Could not update task.');
    }
  }

  Widget buildDetail(
    BuildContext context,
    WidgetRef ref, {
    required VoidCallback onEdit,
    required VoidCallback onClose,
  }) {
    final db = ref.watch(appDatabaseProvider);
    final repo = ref.watch(taskRepositoryProvider);
    final lists = ref
        .watch(taskListsProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <TaskList>[]);

    final stream = (db.select(
      db.tasks,
    )..where((t) => t.id.equals(taskId))).watchSingleOrNull();

    return StreamBuilder<Task?>(
      stream: stream,
      builder: (context, snap) {
        final task = snap.data;
        if (task == null) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DetailNotFound(label: 'Task not found', onClose: onClose);
        }
        if (task.deletedAt != null) {
          return DetailNotFound(label: 'Task not found', onClose: onClose);
        }
        final isFuture = _isFutureOccurrence(task);
        final isRecurring = task.rrule != null && task.rrule!.isNotEmpty;
        final currentKey = repo.currentTaskOccurrenceKey(task);
        final isProjectedOccurrence =
            isRecurring && occurrenceDate != currentKey;
        TaskList? list;
        for (final l in lists) {
          if (l.id == task.listId) {
            list = l;
            break;
          }
        }
        final sourceLabel = list?.name ?? 'Tasks';

        DateTime? plannedDt;
        String? timeStr;
        if (task.plannedStart != null && task.plannedStart!.isNotEmpty) {
          plannedDt = DateTime.tryParse(task.plannedStart!);
          if (plannedDt != null) {
            timeStr = DeviceDateFormat.time(context, plannedDt);
            if (task.plannedEnd != null && task.plannedEnd!.isNotEmpty) {
              final endDt = DateTime.tryParse(task.plannedEnd!);
              if (endDt != null) {
                timeStr = '$timeStr - ${DeviceDateFormat.time(context, endDt)}';
              }
            }
          }
        } else if (task.plannedDate != null) {
          final p = task.plannedDate!.split('-');
          plannedDt = DateTime(
            int.parse(p[0]),
            int.parse(p[1]),
            int.parse(p[2]),
          );
          if (task.dueTime != null) {
            plannedDt = DateTime(
              plannedDt.year,
              plannedDt.month,
              plannedDt.day,
              task.dueTime! ~/ 60,
              task.dueTime! % 60,
            );
            timeStr = DeviceDateFormat.time(context, plannedDt);
          }
        } else if (task.dueDate != null) {
          final p = task.dueDate!.split('-');
          plannedDt = DateTime(
            int.parse(p[0]),
            int.parse(p[1]),
            int.parse(p[2]),
          );
          if (task.dueTime != null) {
            plannedDt = DateTime(
              plannedDt.year,
              plannedDt.month,
              plannedDt.day,
              task.dueTime! ~/ 60,
              task.dueTime! % 60,
            );
            timeStr = DeviceDateFormat.time(context, plannedDt);
          }
        }
        final dateStr = plannedDt == null
            ? occurrenceDate
            : DeviceDateFormat.date(context, plannedDt);
        final when = timeStr == null ? dateStr : '$dateStr - $timeStr';

        final done = task.completedAt != null;
        final wontDo = task.wontDo;
        final previousCompletedAt = task.completedAt;

        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(
                context,
                task,
                sourceLabel: sourceLabel,
                when: when,
                isFuture: isFuture,
                onEdit: onEdit,
                onClose: onClose,
              ),
              _TaskDetailMetadata(task: task),
              const Divider(height: 1),
              ..._buildStatusActions(
                context,
                repo,
                task,
                isRecurring: isRecurring,
                isProjectedOccurrence: isProjectedOccurrence,
                done: done,
                wontDo: wontDo,
                previousCompletedAt: previousCompletedAt,
              ),
              if (!done &&
                  !wontDo &&
                  !isProjectedOccurrence &&
                  (task.plannedStart == null || task.plannedStart!.isEmpty) &&
                  (task.plannedEnd == null || task.plannedEnd!.isEmpty) &&
                  (task.plannedDate == null || task.plannedDate!.isEmpty))
                ListTile(
                  leading: const Icon(Icons.schedule_outlined),
                  title: const Text('Schedule next free slot'),
                  onTap: () async {
                    final navigator = Navigator.of(context);
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    final container = ProviderScope.containerOf(context);
                    var popped = false;
                    void popIfOpen() {
                      if (popped || !context.mounted) return;
                      onClose();
                      popped = true;
                    }

                    try {
                      final parts = occurrenceDate.split('-');
                      final day = DateTime(
                        int.parse(parts[0]),
                        int.parse(parts[1]),
                        int.parse(parts[2]),
                      );
                      final dayKey = planDayKey(day);
                      final previousDayKey = planDayKey(
                        addCalendarDays(day, -1),
                      );
                      final repoOcc = container.read(
                        occurrenceRepositoryProvider,
                      );
                      final results =
                          await Future.wait<List<OccurrenceCacheData>>([
                            repoOcc.occurrencesForDay(previousDayKey),
                            repoOcc.occurrencesForDay(dayKey),
                          ]);
                      final byId = <String, OccurrenceCacheData>{
                        for (final occ in results[0]) occ.id: occ,
                        for (final occ in results[1]) occ.id: occ,
                      };
                      final occurrences = byId.values.toList(growable: false);
                      final slot = suggestNextFreeSlot(
                        occurrences: occurrences,
                        task: task,
                        day: day,
                      );
                      if (slot == null) {
                        popIfOpen();
                        if (messenger != null && navigator.mounted) {
                          showAppSnackBar(
                            navigator.context,
                            TodayStrings.of(navigator.context).noFreeSlots,
                          );
                        }
                        return;
                      }
                      await repo.updateTask(
                        taskId,
                        plannedDate: () => dayKey,
                        plannedStart: () =>
                            planMinuteToIso(day, slot.startMinute),
                        plannedEnd: () => planMinuteToIso(day, slot.endMinute),
                      );
                      container
                          .read(occurrenceDirtyProvider.notifier)
                          .markDirty();
                      AppFeedback.success();
                      if (!context.mounted) return;
                      popIfOpen();
                      if (messenger != null && navigator.mounted) {
                        showAppSnackBar(
                          navigator.context,
                          TodayStrings.of(navigator.context)
                              .scheduledNextFreeSlot,
                        );
                      }
                    } on TimeoutException {
                      if (messenger != null && navigator.mounted) {
                        showErrorSnackBar(
                          navigator.context,
                          TodayStrings.of(navigator.context)
                              .couldNotScheduleNextSlot,
                        );
                      }
                    } catch (_) {
                      popIfOpen();
                      if (messenger != null && navigator.mounted) {
                        showErrorSnackBar(
                          navigator.context,
                          TodayStrings.of(navigator.context)
                              .couldNotScheduleNextSlot,
                        );
                      }
                    }
                  },
                ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Text(
                  'Subtasks',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              _buildSubtasks(context, repo),
              const Divider(height: 1),
              ListTile(
                key: const ValueKey<String>('task-detail-pin'),
                leading: Icon(
                  task.pinned ? Icons.push_pin_outlined : Icons.push_pin,
                ),
                title: Text(task.pinned ? 'Unpin task' : 'Pin task'),
                onTap: () async {
                  await repo.updateTask(taskId, pinned: !task.pinned);
                  AppFeedback.tap();
                },
              ),
              ListTile(
                leading: const Icon(Icons.today_outlined),
                title: const Text('Reschedule today'),
                onTap: () => _rescheduleTask(context, ref, task, days: 0),
              ),
              ListTile(
                leading: const Icon(Icons.event_outlined),
                title: const Text('Reschedule tomorrow'),
                onTap: () => _rescheduleTask(context, ref, task, days: 1),
              ),
              ListTile(
                leading: const Icon(Icons.date_range_outlined),
                title: const Text('Reschedule next week'),
                onTap: () => _rescheduleTask(context, ref, task, days: 7),
              ),
              ListTile(
                leading: const Icon(Icons.drive_file_move_outlined),
                title: const Text('Move to list'),
                onTap: () async {
                  final task = await ref
                      .read(taskRepositoryProvider)
                      .getTask(taskId);
                  if (task == null || !context.mounted) return;
                  final moved = await pickAndMoveTask(
                    context,
                    ref,
                    taskId: taskId,
                    currentListId: task.listId,
                  );
                  if (moved && context.mounted) onClose();
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('Duplicate'),
                onTap: () async {
                  await ref.read(taskRepositoryProvider).duplicateTask(taskId);
                  ref.read(occurrenceDirtyProvider.notifier).markDirty();
                  AppFeedback.success();
                  onClose();
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete'),
                onTap: () async {
                  final pending = ref.read(pendingOperationsProvider);
                  final opId = await pending.scheduleTaskDelete(taskId);
                  AppFeedback.warning();
                  if (!context.mounted) return;
                  showUndoSnackBar(
                    context,
                    'Task deleted',
                    onUndo: () => pending.cancel(opId),
                  );
                  onClose();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

class _TaskDetailMetadata extends ConsumerStatefulWidget {
  const _TaskDetailMetadata({required this.task});

  final Task task;

  @override
  ConsumerState<_TaskDetailMetadata> createState() =>
      _TaskDetailMetadataState();
}

class _TaskDetailMetadataState extends ConsumerState<_TaskDetailMetadata> {
  late Future<List<String>> _tags;

  @override
  void initState() {
    super.initState();
    _tags = ref.read(taskRepositoryProvider).taskTagNames(widget.task.id);
  }

  @override
  void didUpdateWidget(covariant _TaskDetailMetadata oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id) {
      _tags = ref.read(taskRepositoryProvider).taskTagNames(widget.task.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final priority = matrixPriorityLabel(task.priority);
    final recurring = task.rrule != null && task.rrule!.isNotEmpty;
    final notes = (task.notes ?? '').trim();
    final theme = Theme.of(context);
    return FutureBuilder<List<String>>(
      future: _tags,
      builder: (context, snap) {
        final tags = snap.data ?? const <String>[];
        final hasChips =
            priority != null || task.pinned || recurring || tags.isNotEmpty;
        if (!hasChips && notes.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasChips)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (priority != null)
                      Chip(
                        key: const ValueKey<String>('task-detail-priority'),
                        avatar: const Icon(Icons.flag_outlined, size: 16),
                        label: Text('Priority: $priority'),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (task.pinned)
                      const Chip(
                        avatar: Icon(Icons.push_pin, size: 16),
                        label: Text('Pinned'),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (recurring)
                      const Chip(
                        avatar: Icon(Icons.repeat, size: 16),
                        label: Text('Recurring'),
                        visualDensity: VisualDensity.compact,
                      ),
                    for (final tag in tags)
                      Chip(
                        label: Text('#$tag'),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              if (notes.isNotEmpty) ...[
                if (hasChips) const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.notes_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(notes, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

abstract class _TaskDetailBase extends ConsumerWidget {
  const _TaskDetailBase();
  String get taskId;
  String get occurrenceDate;
}
