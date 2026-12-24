// Task row for the matrix board. Compact single-line presentation keeps the
// quadrants dense: title and due metadata share one line, priority stays on the
// border and semantics, and the row remains tap-to-edit with a separate
// complete control. Draggable wrapping stays at the outer edge so drag/drop
// semantics do not change.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/core/time/time.dart';

import '../../../core/design/components/app_wheel.dart';
import '../../../core/design/components/visuals.dart';
import '../../../core/design/tokens.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/tasks/eisenhower.dart';
import '../application/tasks_providers.dart';
import '../../quick_add/presentation/open_quick_add.dart';

// Compact row metrics. The ~30dp visual row height is an explicit density
// trade-off accepted by the owner (matrix-compact-rows contract): it is
// intentionally below the 48dp vertical touch-target guideline so many more
// tasks fit in each quadrant. Rows still grow naturally under large text
// scaling. The checkbox keeps a compact 22dp hit width aligned to the field
// edge so its margin stays tight and the title keeps the available width.
const double _rowHeight = 30;
const double _checkSize = 18;
const double _checkmarkSize = 12;
const double _checkHitWidth = 22;

class MatrixTaskRow extends ConsumerWidget {
  const MatrixTaskRow({super.key, required this.task, required this.draggable});

  final Task task;
  final bool draggable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = _MatrixTaskRowContent(task: task);
    if (!draggable) return content;
    return LongPressDraggable<Task>(
      data: task,
      feedback: _TaskDragFeedback(title: task.title),
      childWhenDragging: Opacity(
        opacity: 0.4,
        child: _MatrixTaskRowContent(task: task),
      ),
      child: content,
    );
  }
}

class _MatrixTaskRowContent extends ConsumerWidget {
  const _MatrixTaskRowContent({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final visual = visualPriority(task.priority);
    final priorityStyle = visual > 0 ? styleForVisualPriority(visual) : null;
    final late = _isLate();
    final due = _dueLabel(context);
    final completed = task.completedAt != null;
    final parts = <String>[
      task.title,
      ?due,
      ?priorityStyle?.label,
      if (late) 'Overdue',
      if (completed) 'Completed',
    ];
    final titleStyle = text.bodyMedium?.copyWith(
      color: completed
          ? scheme.onSurfaceVariant
          : (late ? scheme.error : scheme.onSurface),
      decoration: completed ? TextDecoration.lineThrough : null,
      decorationColor: scheme.onSurfaceVariant,
    );
    final dueStyle = text.bodySmall?.copyWith(
      color: late ? scheme.error : scheme.onSurfaceVariant,
    );
    void openEditor() => openQuickAddTaskEditContext(context, taskId: task.id);

    final row = Row(
      children: [
        _MatrixCheckbox(
          completed: completed,
          onToggle: () => _complete(context, ref),
        ),
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            checked: completed,
            label: parts.join(', '),
            onTap: openEditor,
            child: InkWell(
              onTap: openEditor,
              excludeFromSemantics: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _rowHeight),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    2,
                    0,
                    DsSpace.x4,
                    0,
                  ),
                  child: ExcludeSemantics(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                        ),
                        if (due != null) ...[
                          const SizedBox(width: DsSpace.x4),
                          Flexible(
                            child: Text(
                              due,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: dueStyle,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    final borderColor = priorityStyle?.foreground(theme.brightness);
    final decorated = borderColor == null
        ? row
        : Container(
            decoration: BoxDecoration(
              border: Border.all(color: borderColor, width: 1.5),
              borderRadius: BorderRadius.circular(DsRadius.r8),
            ),
            child: row,
          );
    return Material(type: MaterialType.transparency, child: decorated);
  }

  String? _dueLabel(BuildContext context) {
    final raw = task.dueDate;
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;

    final minutes = task.dueTime;
    final time = minutes == null
        ? null
        : DeviceDateFormat.time(
            context,
            DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60),
          );
    final today = dateKey(DateTime.now());
    if (dateKey(parsed) == today) return time ?? 'Today';

    final date = DeviceDateFormat.shortDate(context, parsed);
    if (_isLate() && time != null) return '$date, $time';
    return date;
  }

  bool _isLate() {
    final raw = task.dueDate;
    if (raw == null || raw.isEmpty) return false;
    final today = dateKey(DateTime.now());
    final parsed = DateTime.tryParse(raw);
    return parsed == null
        ? raw.compareTo(today) < 0
        : dateKey(parsed).compareTo(today) < 0;
  }

  Future<void> _complete(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(taskRepositoryProvider);
    AppFeedback.success();
    await repo.completeTask(task.id);
    if (!context.mounted) return;
    showUndoSnackBar(
      context,
      'Completed "${task.title}"',
      onUndo: () => repo.uncompleteTask(task.id),
    );
  }
}

class _MatrixCheckbox extends StatelessWidget {
  const _MatrixCheckbox({required this.completed, required this.onToggle});

  final bool completed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      checked: completed,
      button: onToggle != null,
      label: completed ? 'Mark incomplete' : 'Mark complete',
      onTap: onToggle,
      child: ExcludeSemantics(
        // Compact hit width aligned to the field edge keeps the checkbox
        // margin tight and maximizes the title width.
        child: SizedBox(
          width: _checkHitWidth,
          height: _rowHeight,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: InkResponse(
              onTap: onToggle,
              excludeFromSemantics: true,
              radius: 14,
              child: Container(
                width: _checkSize,
                height: _checkSize,
                decoration: BoxDecoration(
                  color: completed ? scheme.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(DsRadius.r8),
                  border: Border.all(
                    color: completed ? scheme.primary : scheme.outline,
                    width: 1.5,
                  ),
                ),
                child: AppCheckmark(
                  checked: completed,
                  size: _checkmarkSize,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskDragFeedback extends StatelessWidget {
  const _TaskDragFeedback({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsRadius.r8),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpace.x8,
            vertical: DsSpace.x4,
          ),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ),
    );
  }
}
