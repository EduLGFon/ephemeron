// Eisenhower matrix screen: switches between auto classification and stored
// priority grouping, and hosts the board plus task creation entry point.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_headers.dart';
import '../../../core/design/components/app_page.dart';
import '../../../core/design/components/app_states.dart';
import '../../../core/design/tokens.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/tasks/eisenhower.dart';
import '../application/tasks_providers.dart';
import 'matrix_board.dart';

class MatrixScreen extends ConsumerWidget {
  const MatrixScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(openTasksProvider(null));
    final modeAsync = ref.watch(matrixModeProvider);
    // Do not render the Auto board while the saved mode is still loading:
    // a cold start would otherwise flash Auto before Priority arrives. Only a
    // real error falls back to Auto.
    final mode =
        modeAsync.value ?? (modeAsync.hasError ? MatrixMode.auto : null);
    final topInset = MediaQuery.paddingOf(context).top;
    return AppPage(
      header: AppPageHeader(
        padding: EdgeInsets.fromLTRB(
          DsSpace.x8,
          topInset + DsSpace.x8,
          DsSpace.x8,
          DsSpace.x4,
        ),
        title: const Text(
          'Matrix',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      // Dense board: tighter side margins and no expanded-width content cap
      // so the 2x2 grid can use the full viewport.
      padding: const EdgeInsets.fromLTRB(DsSpace.x8, 0, DsSpace.x8, 0),
      maxWidth: double.infinity,
      child: mode == null
          ? const Center(
              child: SizedBox.square(
                dimension: DsSpace.x24,
                child: CircularProgressIndicator(
                  key: Key('matrix-mode-loading'),
                  strokeWidth: 2,
                ),
              ),
            )
          : tasksAsync.when(
              loading: () => const AppSkeletonList(rows: 4),
              error: (e, _) => AppErrorState(
                title: 'Could not load matrix',
                message: 'Check your connection and try again.',
                onRetry: () => ref.invalidate(openTasksProvider(null)),
              ),
              data: (tasks) {
                final grouped = _groupTasks(tasks, mode);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: DsSpace.x4),
                      child: _ModeSelector(mode: mode),
                    ),
                    Expanded(
                      child: MatrixBoard(
                        fields: grouped.fields,
                        unclassified: grouped.unclassified,
                        mode: mode,
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _ModeSelector extends ConsumerWidget {
  const _ModeSelector({required this.mode});

  final MatrixMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void select(MatrixMode next) {
      if (next == mode) return;
      ref.read(matrixModeProvider.notifier).select(next);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep each label on one line: at narrow widths/large text, scale the
        // label down rather than breaking "Priority" mid-word.
        final labelWidth = (constraints.maxWidth / 2 - 64).clamp(40.0, 240.0);
        Widget label(Key key, String text) => KeyedSubtree(
          key: key,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: labelWidth),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, maxLines: 1, softWrap: false),
            ),
          ),
        );
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<MatrixMode>(
            segments: <ButtonSegment<MatrixMode>>[
              ButtonSegment<MatrixMode>(
                value: MatrixMode.auto,
                label: label(const Key('matrix-mode-auto'), 'Auto'),
                icon: const Icon(Icons.auto_awesome_outlined),
              ),
              ButtonSegment<MatrixMode>(
                value: MatrixMode.priority,
                label: label(const Key('matrix-mode-priority'), 'Priority'),
                icon: const Icon(Icons.flag_outlined),
              ),
            ],
            selected: <MatrixMode>{mode},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) select(selection.first);
            },
            style: SegmentedButton.styleFrom(minimumSize: const Size(0, 48)),
            showSelectedIcon: false,
          ),
        );
      },
    );
  }
}

({List<MatrixBoardField> fields, List<Task> unclassified}) _groupTasks(
  List<Task> tasks,
  MatrixMode mode,
) {
  if (mode == MatrixMode.priority) {
    final buckets = <int, List<Task>>{4: [], 3: [], 2: [], 1: []};
    final unclassified = <Task>[];
    for (final task in tasks) {
      final bucket = buckets[task.priority];
      if (bucket == null) {
        unclassified.add(task);
      } else {
        bucket.add(task);
      }
    }
    return (
      fields: [
        for (final priority in const [4, 3, 2, 1])
          MatrixBoardField(
            id: 'p${5 - priority}',
            title: matrixPriorityLabel(priority)!,
            tasks: buckets[priority]!,
            priority: priority,
          ),
      ],
      unclassified: unclassified,
    );
  }

  final groups = <EisenhowerQuadrant, List<Task>>{
    for (final quadrant in EisenhowerQuadrant.values) quadrant: [],
  };
  final now = DateTime.now();
  for (final task in tasks) {
    final dueDate = task.dueDate == null
        ? null
        : DateTime.tryParse(task.dueDate!);
    groups[classifyTask(priority: task.priority, dueDate: dueDate, now: now)]!
        .add(task);
  }
  return (
    fields: [
      MatrixBoardField(
        id: 'doFirst',
        title: 'Do first',
        tasks: groups[EisenhowerQuadrant.doFirst]!,
        priority: 4,
      ),
      MatrixBoardField(
        id: 'schedule',
        title: 'Schedule',
        tasks: groups[EisenhowerQuadrant.schedule]!,
        priority: 3,
      ),
      MatrixBoardField(
        id: 'delegate',
        title: 'Delegate',
        tasks: groups[EisenhowerQuadrant.delegate]!,
        priority: 2,
      ),
      MatrixBoardField(
        id: 'eliminate',
        title: 'Eliminate',
        tasks: groups[EisenhowerQuadrant.eliminate]!,
        priority: 1,
      ),
    ],
    unclassified: groups[EisenhowerQuadrant.unclassified]!,
  );
}
