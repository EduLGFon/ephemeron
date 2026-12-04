part of '../task_editor_sheet.dart';

class _SubtaskSection extends ConsumerWidget {
  const _SubtaskSection({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = TasksStrings.of(context);
    final subsAsync = ref.watch(subtasksProvider(task.id));
    return subsAsync.maybeWhen(
      data: (subs) {
        final done = subs.where((s) => s.completedAt != null).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Subtasks $done/${subs.length}'),
            for (final s in subs)
              Builder(
                builder: (context) {
                  return CheckboxListTile(
                    value: s.completedAt != null,
                    onChanged: (_) {
                            final repo = ref.read(taskRepositoryProvider);
                            if (s.completedAt != null) {
                              repo.uncompleteTask(s.id);
                            } else {
                              repo.completeTask(s.id);
                            }
                          },
                    title: Text(s.title),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    secondary: IconButton(
                      key: ValueKey('duplicate-subtask-${s.id}'),
                      icon: const Icon(Icons.copy_outlined),
                      tooltip: strings.duplicateSubtask,
                      onPressed: () => _duplicateSubtask(context, ref, s),
                    ),
                  );
                },
              ),
            TextButton.icon(
                onPressed: () => showTaskEditor(context, parentId: task.id),
                icon: const Icon(Icons.add),
                label: const Text('Add subtask'),
              ),
          ],
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }

  Future<void> _duplicateSubtask(
    BuildContext context,
    WidgetRef ref,
    Task subtask,
  ) async {
    final strings = TasksStrings.of(context);
    try {
      await ref
          .read(taskRepositoryProvider)
          .duplicateTask(subtask.id, includeSubtasks: false);
      ref.read(occurrenceDirtyProvider.notifier).markDirty();
      AppFeedback.success();
      if (!context.mounted) return;
      showAppSnackBar(context, strings.taskDuplicated(subtask.title));
    } catch (_) {
      if (!context.mounted) return;
      showErrorSnackBar(context, strings.couldNotDuplicateTask);
    }
  }
}
