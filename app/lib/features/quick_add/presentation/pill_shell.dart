import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ephemeron/core/design/tokens.dart';

import '../application/quick_add_controller.dart';
import '../application/quick_add_draft.dart';
import 'compact/compact_countdown.dart';
import 'compact/compact_event.dart';
import 'compact/compact_habit.dart';
import 'compact/compact_note.dart';
import 'compact/compact_task.dart';
import 'quick_add_pill.dart';
import 'widgets/type_segmented_control.dart';

import 'package:ephemeron/l10n/src/app_localizations.dart';

class PillShell extends ConsumerStatefulWidget {
  const PillShell({super.key});

  @override
  ConsumerState<PillShell> createState() => _PillShellState();
}

class _PillShellState extends ConsumerState<PillShell> {
  bool _open = false;
  final GlobalKey _layoutKey = GlobalKey();

  void _openPill() {
    setState(() => _open = true);
    ref.read(quickAddControllerProvider.notifier).open();
  }

  void _close() {
    setState(() => _open = false);
    ref.read(quickAddControllerProvider.notifier).close();
  }

  Future<void> _submit() async {
    final notifier = ref.read(quickAddControllerProvider.notifier);
    final state = ref.read(quickAddControllerProvider);
    if (state.busy || !notifier.canSubmit) return;
    final ok = await notifier.submit();
    if (!mounted) return;
    if (!ok) {
      final latest = ref.read(quickAddControllerProvider);
      final l10n = AppLocalizations.of(context);
      final message = latest.error == 'no_calendar'
          ? l10n.fabNoCalendar
          : l10n.fabSaveFailed;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } else {
      setState(() => _open = false);
    }
  }

  String _kindLabel(AppLocalizations l10n, QuickAddKind kind) {
    return switch (kind) {
      QuickAddKind.event => l10n.fabTypeEvent,
      QuickAddKind.task => l10n.fabTypeTask,
      QuickAddKind.habit => l10n.fabTypeHabit,
      QuickAddKind.note => l10n.fabTypeNote,
      QuickAddKind.countdown => l10n.fabTypeCountdown,
    };
  }

  String _createLabel(AppLocalizations l10n, QuickAddKind kind) {
    return switch (kind) {
      QuickAddKind.event => l10n.fabCreateEvent,
      QuickAddKind.task => l10n.fabCreateTask,
      QuickAddKind.habit => l10n.fabCreateHabit,
      QuickAddKind.note => l10n.fabCreateNote,
      QuickAddKind.countdown => l10n.fabCreateCountdown,
    };
  }

  Widget _layoutFor(QuickAddKind kind, bool maximized) {
    switch (kind) {
      case QuickAddKind.event:
        return EventQuickAddLayout(key: _layoutKey, maximized: maximized);
      case QuickAddKind.task:
        return TaskQuickAddLayout(key: _layoutKey, maximized: maximized);
      case QuickAddKind.habit:
        return HabitQuickAddLayout(key: _layoutKey, maximized: maximized);
      case QuickAddKind.note:
        return NoteQuickAddLayout(key: _layoutKey, maximized: maximized);
      case QuickAddKind.countdown:
        return CountdownQuickAddLayout(key: _layoutKey, maximized: maximized);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(quickCreatePillRequestProvider, (previous, next) {
      if (next != previous) {
        _openPill();
      }
    });

    final state = ref.watch(quickAddControllerProvider);
    final notifier = ref.read(quickAddControllerProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final maximized = state.maximized;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;

    if (!_open) {
      return Center(
        child: SizedBox(
          height: 56,
          child: FilledButton.icon(
            key: const ValueKey<String>('quick-create-pill'),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.surfaceContainerHigh,
              foregroundColor: scheme.onSurface,
              shape: const StadiumBorder(),
            ),
            onPressed: _openPill,
            icon: const Icon(Icons.add),
            label: Text(_kindLabel(l10n, state.kind)),
          ),
        ),
      );
    }

    final segments = <TypeSegment<QuickAddKind>>[
      TypeSegment(value: QuickAddKind.event, label: l10n.fabTypeEvent),
      TypeSegment(value: QuickAddKind.task, label: l10n.fabTypeTask),
      TypeSegment(value: QuickAddKind.habit, label: l10n.fabTypeHabit),
      TypeSegment(value: QuickAddKind.note, label: l10n.fabTypeNote),
      TypeSegment(value: QuickAddKind.countdown, label: l10n.fabTypeCountdown),
    ];

    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!_open) return;
        if (maximized) {
          notifier.setMaximized(false);
        } else {
          _close();
        }
      },
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Semantics(
              button: true,
              label: l10n.fabClose,
              child: GestureDetector(
                key: const ValueKey<String>('quick-create-barrier'),
                onTap: _close,
                child: Container(color: Colors.black54),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: EdgeInsets.only(bottom: viewInsets),
                  child: AnimatedContainer(
                    duration: DsMotion.slow,
                    margin: const EdgeInsets.all(8),
                    constraints: BoxConstraints(
                      maxHeight: maximized
                          ? screenHeight - viewInsets
                          : (screenHeight - viewInsets) * 0.72,
                    ),
                    child: Material(
                      key: const ValueKey<String>('quick-create-card'),
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(DsRadius.r24),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: <Widget>[
                          if (!maximized)
                            Semantics(
                              button: true,
                              label: maximized
                                  ? l10n.fabCollapse
                                  : l10n.fabMaximize,
                              child: GestureDetector(
                                key: const ValueKey<String>(
                                  'quick-create-drag-handle',
                                ),
                                onTap: () => notifier.setMaximized(true),
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 20,
                                    ),
                                    child: Container(
                                      width: 32,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: scheme.onSurfaceVariant
                                            .withValues(alpha: 0.4),
                                        borderRadius: BorderRadius.circular(
                                          DsRadius.pill,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: DsSpace.x8,
                              ),
                              child: Row(
                                children: <Widget>[
                                  IconButton(
                                    icon: const Icon(Icons.close_fullscreen),
                                    tooltip: l10n.fabCollapse,
                                    onPressed: () =>
                                        notifier.setMaximized(false),
                                  ),
                                  Expanded(
                                    child: TypeSegmentedControl<QuickAddKind>(
                                      segments: segments,
                                      selected: state.kind,
                                      onChanged: notifier.setKind,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (!maximized)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: DsSpace.x8,
                              ),
                              child: TypeSegmentedControl<QuickAddKind>(
                                segments: segments,
                                selected: state.kind,
                                onChanged: notifier.setKind,
                              ),
                            ),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(DsSpace.x16),
                              child: _layoutFor(state.kind, maximized),
                            ),
                          ),
                          if (!maximized)
                            Padding(
                              padding: const EdgeInsets.all(DsSpace.x8),
                              child: Row(
                                children: <Widget>[
                                  IconButton(
                                    icon: const Icon(Icons.open_in_full),
                                    tooltip: l10n.fabMaximize,
                                    onPressed: () =>
                                        notifier.setMaximized(true),
                                  ),
                                  Expanded(
                                    child: Text(
                                      state.kind.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  Semantics(
                                    button: true,
                                    label: _createLabel(l10n, state.kind),
                                    child: Tooltip(
                                      message: _createLabel(l10n, state.kind),
                                      child: FilledButton(
                                        onPressed:
                                            (state.busy || !notifier.canSubmit)
                                            ? null
                                            : _submit,
                                        child: state.busy
                                            ? const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(Icons.check),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.all(DsSpace.x12),
                              child: SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: (state.busy || !notifier.canSubmit)
                                      ? null
                                      : _submit,
                                  child: state.busy
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Text(_createLabel(l10n, state.kind)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
