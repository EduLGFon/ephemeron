import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/platform/app_permissions.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';

import '../application/quick_add_controller.dart';
import '../application/quick_add_draft.dart';
import '../application/quick_create_request.dart';

import 'package:ephemeron/domain/alarms/alarm_preset.dart';

import 'compact/compact_countdown.dart';
import 'compact/compact_event.dart';
import 'compact/compact_habit.dart';
import 'compact/compact_note.dart';
import 'compact/compact_task.dart';
import 'detail/task_detail_pane.dart';
import 'detail/event_detail_pane.dart';
import 'detail/habit_detail_pane.dart';
import 'quick_add_pill.dart';
import 'summary.dart';
import 'widgets/type_segmented_control.dart';

String fabErrorMessage(AppLocalizations l10n, String? code) {
  return switch (code) {
    'no_calendar' => l10n.fabNoCalendar,
    'move_failed' => l10n.fabMoveFailed,
    'read_only' => l10n.fabReadOnly,
    'conflict' => l10n.fabConflict,
    'unsupported_restored_draft' => l10n.fabUnsupportedRestoredDraft,
    'invalid_planned_end' => l10n.fabInvalidPlannedEnd,
    'invalid_rrule' => l10n.fabInvalidRrule,
    'save_failed' => l10n.fabSaveFailed,
    _ => l10n.fabSaveFailed,
  };
}

class PillShell extends ConsumerStatefulWidget {
  const PillShell({super.key});

  @override
  ConsumerState<PillShell> createState() => _PillShellState();
}

class _PillShellState extends ConsumerState<PillShell>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  bool _closing = false;
  final GlobalKey _layoutKey = GlobalKey();
  late final AnimationController _sheetController;

  /// Renders the open sheet on the Overlay instead of in the pill's own
  /// slot. A Scaffold only gives its floatingActionButton slot the FAB box,
  /// so the sheet must escape it to get real screen constraints.
  final OverlayPortalController _sheetPortal = OverlayPortalController();

  /// Captured controller for the shell-level open flag. [ref] cannot be used
  /// from [dispose], so the notifier is saved when the state mounts.
  late final StateController<bool> _pillOpen;

  /// Touch-down position of the drag-handle swipe and the net travel since,
  /// so a small slow swipe can maximize just like a fast fling.
  Offset? _handleDown;
  double _handleTravel = 0;

  /// Net upward travel (logical px) after which the sheet starts expanding
  /// while the finger is still down.
  static const double _maximizeDragPx = 30;

  @override
  void initState() {
    super.initState();
    _pillOpen = ref.read(quickCreatePillOpenProvider.notifier);
    _sheetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _open || _closing) return;
      final pending = ref.read(quickCreateRequestProvider);
      if (pending != null) _openPill(pending);
    });
  }

  @override
  void dispose() {
    // [ref] is unsafe here and Riverpod rejects provider writes during
    // dispose/finalize, so a synchronous reset would throw. Defer the reset
    // through the controller captured in initState; the mounted guard skips
    // the write when the provider (and its container) is already gone.
    final pillOpen = _pillOpen;
    if (pillOpen.mounted) {
      unawaited(
        Future<void>.microtask(() {
          if (!pillOpen.mounted) return;
          pillOpen.state = false;
        }),
      );
    }
    _sheetController.dispose();
    super.dispose();
  }

  void _openPill([QuickCreateRequest? request]) {
    if (!mounted) return;
    if (_open && !_closing) {
      // Already open: apply the new request to the live sheet instead of
      // dropping it, so nested edits switch the editor content in place.
      if (request != null) {
        unawaited(ref.read(quickAddControllerProvider.notifier).open(request));
      }
      return;
    }
    // Cancel an in-flight close so a rapid reopen does not leave the sheet
    // half-dismissed.
    if (_closing) {
      _closing = false;
      _sheetController.stop();
    }
    _pillOpen.state = true;
    setState(() => _open = true);
    // The portal is unmounted while the pill is closed, so showing it after
    // the state flip lets the overlay child attach on the rebuild.
    if (!_sheetPortal.isShowing) _sheetPortal.show();
    unawaited(ref.read(quickAddControllerProvider.notifier).open(request));
    if (AppMotion.reduced(context)) {
      _sheetController.value = 1;
    } else {
      _sheetController.forward(from: 0);
    }
  }

  void _close() {
    if (!_open || _closing) return;
    _closing = true;
    _pillOpen.state = false;
    if (ref.read(quickCreateRequestProvider) != null) {
      ref.read(quickCreateRequestProvider.notifier).state = null;
    }
    ref.read(quickAddControllerProvider.notifier).close();
    if (AppMotion.reduced(context)) {
      _sheetPortal.hide();
      setState(() => _open = false);
      _sheetController.value = 0;
      _closing = false;
      return;
    }
    _sheetController.reverse().whenComplete(() {
      if (!mounted) {
        _closing = false;
        return;
      }
      // Hide the overlay explicitly instead of relying on the rebuild to
      // detach it, so the portal lifecycle stays deterministic.
      _sheetPortal.hide();
      setState(() => _open = false);
      _closing = false;
    });
  }

  void _resetHandleDrag() {
    _handleDown = null;
    _handleTravel = 0;
  }

  Future<void> _submit() async {
    final notifier = ref.read(quickAddControllerProvider.notifier);
    final state = ref.read(quickAddControllerProvider);
    if (state.busy || !notifier.canSubmit) return;
    final draft = state.draft;
    final hasReminder = switch (draft) {
      EventDraft d => d.reminderMinutes.isNotEmpty,
      TaskDraft d => d.reminderMinutes.isNotEmpty,
      HabitDraft d => d.reminderMinute != null,
      NoteDraft() => false,
      CountdownDraft() => true,
    };
    final preset = switch (draft) {
      EventDraft d => d.alarmPreset,
      TaskDraft d => d.alarmPreset,
      HabitDraft d => d.alarmPreset,
      NoteDraft() => null,
      CountdownDraft d => d.alarmPreset,
    };
    if (hasReminder || preset != null) {
      await AppPermissions.ensureAlarmPrereqs(
        context,
        exactAlarm: preset != null && preset != AlarmPreset.notification,
        fullScreen: preset != null && preset != AlarmPreset.notification,
      );
      if (!mounted) return;
    }
    final ok = await notifier.submit();
    if (!mounted) return;
    if (!ok) {
      final latest = ref.read(quickAddControllerProvider);
      final l10n = AppLocalizations.of(context);
      final message = fabErrorMessage(l10n, latest.error);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } else {
      _close();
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
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openPill();
        });
      }
    });
    ref.listen<QuickCreateRequest?>(quickCreateRequestProvider, (
      previous,
      next,
    ) {
      if (next != null && next != previous) {
        final request = next;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openPill(request);
        });
      }
    });

    final state = ref.watch(quickAddControllerProvider);
    final notifier = ref.read(quickAddControllerProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final maximized = state.maximized;

    if (!_open) {
      return SizedBox(
        height: 48,
        child: FilledButton.icon(
          key: const ValueKey<String>('quick-create-pill'),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.surfaceContainerHigh,
            foregroundColor: scheme.onSurface,
            side: BorderSide(color: scheme.primary, width: 1.5),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.x16),
          ),
          onPressed: _openPill,
          icon: const Icon(Icons.add),
          label: Text(_kindLabel(l10n, state.kind)),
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
    final curve = CurvedAnimation(
      parent: _sheetController,
      curve: DsMotion.standard,
    );
    final now = ref.read(quickAddClockProvider)();
    final summary = quickAddSummary(state.draft, l10n, now);

    // The open sheet renders on the Overlay, where it always receives real
    // screen constraints: a Scaffold only gives its floatingActionButton slot
    // the FAB box, which squeezed the card and pushed its header half
    // off-screen. The linked child stays in that slot so [PopScope] keeps
    // registering with the route that hosts the pill.
    return OverlayPortal(
      controller: _sheetPortal,
      overlayChildBuilder: (sheetContext) {
        final viewInsets = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: FadeTransition(
                opacity: curve,
                child: Semantics(
                  button: true,
                  label: l10n.fabClose,
                  child: GestureDetector(
                    key: const ValueKey<String>('quick-create-barrier'),
                    onTap: _close,
                    child: Container(
                      color: scheme.scrim.withValues(alpha: 0.54),
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    DsSpace.x8,
                    DsSpace.x8,
                    DsSpace.x8,
                    DsSpace.x8 + viewInsets,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final width = math.min(560.0, constraints.maxWidth);
                      final height = maximized
                          ? constraints.maxHeight
                          : math.min(
                              constraints.maxHeight,
                              math.max(320.0, constraints.maxHeight * 0.72),
                            );
                      // Wide windows have room to centre the compact sheet;
                      // narrow ones keep the familiar bottom-sheet alignment.
                      final wide =
                          constraints.maxWidth >= DsBreakpoints.compact;
                      return Align(
                        alignment: maximized || wide
                            ? Alignment.center
                            : Alignment.bottomCenter,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.06),
                            end: Offset.zero,
                          ).animate(curve),
                          child: FadeTransition(
                            opacity: curve,
                            child: AnimatedContainer(
                              duration: AppMotion.reduced(context)
                                  ? Duration.zero
                                  : DsMotion.normal,
                              curve: DsMotion.standard,
                              width: width,
                              height: height,
                              child: Material(
                                key: const ValueKey<String>(
                                  'quick-create-card',
                                ),
                                color: scheme.surface,
                                elevation: 8,
                                shadowColor: scheme.shadow,
                                borderRadius: BorderRadius.circular(
                                  DsRadius.r24,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: <Widget>[
                                    if (!maximized)
                                      Semantics(
                                        button: true,
                                        label: l10n.fabMaximize,
                                        child: Listener(
                                          // Raw pointer tracking works for
                                          // touch, mouse and trackpad. The
                                          // GestureDetector below keeps the tap
                                          // shortcut and its semantics action.
                                          onPointerDown: (event) {
                                            _handleDown = event.localPosition;
                                            _handleTravel = 0;
                                          },
                                          onPointerMove: (event) {
                                            final down = _handleDown;
                                            if (down == null) return;
                                            _handleTravel =
                                                event.localPosition.dy -
                                                down.dy;
                                            // Expand as soon as the swipe
                                            // passes the threshold, while the
                                            // pointer is still down.
                                            if (_handleTravel <=
                                                -_maximizeDragPx) {
                                              notifier.setMaximized(true);
                                            }
                                          },
                                          onPointerUp: (_) =>
                                              _resetHandleDrag(),
                                          onPointerCancel: (_) =>
                                              _resetHandleDrag(),
                                          child: GestureDetector(
                                            key: const ValueKey<String>(
                                              'quick-create-drag-handle',
                                            ),
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () =>
                                                notifier.setMaximized(true),
                                            child: SizedBox(
                                              height: 44,
                                              child: Center(
                                                child: Container(
                                                  width: 32,
                                                  height: 4,
                                                  decoration: BoxDecoration(
                                                    color: scheme
                                                        .onSurfaceVariant
                                                        .withValues(alpha: 0.4),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          DsRadius.pill,
                                                        ),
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
                                          vertical: DsSpace.x4,
                                        ),
                                        child: Row(
                                          children: <Widget>[
                                            IconButton(
                                              icon: const Icon(
                                                Icons.close_fullscreen,
                                              ),
                                              tooltip: l10n.fabCollapse,
                                              onPressed: () =>
                                                  notifier.setMaximized(false),
                                            ),
                                            if (state.isEdit)
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.delete_outline,
                                                ),
                                                onPressed: () =>
                                                    notifier.deleteLoaded(),
                                              ),
                                            Expanded(
                                              child:
                                                  TypeSegmentedControl<
                                                    QuickAddKind
                                                  >(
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
                                        child:
                                            TypeSegmentedControl<QuickAddKind>(
                                              segments: segments,
                                              selected: state.kind,
                                              onChanged: notifier.setKind,
                                            ),
                                      ),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.all(
                                          DsSpace.x16,
                                        ),
                                        child:
                                            (state.mode ==
                                                    QuickCreateMode.detail &&
                                                state.kind ==
                                                    QuickAddKind.event &&
                                                state.entityId != null)
                                            ? EventDetailPane(
                                                eventId: state.entityId!,
                                                onEdit: () => ref
                                                    .read(
                                                      quickAddControllerProvider
                                                          .notifier,
                                                    )
                                                    .enterEditMode(),
                                                onClose: _close,
                                                occurrenceStartMs:
                                                    state.occurrenceStartMs,
                                              )
                                            : (state.mode ==
                                                      QuickCreateMode.detail &&
                                                  state.kind ==
                                                      QuickAddKind.task &&
                                                  state.entityId != null)
                                            ? TaskDetailPane(
                                                taskId: state.entityId!,
                                                onEdit: () => ref
                                                    .read(
                                                      quickAddControllerProvider
                                                          .notifier,
                                                    )
                                                    .enterEditMode(),
                                                onClose: _close,
                                                occurrenceStartMs:
                                                    state.occurrenceStartMs,
                                              )
                                            : (state.mode ==
                                                      QuickCreateMode.detail &&
                                                  state.kind ==
                                                      QuickAddKind.habit &&
                                                  state.entityId != null)
                                            ? HabitDetailPane(
                                                habitId: state.entityId!,
                                                onEdit: () => ref
                                                    .read(
                                                      quickAddControllerProvider
                                                          .notifier,
                                                    )
                                                    .enterEditMode(),
                                                onClose: _close,
                                                occurrenceStartMs:
                                                    state.occurrenceStartMs,
                                              )
                                            : _layoutFor(state.kind, maximized),
                                      ),
                                    ),
                                    if (!maximized &&
                                        state.mode != QuickCreateMode.detail)
                                      Padding(
                                        padding: const EdgeInsets.all(
                                          DsSpace.x8,
                                        ),
                                        child: Row(
                                          children: <Widget>[
                                            IconButton(
                                              icon: const Icon(
                                                Icons.open_in_full,
                                              ),
                                              tooltip: l10n.fabMaximize,
                                              onPressed: () =>
                                                  notifier.setMaximized(true),
                                            ),
                                            Expanded(
                                              child: Text(
                                                summary,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                            Semantics(
                                              button: true,
                                              label: _createLabel(
                                                l10n,
                                                state.kind,
                                              ),
                                              child: Tooltip(
                                                message: _createLabel(
                                                  l10n,
                                                  state.kind,
                                                ),
                                                child: FilledButton(
                                                  onPressed:
                                                      (state.busy ||
                                                          !notifier.canSubmit)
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
                                    else if (state.mode !=
                                        QuickCreateMode.detail)
                                      Padding(
                                        padding: const EdgeInsets.all(
                                          DsSpace.x12,
                                        ),
                                        child: SizedBox(
                                          width: double.infinity,
                                          child: FilledButton(
                                            onPressed:
                                                (state.busy ||
                                                    !notifier.canSubmit)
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
                                                : Text(
                                                    _createLabel(
                                                      l10n,
                                                      state.kind,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (maximized) {
            notifier.setMaximized(false);
          } else {
            _close();
          }
        },
        child: const SizedBox.shrink(),
      ),
    );
  }
}
