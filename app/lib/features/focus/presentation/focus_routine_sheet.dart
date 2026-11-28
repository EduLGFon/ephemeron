// Focus routine launcher. Reuses active habit sections and repository logs;
// it deliberately does not introduce another timer or habit-list owner.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_buttons.dart';
import '../../../core/design/components/app_overlays.dart';
import '../../../core/design/tokens.dart';
import '../../../core/design/typography.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../core/ui/empty_state.dart';
import '../../../core/ui/escape_to_close.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/habits/date_key.dart';
import '../../habits/application/habits_providers.dart';
import 'focus_strings.dart';

Future<void> showFocusRoutineSheet(BuildContext context) {
  return showAppSheet<void>(
    context,
    builder: (_) => const EscapeToClose(child: FocusRoutineSheet()),
  );
}

class FocusRoutineSheet extends ConsumerStatefulWidget {
  const FocusRoutineSheet({super.key});

  @override
  ConsumerState<FocusRoutineSheet> createState() => _FocusRoutineSheetState();
}

class _FocusRoutineSheetState extends ConsumerState<FocusRoutineSheet> {
  String? _sectionId;

  void _retry() {
    ref.invalidate(habitSectionsProvider);
    ref.invalidate(habitsProvider(false));
  }

  @override
  Widget build(BuildContext context) {
    final sectionsAsync = ref.watch(habitSectionsProvider);
    final habitsAsync = ref.watch(habitsProvider(false));
    return sectionsAsync.when(
      loading: () => const _RoutineStatus(loading: true),
      error: (_, _) => _RoutineStatus(loading: false, onRetry: _retry),
      data: (sections) => habitsAsync.when(
        loading: () => const _RoutineStatus(loading: true),
        error: (_, _) => _RoutineStatus(loading: false, onRetry: _retry),
        data: (habits) => _content(context, sections, habits),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    List<HabitSection> sections,
    List<Habit> habits,
  ) {
    final strings = FocusStrings.of(context);
    final grouped = <String, List<Habit>>{};
    for (final habit in habits) {
      final sectionId = habit.sectionId;
      if (sectionId != null) {
        grouped.putIfAbsent(sectionId, () => []).add(habit);
      }
    }
    final activeSections = sections
        .where((section) => grouped[section.id]?.isNotEmpty ?? false)
        .toList();
    if (activeSections.isEmpty) {
      return SingleChildScrollView(
        child: Column(
          children: [
            AppSheetHeader(
              title: strings.routineTitle,
              subtitle: strings.routineSubtitle,
            ),
            EmptyState(
              compact: true,
              icon: Icons.checklist_outlined,
              title: strings.noRoutineSections,
              subtitle: strings.noRoutineSectionsDetail,
            ),
          ],
        ),
      );
    }
    final selected = activeSections.firstWhere(
      (section) => section.id == _sectionId,
      orElse: () => activeSections.first,
    );
    final rows = grouped[selected.id]!;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: DsSpace.x16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSheetHeader(
            title: strings.routineTitle,
            subtitle: strings.routineSubtitle,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.x16),
            child: DropdownButtonFormField<String>(
              key: ValueKey(selected.id),
              initialValue: selected.id,
              isExpanded: true,
              decoration: InputDecoration(labelText: strings.habitSection),
              items: [
                for (final section in activeSections)
                  DropdownMenuItem(
                    value: section.id,
                    child: Text(section.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _sectionId = value);
              },
            ),
          ),
          const SizedBox(height: DsSpace.x8),
          for (var i = 0; i < rows.length; i++)
            _RoutineHabitTile(
              key: ValueKey(rows[i].id),
              habit: rows[i],
              order: i + 1,
              dayKey: habitDateKey(DateTime.now()),
            ),
        ],
      ),
    );
  }
}

class _RoutineStatus extends StatelessWidget {
  const _RoutineStatus({required this.loading, this.onRetry});

  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final strings = FocusStrings.of(context);
    return SingleChildScrollView(
      child: Column(
        children: [
          AppSheetHeader(
            title: strings.routineTitle,
            subtitle: strings.routineSubtitle,
          ),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(DsSpace.x24),
              child: CircularProgressIndicator(),
            )
          else
            EmptyState(
              compact: true,
              icon: Icons.error_outline,
              title: strings.routineLoadError,
              actionLabel: strings.retry,
              onAction: onRetry,
            ),
        ],
      ),
    );
  }
}

class _RoutineHabitTile extends ConsumerStatefulWidget {
  const _RoutineHabitTile({
    super.key,
    required this.habit,
    required this.order,
    required this.dayKey,
  });

  final Habit habit;
  final int order;
  final String dayKey;

  @override
  ConsumerState<_RoutineHabitTile> createState() => _RoutineHabitTileState();
}

class _RoutineHabitTileState extends ConsumerState<_RoutineHabitTile> {
  bool _saving = false;

  Future<void> _setDone(bool done) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(habitRepositoryProvider)
          .setDone(widget.habit.id, widget.dayKey, done);
      if (!mounted) return;
      ref.invalidate(habitStreakProvider(widget.habit.id));
      AppFeedback.success();
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, FocusStrings.of(context).routineSaveError);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = FocusStrings.of(context);
    final logsAsync = ref.watch(habitLogsProvider(widget.habit.id));
    final logs = logsAsync.value;
    final done =
        logs?.any((log) => log.dayKey == widget.dayKey && log.done) ?? false;
    final available = logs != null && !_saving;
    return CheckboxListTile(
      value: done,
      onChanged: available ? (value) => _setDone(value ?? false) : null,
      controlAffinity: ListTileControlAffinity.trailing,
      secondary: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '${widget.order}.',
              style: DsType.numeric(Theme.of(context).textTheme.labelLarge!),
            ),
          ),
          if (logs == null)
            if (logsAsync.hasError)
              AppIconButton(
                icon: Icons.refresh,
                tooltip: strings.retry,
                onPressed: () =>
                    ref.invalidate(habitLogsProvider(widget.habit.id)),
              )
            else
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
        ],
      ),
      title: Text(widget.habit.name),
      subtitle: logsAsync.hasError ? Text(strings.routineLogLoadError) : null,
    );
  }
}
