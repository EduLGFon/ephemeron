part of '../task_action_sheet.dart';

mixin _TaskActionSheetView
    on _TaskActionSheetBase, _TaskActionSheetActions, _TaskActionSheetSections {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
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
        final isMs = isMicrosoftTask(
          taskMicrosoftAccount: task.microsoftAccount,
          listMicrosoftAccount: list?.microsoftAccount,
        );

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
              ),
              const Divider(height: 1),
              if (!isMs)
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
              if (!isMs &&
                  !done &&
                  !wontDo &&
                  !isProjectedOccurrence &&
                  (task.plannedStart == null || task.plannedStart!.isEmpty) &&
                  (task.plannedEnd == null || task.plannedEnd!.isEmpty) &&
                  (task.plannedDate == null || task.plannedDate!.isEmpty))
                ListTile(
                  leading: const Icon(Icons.schedule_outlined),
                  title: Text(TodayStrings.of(context).scheduleNextFreeSlot),
                  onTap: () async {
                    final navigator = Navigator.of(context);
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    final container = ProviderScope.containerOf(context);
                    var popped = false;
                    try {
                      final parts = occurrenceDate.split('-');
                      final day = DateTime(
                        int.parse(parts[0]),
                        int.parse(parts[1]),
                        int.parse(parts[2]),
                      );
                      final range = CalendarRange(
                        fromUtc: DateTime(day.year, day.month, day.day).toUtc(),
                        toUtc: DateTime(
                          day.year,
                          day.month,
                          day.day + 1,
                        ).toUtc(),
                      );
                      final coordinator = ref.read(
                        calendarCacheCoordinatorProvider,
                      );
                      await coordinator
                          .ensureRange(range)
                          .timeout(const Duration(seconds: 5));
                      final fromMs = range.fromUtc.millisecondsSinceEpoch;
                      final toMs = range.toUtc.millisecondsSinceEpoch;
                      final occurrences =
                          await (db.select(db.occurrenceCache)
                                ..where(
                                  (c) =>
                                      c.startUtc.isSmallerOrEqualValue(toMs) &
                                      c.endUtc.isBiggerOrEqualValue(fromMs),
                                )
                                ..orderBy([
                                  (c) => OrderingTerm.asc(c.startUtc),
                                ]))
                              .get();
                      final openTasks =
                          await (db.select(db.tasks)..where(
                                (t) =>
                                    t.deletedAt.isNull() &
                                    t.completedAt.isNull() &
                                    t.wontDo.equals(false) &
                                    t.parentId.isNull(),
                              ))
                              .get();
                      final slot = suggestNextFreeSlot(
                        occurrences: occurrences,
                        tasks: openTasks,
                        task: task,
                        day: day,
                      );
                      navigator.pop();
                      popped = true;
                      if (slot == null) {
                        if (messenger != null && navigator.mounted) {
                          showAppSnackBar(
                            navigator.context,
                            TodayStrings.of(navigator.context).noFreeSlots,
                          );
                        }
                        return;
                      }
                      final dayKey =
                          '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
                      String iso(int minute) {
                        final dt = DateTime(
                          day.year,
                          day.month,
                          day.day,
                          minute ~/ 60,
                          minute % 60,
                        );
                        final y = dt.year.toString().padLeft(4, '0');
                        final m = dt.month.toString().padLeft(2, '0');
                        final d = dt.day.toString().padLeft(2, '0');
                        final h = dt.hour.toString().padLeft(2, '0');
                        final min = dt.minute.toString().padLeft(2, '0');
                        return '$y-$m-${d}T$h:$min';
                      }

                      await repo.updateTask(
                        taskId,
                        plannedDate: () => dayKey,
                        plannedStart: () => iso(slot.startMinute),
                        plannedEnd: () => iso(slot.endMinute),
                      );
                      container
                          .read(occurrenceDirtyProvider.notifier)
                          .markDirty();
                      AppFeedback.success();
                      if (messenger != null && navigator.mounted) {
                        showAppSnackBar(
                          navigator.context,
                          TodayStrings.of(navigator.context)
                              .scheduledNextFreeSlot,
                        );
                      }
                    } catch (_) {
                      if (!popped && navigator.mounted) {
                        navigator.pop();
                      }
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
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('Open tasks'),
                onTap: () {
                  final router = GoRouter.maybeOf(context);
                  Navigator.of(context).pop();
                  router?.go('/tab1');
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
              _buildSubtasks(context, repo, isMs: isMs, list: list),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}
