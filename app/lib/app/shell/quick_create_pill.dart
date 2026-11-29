// Centered floating quick-create pill. Tap expands an inline textbox with
// entity, priority and date/time selectors. Creation reuses the quick-add
// repositories and parser so behavior stays at parity with the sheet.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/components/app_wheel.dart';
import '../../core/design/components/wheel_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/platform/app_permissions.dart';
import '../../core/time/picker_memory.dart';
import '../../core/ui/app_feedback.dart';
import '../../data/drift/app_database.dart';
import '../../domain/alarms/alarm_preset.dart';
import '../../domain/alarms/reminder.dart';
import '../../domain/habits/date_key.dart';
import '../../domain/parsing/quick_add_parser.dart';
import '../../features/calendar/application/calendar_providers.dart';
import '../../features/calendar/presentation/event_editor_sheet.dart';
import '../../features/calendar/presentation/google_calendar_colors.dart';
import '../../features/countdowns/application/countdowns_providers.dart';
import '../../features/habits/application/habits_providers.dart';
import '../../features/settings/application/settings_providers.dart';
import '../../features/tasks/application/tasks_providers.dart';
import '../../features/tasks/presentation/quick_add_strings.dart';

part 'quick_create_pill/create.dart';
part 'quick_create_pill/selectors.dart';
part 'quick_create_pill/selectors_countdown.dart';
part 'quick_create_pill/selectors_event.dart';
part 'quick_create_pill/selectors_fields.dart';
part 'quick_create_pill/selectors_habit.dart';
part 'quick_create_pill/selectors_task.dart';

/// Shell-level signal to open the pill. Increment to request open.
final quickCreatePillRequestProvider = StateProvider<int>((ref) => 0);

enum QuickCreateKind { task, event, habit, countdown }

/// Icons mirror the quick-add sheet so both entry points read the same way.
extension _QuickCreateKindView on QuickCreateKind {
  IconData get icon => switch (this) {
    QuickCreateKind.task => Icons.task_alt,
    QuickCreateKind.event => Icons.event_outlined,
    QuickCreateKind.habit => Icons.repeat,
    QuickCreateKind.countdown => Icons.timer_outlined,
  };
}

/// Date shortcuts shown in the pill's vertical date wheel.
enum _PillDate { none, today, tomorrow, in30Days, pickDate }

class QuickCreatePill extends ConsumerStatefulWidget {
  const QuickCreatePill({super.key});

  @visibleForTesting
  static void debugResetLastKind() {
    _QuickCreatePillState._lastKind = QuickCreateKind.task;
  }

  @override
  ConsumerState<QuickCreatePill> createState() => _QuickCreatePillState();
}

class _QuickCreatePillState extends ConsumerState<QuickCreatePill> {
  static QuickCreateKind _lastKind = QuickCreateKind.task;

  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _expanded = false;
  bool _busy = false;
  bool _fullscreen = false;
  double _dragDy = 0;
  QuickCreateKind _kind = _lastKind;
  QuickAddParsed? _parsed;
  DateTime? _pickedDate;
  TimeOfDay? _pickedTime;
  bool _dueCleared = false;
  DateTime? _plannedDate;
  String? _selectedListId;
  int _dateWheelNonce = 0;
  bool _pickingDate = false;
  int _plannedDateWheelNonce = 0;
  bool _pickingPlannedDate = false;

  // Explicit wheel choices override the typed shorthand until the typed
  // recurrence/date changes. The booleans distinguish "not chosen" from a
  // deliberate None.
  bool _taskRepeatSet = false;
  String? _taskRepeat;
  bool _eventRepeatSet = false;
  String? _eventRepeat;

  // Task.
  int _taskReminderOffset = ReminderOptions.atTime;
  String? _taskAlarm;
  bool _taskPinned = false;

  // Event.
  String? _eventCalendarId;
  bool _eventAllDay = false;
  int _eventAllDayDays = 1;
  int _eventDurationMin = 60;
  String? _eventColorId;
  String? _eventTimezone;
  bool _eventMeet = false;
  int _eventReminderOffset = ReminderOptions.m10;
  String? _eventAlarm;

  // Habit.
  String _habitFrequency = 'daily';
  bool _habitFrequencyTouched = false;
  int _habitWeekdaysMask = 127;
  int _habitWeeklyTarget = 3;
  int _habitIntervalDays = 2;
  String? _habitSectionId;
  bool _habitReminderOn = false;
  TimeOfDay? _habitReminder;
  String? _habitAlarm;

  // Countdown.
  bool _countdownYearly = false;
  bool _countdownShowAge = false;
  int _countdownAlertDays = 3;
  TimeOfDay _countdownAlertTime = const TimeOfDay(hour: 9, minute: 0);
  String? _countdownAlarm;

  @override
  void initState() {
    super.initState();
    _kind = _lastKind;
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _open() {
    if (_expanded) {
      _focusNode.requestFocus();
      return;
    }
    setState(() => _expanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _close({bool clear = false}) {
    if (!_expanded && !clear) return;
    setState(() {
      _expanded = false;
      _busy = false;
      _fullscreen = false;
      _dragDy = 0;
      if (clear) _resetFields();
    });
  }

  void _resetFields() {
    _controller.clear();
    _parsed = null;
    _pickedDate = null;
    _pickedTime = null;
    _dueCleared = false;
    _plannedDate = null;
    _selectedListId = null;
    _dateWheelNonce = 0;
    _pickingDate = false;
    _plannedDateWheelNonce = 0;
    _pickingPlannedDate = false;
    _taskRepeatSet = false;
    _taskRepeat = null;
    _eventRepeatSet = false;
    _eventRepeat = null;
    _taskReminderOffset = ReminderOptions.atTime;
    _taskAlarm = null;
    _taskPinned = false;
    _eventCalendarId = null;
    _eventAllDay = false;
    _eventAllDayDays = 1;
    _eventDurationMin = 60;
    _eventColorId = null;
    _eventTimezone = null;
    _eventMeet = false;
    _eventReminderOffset = ReminderOptions.m10;
    _eventAlarm = null;
    _habitFrequency = 'daily';
    _habitFrequencyTouched = false;
    _habitWeekdaysMask = 127;
    _habitWeeklyTarget = 3;
    _habitIntervalDays = 2;
    _habitSectionId = null;
    _habitReminderOn = false;
    _habitReminder = null;
    _habitAlarm = null;
    _countdownYearly = false;
    _countdownShowAge = false;
    _countdownAlertDays = 3;
    _countdownAlertTime = const TimeOfDay(hour: 9, minute: 0);
    _countdownAlarm = null;
  }

  /// Shared state mutation for the part files, which cannot call the
  /// protected [State.setState] directly.
  void _update(VoidCallback fn) => setState(fn);

  void _onChanged(String value) {
    final next = value.trim().isEmpty ? null : parseQuickAdd(value);
    setState(() {
      final previousDue = _parsed?.due;
      final previousRrule = _parsed?.rrule;
      _parsed = next;
      if (next?.due != previousDue) _dueCleared = false;
      if (next?.rrule != previousRrule) {
        _taskRepeatSet = false;
        _taskRepeat = null;
        _eventRepeatSet = false;
        _eventRepeat = null;
        _applyHabitRrule(next?.rrule);
      }
    });
  }

  /// Switching the entity never clears the typed text; only the active kind
  /// (and the remembered default) changes.
  void _selectKind(QuickCreateKind kind) {
    if (_kind == kind) return;
    setState(() {
      _kind = kind;
      _lastKind = kind;
    });
  }

  _PillDate? get _selectedDateChoice {
    if (_kind == QuickCreateKind.task &&
        (_dueCleared || _effectiveDue == null)) {
      return _PillDate.none;
    }
    final due = _effectiveDue;
    if (_isToday(due)) return _PillDate.today;
    if (_isTomorrow(due)) return _PillDate.tomorrow;
    if (_kind == QuickCreateKind.countdown &&
        (due == null || _isInDays(due, 30))) {
      return _PillDate.in30Days;
    }
    if (_isPickedOtherDay) return _PillDate.pickDate;
    return null;
  }

  bool get _isPickedOtherDay {
    final picked = _pickedDate;
    return picked != null && !_isToday(picked) && !_isTomorrow(picked);
  }

  void _setPickedDate(DateTime date) {
    final current = _effectiveDue;
    setState(() {
      _dueCleared = false;
      _pickedDate = DateTime(
        date.year,
        date.month,
        date.day,
        current?.hour ?? 0,
        current?.minute ?? 0,
      );
    });
  }

  void _selectDate(_PillDate? choice) {
    switch (choice) {
      case _PillDate.none:
        setState(() {
          _dueCleared = true;
          _pickedDate = null;
          _pickedTime = null;
        });
      case _PillDate.today:
        _setPickedDate(DateTime.now());
      case _PillDate.tomorrow:
        _setPickedDate(DateTime.now().add(const Duration(days: 1)));
      case _PillDate.in30Days:
        _setPickedDate(DateTime.now().add(const Duration(days: 30)));
      case _PillDate.pickDate:
        unawaited(_pickDate());
      case null:
        break;
    }
  }

  DateTime? get _effectiveDue {
    if (_dueCleared) return null;
    final base = _pickedDate ?? _parsed?.due;
    if (base == null) return null;
    final time = _pickedTime;
    if (time != null) {
      return DateTime(base.year, base.month, base.day, time.hour, time.minute);
    }
    if (_pickedDate != null && _parsed?.due != null) {
      final p = _parsed!.due!;
      if (p.hour != 0 || p.minute != 0) {
        return DateTime(base.year, base.month, base.day, p.hour, p.minute);
      }
    }
    return base;
  }

  String? get _effectiveTaskRepeat =>
      _taskRepeatSet ? _taskRepeat : _parsed?.rrule;

  String? get _effectiveEventRepeat =>
      _eventRepeatSet ? _eventRepeat : _parsed?.rrule;

  /// Visual priority (0 none, 1 = P1 .. 4 = P4) is derived from the parsed
  /// "-pN" token, the same way quick_add_sheet derives its wheel value. The
  /// typed text stays the single source of truth, so the wheel can never
  /// disagree with the priority that will actually be saved.
  int get _visualPriority {
    final priority = _parsed?.priority ?? 0;
    return priority == 0 ? 0 : 5 - priority;
  }

  int get _effectivePriority => _parsed?.priority ?? 0;

  /// Rewrites the "-pN" token to [visual] (0 clears it) and reparses. Selecting
  /// None therefore removes the parsed priority instead of only hiding a
  /// separate wheel state, so the effective priority becomes None as well.
  void _setPriority(int visual) {
    final pattern = RegExp(
      r'(?<![\p{L}\p{N}_-])-p[1-4](?![\p{L}\p{N}_-])',
      unicode: true,
      caseSensitive: false,
    );
    var text = _controller.text
        .replaceAll(pattern, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (visual > 0) {
      text = text.isEmpty ? '-p$visual' : '$text -p$visual';
    }
    if (text == _controller.text) return;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onChanged(text);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = _effectiveDue ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10, 12, 31),
    );
    if (picked == null || !mounted) return;
    _setPickedDate(picked);
  }

  /// Planned date is independent of the due date, so it keeps its own state
  /// and picker memory. Selecting a planned day never moves the due date.
  void _selectPlannedDate(_PillDate? choice) {
    switch (choice) {
      case _PillDate.none:
        setState(() => _plannedDate = null);
      case _PillDate.today:
        _setPlannedDate(DateTime.now());
      case _PillDate.tomorrow:
        _setPlannedDate(DateTime.now().add(const Duration(days: 1)));
      case _PillDate.pickDate:
        unawaited(_pickPlannedDate());
      case _PillDate.in30Days:
      case null:
        break;
    }
  }

  void _setPlannedDate(DateTime date) {
    setState(() {
      _plannedDate = DateTime(date.year, date.month, date.day);
    });
  }

  Future<void> _pickPlannedDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _plannedDate ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10, 12, 31),
    );
    if (picked == null || !mounted) return;
    _setPlannedDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(quickCreatePillRequestProvider, (_, _) => _open());
    final scheme = Theme.of(context).colorScheme;
    final canSubmit =
        !_busy && _parsed != null && _parsed!.title.trim().isNotEmpty;
    return _expanded
        ? _buildExpandedLayer(context, scheme, canSubmit)
        : _buildCollapsed(context, scheme);
  }

  Widget _buildCollapsed(BuildContext context, ColorScheme scheme) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.x16),
        child: AnimatedContainer(
          duration: DsMotion.normal,
          curve: DsMotion.standard,
          constraints: const BoxConstraints(maxWidth: 220),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(DsRadius.pill),
            // An outline (not outlineVariant) keeps the capsule edge legible
            // on both light and dark surfaces at large text scales.
            border: Border.all(color: scheme.outline),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.14),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey<String>('quick-create-pill'),
              borderRadius: BorderRadius.circular(DsRadius.pill),
              onTap: _open,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.add, size: DsIcon.md, color: scheme.primary),
                    const SizedBox(width: DsSpace.x8),
                    Flexible(
                      child: Text(
                        'Quick create',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: scheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Expanded pill: a full-bleed dismiss barrier with the card floating above
  /// it. Both live inside the shell route, so any entity sheet pushed later
  /// paints on top of the pill (N8); no separate high overlay is created.
  Widget _buildExpandedLayer(
    BuildContext context,
    ColorScheme scheme,
    bool canSubmit,
  ) {
    final media = MediaQuery.of(context);
    final topPadding = media.padding.top;
    // Fullscreen ends above the system navigation inset. The keyboard inset
    // still wins: the options scroll instead of hiding under it.
    final bottomPadding = _fullscreen ? media.padding.bottom : 0.0;
    final available =
        media.size.height -
        media.viewInsets.bottom -
        topPadding -
        bottomPadding;
    final maxHeight = _fullscreen
        ? available
        : (available - 96).clamp(160.0, 420.0);
    return Stack(
      key: const ValueKey<String>('quick-create-layer'),
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey<String>('quick-create-barrier'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _close(),
          ),
        ),
        Align(
          alignment: _fullscreen ? Alignment.topCenter : Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(
              left: DsSpace.x16,
              right: DsSpace.x16,
              top: _fullscreen ? topPadding : 0,
              bottom: _fullscreen ? bottomPadding : DsSpace.x8,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
              child: _buildExpandedCard(
                context,
                scheme,
                canSubmit,
                fullscreenHeight: _fullscreen ? available : null,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpandedCard(
    BuildContext context,
    ColorScheme scheme,
    bool canSubmit, {
    double? fullscreenHeight,
  }) {
    return Material(
      type: MaterialType.transparency,
      child: AnimatedContainer(
        key: const ValueKey<String>('quick-create-card'),
        duration: DsMotion.normal,
        curve: DsMotion.standard,
        // In fullscreen the card fills the available height; the Flexible
        // selector area absorbs the extra space instead of leaving a gap.
        constraints: fullscreenHeight == null
            ? null
            : BoxConstraints(minHeight: fullscreenHeight),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(DsRadius.r24),
          border: Border.all(color: scheme.outline),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: scheme.shadow.withValues(alpha: 0.2),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildDragHandle(context),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.x8,
                0,
                DsSpace.x8,
                DsSpace.x8,
              ),
              child: _buildInputRow(context, scheme, canSubmit),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: _buildSelectors(context, scheme),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDragHandle(BuildContext context) {
    return Semantics(
      button: true,
      label: _fullscreen ? 'Collapse quick create' : 'Expand quick create',
      child: GestureDetector(
        key: const ValueKey<String>('quick-create-drag-handle'),
        behavior: HitTestBehavior.opaque,
        // Tap-to-toggle keeps the affordance usable without a drag gesture.
        onTap: () => setState(() => _fullscreen = !_fullscreen),
        onVerticalDragStart: (_) => _dragDy = 0,
        onVerticalDragUpdate: (details) => _dragDy += details.delta.dy,
        onVerticalDragCancel: () => _dragDy = 0,
        onVerticalDragEnd: (_) {
          if (_dragDy < -40 && !_fullscreen) {
            setState(() => _fullscreen = true);
          } else if (_dragDy > 40 && _fullscreen) {
            setState(() => _fullscreen = false);
          }
          _dragDy = 0;
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.x8),
          child: Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(DsRadius.pill),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInputRow(
    BuildContext context,
    ColorScheme scheme,
    bool canSubmit,
  ) {
    final strings = QuickAddStrings.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: TextField(
            key: const ValueKey<String>('quick-create-input'),
            controller: _controller,
            focusNode: _focusNode,
            onChanged: _onChanged,
            onSubmitted: (_) => _save(),
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: _hint(strings),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey<String>('quick-create-close'),
          icon: const Icon(Icons.close, size: DsIcon.sm),
          onPressed: () => _close(),
          tooltip: strings.close,
          visualDensity: VisualDensity.compact,
        ),
        IconButton.filled(
          key: const ValueKey<String>('quick-create-submit'),
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.arrow_upward, size: DsIcon.sm),
          onPressed: canSubmit ? _save : null,
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  TimeOfDay get _displayTime {
    final picked = _pickedTime;
    if (picked != null) return picked;
    final due = _effectiveDue;
    if (due != null && (due.hour != 0 || due.minute != 0)) {
      return TimeOfDay.fromDateTime(due);
    }
    if (_kind == QuickCreateKind.event) {
      return TimeOfDay.fromDateTime(_eventStartFor(DateTime.now(), due));
    }
    return TimeOfDay.fromDateTime(due ?? DateTime.now());
  }

  void _setTime({int? hour, int? minute}) {
    final current = _displayTime;
    setState(() {
      if (_effectiveDue == null) {
        final now = DateTime.now();
        _pickedDate = DateTime(now.year, now.month, now.day);
        _dueCleared = false;
      }
      _pickedTime = TimeOfDay(
        hour: hour ?? current.hour,
        minute: minute ?? current.minute,
      );
    });
  }

  Future<void> _onDateWheelChanged(_PillDate choice) async {
    if (choice == _PillDate.pickDate) {
      if (_pickingDate) return;
      _pickingDate = true;
      final picked = await showDatePicker(
        context: context,
        initialDate: _effectiveDue ?? DateTime.now(),
        firstDate: DateTime(DateTime.now().year - 5),
        lastDate: DateTime(DateTime.now().year + 10, 12, 31),
      );
      if (!mounted) return;
      if (picked == null) {
        setState(() => _dateWheelNonce++);
      } else {
        _setPickedDate(picked);
      }
      _pickingDate = false;
      return;
    }
    _selectDate(choice);
  }

  Future<void> _onPlannedWheelChanged(_PillDate choice) async {
    if (choice == _PillDate.pickDate) {
      if (_pickingPlannedDate) return;
      _pickingPlannedDate = true;
      final picked = await showDatePicker(
        context: context,
        initialDate: _plannedDate ?? DateTime.now(),
        firstDate: DateTime(DateTime.now().year - 5),
        lastDate: DateTime(DateTime.now().year + 10, 12, 31),
      );
      if (!mounted) return;
      if (picked == null) {
        setState(() => _plannedDateWheelNonce++);
      } else {
        _setPlannedDate(picked);
      }
      _pickingPlannedDate = false;
      return;
    }
    _selectPlannedDate(choice);
  }

  String _kindLabel(QuickAddStrings strings, QuickCreateKind kind) =>
      switch (kind) {
        QuickCreateKind.task => strings.typeTask,
        QuickCreateKind.event => strings.typeEvent,
        QuickCreateKind.habit => strings.typeHabit,
        QuickCreateKind.countdown => strings.typeCountdown,
      };

  String _hint(QuickAddStrings strings) => switch (_kind) {
    QuickCreateKind.task => strings.fieldHintTask,
    QuickCreateKind.event => strings.fieldHintEvent,
    QuickCreateKind.habit => strings.fieldHintHabit,
    QuickCreateKind.countdown => strings.fieldHintCountdown,
  };

  bool _isToday(DateTime? d) => _isDay(d, DateTime.now());
  bool _isTomorrow(DateTime? d) =>
      _isDay(d, DateTime.now().add(const Duration(days: 1)));
  bool _isInDays(DateTime? d, int days) =>
      _isDay(d, DateTime.now().add(Duration(days: days)));
  bool _isDay(DateTime? d, DateTime day) =>
      d != null &&
      d.year == day.year &&
      d.month == day.month &&
      d.day == day.day;
}

DateTime _eventStartFor(DateTime now, DateTime? due) {
  final next = now.add(const Duration(hours: 1));
  final nextHour = DateTime(next.year, next.month, next.day, next.hour);
  if (due == null || (due.hour == 0 && due.minute == 0)) {
    if (due == null) return nextHour;
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(due.year, due.month, due.day);
    if (dueDay.isBefore(today)) return nextHour;
    return DateTime(due.year, due.month, due.day, next.hour);
  }
  return due;
}
