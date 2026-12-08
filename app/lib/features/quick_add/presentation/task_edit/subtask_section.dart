import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ephemeron/core/ui/app_feedback.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';

class SubtaskSection extends ConsumerWidget {
  const SubtaskSection({super.key, required this.taskId, this.onAdd});

  final String taskId;
  final Future<void> Function()? onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subsAsync = ref.watch(subtasksProvider(taskId));
    return subsAsync.maybeWhen(
      data: (subs) {
        final done = subs.where((s) => s.completedAt != null).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Subtasks $done/${subs.length}'),
            for (final s in subs)
              CheckboxListTile(
                key: ValueKey('subtask-${s.id}'),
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
                  tooltip: 'Duplicate',
                  onPressed: () => _duplicateSubtask(context, ref, s),
                ),
              ),
            TextButton.icon(
              key: const ValueKey('add-subtask'),
              onPressed: () {
                if (onAdd != null) {
                  onAdd!();
                } else {
                  _addSubtask(context, ref);
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('Add subtask'),
            ),
          ],
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }

  Future<void> _addSubtask(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add subtask'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Title'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.isEmpty || !context.mounted) return;
    try {
      await ref
          .read(taskRepositoryProvider)
          .createTask(title: title, parentId: taskId);
      if (!context.mounted) return;
      AppFeedback.success();
    } catch (_) {
      if (!context.mounted) return;
      // ignore
    }
  }

  Future<void> _duplicateSubtask(
    BuildContext context,
    WidgetRef ref,
    Task subtask,
  ) async {
    try {
      await ref
          .read(taskRepositoryProvider)
          .duplicateTask(subtask.id, includeSubtasks: false);
      if (!context.mounted) return;
      AppFeedback.success();
    } catch (_) {
      // ignore
    }
  }
}
