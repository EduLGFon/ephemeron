part of '../matrix_board.dart';

/// Accepts task drops for a stored priority (0 is the unclassified tray).
class _DropZone extends ConsumerWidget {
  const _DropZone({
    required this.priority,
    required this.mode,
    required this.builder,
  });

  final int priority;
  final MatrixMode mode;
  final Widget Function(BuildContext context, bool hovering) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DragTarget<Task>(
      onWillAcceptWithDetails: (details) {
        final task = details.data;
        if (task.priority == priority) return false;
        // Microsoft tasks sync two-way: priority changes push normally.
        return true;
      },
      onAcceptWithDetails: (details) async {
        final task = details.data;
        if (task.priority == priority) return;
        final now = DateTime.now();
        final dueDate = task.dueDate == null
            ? null
            : DateTime.tryParse(task.dueDate!);
        final oldQuadrant = classifyTask(
          priority: task.priority,
          dueDate: dueDate,
          now: now,
        );
        await ref
            .read(taskRepositoryProvider)
            .updateTask(task.id, priority: priority);
        final newQuadrant = classifyTask(
          priority: priority,
          dueDate: dueDate,
          now: now,
        );
        if (mode == MatrixMode.auto &&
            oldQuadrant == newQuadrant &&
            context.mounted) {
          final label = matrixPriorityLabel(priority);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Priority set to ${label ?? priority}'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
      builder: (context, candidateData, rejectedData) =>
          builder(context, candidateData.isNotEmpty),
    );
  }
}
