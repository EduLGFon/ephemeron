part of '../tasks_screen.dart';

/// Effective date used for Today/Upcoming filters. A planned date wins over
/// the deadline, matching the calendar's task occurrence rule.
String? _effectiveTaskDate(Task task) {
  final start = task.plannedStart;
  if (start != null && start.length >= 10) return start.substring(0, 10);
  return task.plannedDate ?? task.dueDate;
}

bool _isOverdueTask(Task task, String today) {
  if (task.completedAt != null) return false;
  final due = task.dueDate;
  return due != null && due.compareTo(today) < 0;
}

List<Task> _visibleTasks({
  required List<Task> tasks,
  required _TaskFilter filter,
  required String today,
  required TaskSort? sort,
}) {
  final visible = <Task>[];
  for (final task in tasks) {
    if (filter == _TaskFilter.completed) {
      if (task.completedAt == null) continue;
    } else if (filter == _TaskFilter.today || filter == _TaskFilter.upcoming) {
      if (task.completedAt != null) continue;
      final date = _effectiveTaskDate(task);
      if (date == null) continue;
      final compare = date.compareTo(today);
      if (filter == _TaskFilter.today ? compare > 0 : compare <= 0) continue;
    }
    visible.add(task);
  }
  if (sort != null) visible.sort((a, b) => compareTasks(a, b, sort));
  return visible;
}

class _TasksList extends StatefulWidget {
  const _TasksList({
    required this.tasks,
    required this.overdueIds,
    required this.listsById,
    required this.onRescheduleAll,
  });

  final List<Task> tasks;
  final Set<String> overdueIds;
  final Map<String, TaskList> listsById;
  final VoidCallback? onRescheduleAll;

  @override
  State<_TasksList> createState() => _TasksListState();
}

class _TasksListState extends State<_TasksList> {
  // Rows keep their entrance only on their first paint. Rebuilds from
  // completion, filtering or scrolling reuse the plain row so a single
  // change never restaggers the list.
  final Set<String> _entered = <String>{};

  @override
  Widget build(BuildContext context) {
    final overdue = <Task>[];
    final rest = <Task>[];
    for (final task in widget.tasks) {
      (widget.overdueIds.contains(task.id) ? overdue : rest).add(task);
    }
    final ordered = [...overdue, ...rest];
    final hasHeader = overdue.isNotEmpty;
    return RepaintBoundary(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: DsSpace.x48 + DsSpace.x48),
        itemCount: ordered.length + (hasHeader ? 1 : 0),
        itemBuilder: (context, index) {
          if (hasHeader && index == 0) {
            return _OverdueHeader(
              count: overdue.length,
              onRescheduleAll: widget.onRescheduleAll,
            );
          }
          final rowIndex = index - (hasHeader ? 1 : 0);
          return _row(context, ordered[rowIndex], rowIndex);
        },
      ),
    );
  }

  Widget _row(BuildContext context, Task task, int index) {
    // Key the switcher itself by id: a filter change replaces the row in a
    // single frame instead of crossfading two tasks in the same slot.
    Widget content = _TaskItem(
      task: task,
      list: task.listId == null ? null : widget.listsById[task.listId],
      overdue: widget.overdueIds.contains(task.id),
    );
    if (_entered.add(task.id)) {
      content = MotionEnter(index: index, child: content);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.x4),
      child: AppAnimatedSwitcher(
        key: ValueKey('task-${task.id}'),
        child: content,
      ),
    );
  }
}

class _OverdueHeader extends StatelessWidget {
  const _OverdueHeader({required this.count, required this.onRescheduleAll});

  final int count;
  final VoidCallback? onRescheduleAll;

  @override
  Widget build(BuildContext context) {
    final strings = TasksStrings.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.x8),
      child: SectionTitle(
        title: strings.overdue,
        count: count,
        action: AppIconButton(
          icon: Icons.event_repeat,
          tooltip: strings.rescheduleAll,
          semanticLabel: strings.rescheduleAll,
          onPressed: onRescheduleAll,
        ),
      ),
    );
  }
}

class _TasksEmpty extends StatelessWidget {
  const _TasksEmpty({
    required this.filter,
    required this.smart,
    required this.inbox,
    required this.onAddTask,
    required this.onManageLists,
    required this.onEditSmart,
  });

  final _TaskFilter filter;
  final SmartList? smart;
  final bool inbox;
  final VoidCallback onAddTask;
  final VoidCallback onManageLists;
  final VoidCallback onEditSmart;

  @override
  Widget build(BuildContext context) {
    final strings = TasksStrings.of(context);
    if (smart != null) {
      return AppEmptyState(
        icon: Icons.filter_alt_off,
        title: strings.noMatchesTitle,
        message: strings.noMatchesMessage(smart!.name),
        actionLabel: strings.editSmartList,
        onAction: onEditSmart,
      );
    }
    if (inbox && filter == _TaskFilter.completed) {
      return AppEmptyState(
        icon: Icons.check_circle_outline,
        title: strings.inboxCompletedEmptyTitle,
        message: strings.inboxCompletedEmptyMessage,
      );
    }
    if (inbox) {
      return AppEmptyState(
        icon: Icons.inbox_outlined,
        title: strings.inboxEmptyTitle,
        message: strings.inboxEmptyMessage,
        actionLabel: strings.addTask,
        onAction: onAddTask,
      );
    }
    return switch (filter) {
      _TaskFilter.today => AppEmptyState(
        icon: Icons.today_outlined,
        title: strings.todayEmptyTitle,
        message: strings.todayEmptyMessage,
        actionLabel: strings.addTask,
        onAction: onAddTask,
      ),
      _TaskFilter.upcoming => AppEmptyState(
        icon: Icons.event_outlined,
        title: strings.upcomingEmptyTitle,
        message: strings.upcomingEmptyMessage,
        actionLabel: strings.addTask,
        onAction: onAddTask,
      ),
      _TaskFilter.completed => AppEmptyState(
        icon: Icons.check_circle_outline,
        title: strings.completedEmptyTitle,
        message: strings.completedEmptyMessage,
      ),
      _TaskFilter.all => AppEmptyState(
        icon: Icons.checklist_outlined,
        title: strings.emptyTitle,
        message: strings.emptyMessage,
        actionLabel: strings.addTask,
        onAction: onAddTask,
        secondaryLabel: strings.manageListsAction,
        onSecondary: onManageLists,
      ),
    };
  }
}
