// Compact/maximized quick-add layout for countdowns.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/data/drift/app_database.dart'
    show OccurrenceCacheData;
import 'package:ephemeron/features/alarms/presentation/alarm_preset_picker.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/countdown_edit/countdown_link_options.dart'
    show countdownEventLabel, countdownLinkEventsProvider, countdownLinkLabel;
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/preset_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_alternatives.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

abstract class FabPreset<D extends QuickAddDraft> {
  String get id;
  String label(AppLocalizations l10n);
  D apply(D draft, DateTime now);
  bool isActive(D draft, DateTime now);
}

class NewYearCountdownPreset implements FabPreset<CountdownDraft> {
  @override
  String get id => 'new_year';

  @override
  String label(AppLocalizations l10n) => l10n.fabNewYear;

  @override
  CountdownDraft apply(CountdownDraft draft, DateTime now) {
    final year = (now.month == 12 && now.day > 25) ? now.year + 1 : now.year;
    return draft.copyWith(targetDate: DateTime(year, 1, 1), yearlyRepeat: true);
  }

  @override
  bool isActive(CountdownDraft draft, DateTime now) {
    return draft.yearlyRepeat &&
        draft.targetDate.month == 1 &&
        draft.targetDate.day == 1;
  }
}

class Plus30DaysCountdownPreset implements FabPreset<CountdownDraft> {
  @override
  String get id => 'plus_30_days';

  @override
  String label(AppLocalizations l10n) => l10n.fabPlus30Days;

  @override
  CountdownDraft apply(CountdownDraft draft, DateTime now) {
    return draft.copyWith(
      targetDate: dateOnly(now).add(const Duration(days: 30)),
      yearlyRepeat: false,
    );
  }

  @override
  bool isActive(CountdownDraft draft, DateTime now) {
    final expected = dateOnly(now).add(const Duration(days: 30));
    return !draft.yearlyRepeat && dateOnly(draft.targetDate) == expected;
  }
}

class Plus100DaysCountdownPreset implements FabPreset<CountdownDraft> {
  @override
  String get id => 'plus_100_days';

  @override
  String label(AppLocalizations l10n) => l10n.fabPlus100Days;

  @override
  CountdownDraft apply(CountdownDraft draft, DateTime now) {
    return draft.copyWith(
      targetDate: dateOnly(now).add(const Duration(days: 100)),
      yearlyRepeat: false,
    );
  }

  @override
  bool isActive(CountdownDraft draft, DateTime now) {
    final expected = dateOnly(now).add(const Duration(days: 100));
    return !draft.yearlyRepeat && dateOnly(draft.targetDate) == expected;
  }
}

final List<FabPreset<CountdownDraft>> countdownPresets =
    <FabPreset<CountdownDraft>>[
      NewYearCountdownPreset(),
      Plus30DaysCountdownPreset(),
      Plus100DaysCountdownPreset(),
    ];

class CountdownQuickAddLayout extends ConsumerStatefulWidget {
  const CountdownQuickAddLayout({super.key, required this.maximized});

  final bool maximized;

  @override
  ConsumerState<CountdownQuickAddLayout> createState() =>
      _CountdownQuickAddLayoutState();
}

class _CountdownQuickAddLayoutState
    extends ConsumerState<CountdownQuickAddLayout> {
  late final TextEditingController _notesController;
  late final FocusNode _notesFocus;

  static const List<int> _alertOptions = <int>[0, 1, 2, 3, 7, 14, 30];

  @override
  void initState() {
    super.initState();
    final raw = ref.read(quickAddControllerProvider).draft;
    final notes = raw is CountdownDraft ? raw.notes : '';
    _notesController = TextEditingController(text: notes);
    _notesFocus = FocusNode();
  }

  @override
  void dispose() {
    _notesController.dispose();
    _notesFocus.dispose();
    super.dispose();
  }

  DateTime _now() => ref.read(quickAddClockProvider)();

  CountdownDraft _draft() =>
      ref.read(quickAddControllerProvider).draft as CountdownDraft;

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

  void _updateDraft(CountdownDraft next, {FabField? userField}) {
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft((_) => next, userField: userField);
  }

  void _onNotesChanged(String value) {
    _updateDraft(_draft().copyWith(notes: value));
  }

  void _toggleYearly(bool value) {
    _updateDraft(
      _draft().copyWith(yearlyRepeat: value),
      userField: FabField.repeat,
    );
  }

  void _onWheelSelected(int columnIndex, int sourceIndex) {
    final draft = _draft();
    final now = _now();
    final baseYear = now.year - 5;
    int day = draft.targetDate.day;
    int month = draft.targetDate.month;
    int year = draft.targetDate.year;
    int alert = draft.alertOffsetDays;
    switch (columnIndex) {
      case 0:
        day = sourceIndex + 1;
        break;
      case 1:
        month = sourceIndex + 1;
        break;
      case 2:
        year = baseYear + sourceIndex;
        break;
      case 3:
        alert = _alertOptions[sourceIndex];
        break;
    }
    if (columnIndex == 3) {
      _updateDraft(draft.copyWith(alertOffsetDays: alert));
      return;
    }
    final maxDay = _daysInMonth(year, month);
    final clampedDay = day.clamp(1, maxDay);
    final date = DateTime(year, month, clampedDay);
    _updateDraft(draft.copyWith(targetDate: date), userField: FabField.date);
  }

  Future<void> _showBigWheel(BuildContext context, int columnIndex) async {
    final draft = _draft();
    final l10n = AppLocalizations.of(context);
    if (columnIndex <= 2) {
      final picked = await showDateInput(context, initial: draft.targetDate);
      if (!mounted) return;
      if (picked != null) {
        _updateDraft(
          _draft().copyWith(targetDate: dateOnly(picked)),
          userField: FabField.date,
        );
      }
      return;
    }
    final value = await showNumberInput(
      context,
      value: draft.alertOffsetDays,
      title: l10n.fabAlert,
      min: 0,
      max: 365,
    );
    if (!mounted || value == null) return;
    _updateDraft(_draft().copyWith(alertOffsetDays: value));
  }

  void _applyPreset(FabPreset<CountdownDraft> preset) {
    final now = _now();
    final draft = _draft();
    final notifier = ref.read(quickAddControllerProvider.notifier);
    if (preset.isActive(draft, now)) {
      notifier.updateDraft(
        (_) => draft.copyWith(targetDate: dateOnly(now), yearlyRepeat: false),
        userField: FabField.date,
      );
    } else {
      final next = preset.apply(draft, now);
      notifier.updateDraft((_) => next, userField: FabField.date);
    }
  }

  Future<void> _showAlertTime(BuildContext context) async {
    final draft = _draft();
    final l10n = AppLocalizations.of(context);
    final now = _now();
    final hour = draft.alertTimeMinute ~/ 60;
    final minute = draft.alertTimeMinute % 60;
    await showBigWheelOverlay<int>(
      context,
      title: l10n.fabAlertTime,
      entries: List<WheelEntry>.generate(
        24,
        (i) => WheelEntry(label: i.toString().padLeft(2, '0')),
      ),
      selectedIndex: hour.clamp(0, 23),
      onSelected: (i) {
        final current = _draft();
        final m = current.alertTimeMinute % 60;
        _updateDraft(current.copyWith(alertTimeMinute: i * 60 + m));
      },
      dualTime: true,
      secondSelectedIndex: minute.clamp(0, 59),
      onSecondSelected: (mi) {
        final current = _draft();
        final h = current.alertTimeMinute ~/ 60;
        _updateDraft(current.copyWith(alertTimeMinute: h * 60 + mi));
      },
      stepMinutes: 1,
      timePresets: <BigWheelTimePreset>[
        BigWheelTimePreset(
          label: l10n.fabNow,
          hour: now.hour,
          minute: now.minute,
        ),
      ],
    );
  }

  Future<void> _showAlarmStyle(BuildContext context) async {
    final draft = _draft();
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(l10n.fabAlarmStyle),
          content: AlarmPresetPicker(
            value: draft.alarmPreset.id,
            onChanged: (v) {
              _updateDraft(
                _draft().copyWith(
                  alarmPreset:
                      AlarmPreset.tryParse(v) ?? AlarmPreset.notification,
                ),
              );
            },
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.fabApply),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showLinkedTo(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final draft = _draft();
    String? type = draft.linkedType;
    String? linkedId = draft.linkedId;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final tasks =
                ref.watch(openTasksProvider(null)).value ?? const <dynamic>[];
            final habits =
                ref.watch(habitsProvider(false)).value ?? const <dynamic>[];
            final events =
                ref.watch(countdownLinkEventsProvider).value ??
                const <OccurrenceCacheData>[];
            return AlertDialog(
              title: Text(l10n.fabLinkedTo),
              content: SizedBox(
                width: 320,
                height: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Wrap(
                      spacing: DsSpace.x4,
                      children: <Widget>[
                        for (final option in <({String? type, String label})>[
                          (type: null, label: l10n.fabNone),
                          (type: 'task', label: l10n.fabTypeTask),
                          (type: 'habit', label: l10n.fabTypeHabit),
                          (type: 'event', label: l10n.fabTypeEvent),
                        ])
                          FilterChip(
                            label: Text(option.label),
                            selected: type == option.type,
                            onSelected: (_) => setLocal(() {
                              type = option.type;
                              linkedId = null;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: DsSpace.x8),
                    Expanded(
                      child: ListView(
                        shrinkWrap: true,
                        children: <Widget>[
                          if (type == 'task')
                            for (final task in tasks)
                              ListTile(
                                title: Text(task.title as String? ?? ''),
                                onTap: () {
                                  setLocal(() {
                                    type = 'task';
                                    linkedId = task.id as String?;
                                  });
                                },
                              ),
                          if (type == 'habit')
                            for (final habit in habits)
                              ListTile(
                                title: Text(habit.name as String? ?? ''),
                                onTap: () {
                                  setLocal(() {
                                    type = 'habit';
                                    linkedId = habit.id as String?;
                                  });
                                },
                              ),
                          if (type == 'event')
                            for (final occurrence in events)
                              ListTile(
                                title: Text(countdownEventLabel(occurrence)),
                                onTap: () {
                                  setLocal(() {
                                    type = 'event';
                                    linkedId = occurrence.eventId;
                                  });
                                },
                              ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () {
                    if (type != null && linkedId != null) {
                      _updateDraft(
                        _draft().copyWith(linkedType: type, linkedId: linkedId),
                      );
                    } else {
                      _updateDraft(
                        _draft().copyWith(linkedType: null, linkedId: null),
                      );
                    }
                    Navigator.of(ctx).pop();
                  },
                  child: Text(l10n.fabApply),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(quickAddControllerProvider);
    final rawDraft = state.draft;
    // Edit mode exposes the full field set even on the compact surface; the
    // legacy countdown editor showed every field in one place.
    if (rawDraft is! CountdownDraft) {
      return const SizedBox.shrink();
    }
    final draft = rawDraft;
    final l10n = AppLocalizations.of(context);
    final now = _now();
    final baseYear = now.year - 5;

    if (!_notesFocus.hasFocus && _notesController.text != draft.notes) {
      _notesController.text = draft.notes;
      _notesController.selection = TextSelection.collapsed(
        offset: draft.notes.length,
      );
    }

    final dayIndex = (draft.targetDate.day - 1).clamp(0, 30);
    final monthIndex = (draft.targetDate.month - 1).clamp(0, 11);
    final yearIndex = (draft.targetDate.year - baseYear).clamp(0, 55);
    final alertIndex = _alertOptions
        .indexOf(draft.alertOffsetDays)
        .clamp(0, _alertOptions.length - 1);

    final dayEntries = List<WheelEntry>.generate(
      31,
      (i) => WheelEntry(label: '${i + 1}'),
    );
    final monthEntries = List<WheelEntry>.generate(
      12,
      (i) => WheelEntry(label: DeviceDateFormat.shortMonthName(context, i + 1)),
    );
    final yearEntries = List<WheelEntry>.generate(
      56,
      (i) => WheelEntry(label: '${baseYear + i}'),
    );
    final alertEntries = _alertOptions
        .map((d) => WheelEntry(label: '${d}d'))
        .toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: TokenizedTitleField(hintText: l10n.fabTitleHint)),
            const SizedBox(width: DsSpace.x8),
            FilterChip(
              label: Text(l10n.fabYearly),
              selected: draft.yearlyRepeat,
              onSelected: (_) => _toggleYearly(!draft.yearlyRepeat),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.x8),
        AutoGrowTextField(
          controller: _notesController,
          focusNode: _notesFocus,
          hintText: l10n.fabNotesHint,
          minLines: 1,
          maxLines: widget.maximized ? 8 : 4,
          onChanged: _onNotesChanged,
        ),
        const SizedBox(height: DsSpace.x8),
        SharedBandWheelRow(
          columns: <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabDay.toUpperCase(),
              loop: true,
              entries: dayEntries,
              selectedIndex: dayIndex,
              onSelected: (i) => _onWheelSelected(0, i),
            ),
            WheelColumnSpec(
              label: l10n.fabMonth.toUpperCase(),
              loop: true,
              entries: monthEntries,
              selectedIndex: monthIndex,
              onSelected: (i) => _onWheelSelected(1, i),
            ),
            WheelColumnSpec(
              label: l10n.fabYear.toUpperCase(),
              loop: true,
              entries: yearEntries,
              selectedIndex: yearIndex,
              onSelected: (i) => _onWheelSelected(2, i),
            ),
            WheelColumnSpec(
              label: l10n.fabAlert.toUpperCase(),
              loop: true,
              entries: alertEntries,
              selectedIndex: alertIndex,
              onSelected: (i) => _onWheelSelected(3, i),
            ),
          ],
          onTapColumn: (index) => _showBigWheel(context, index),
        ),
        const SizedBox(height: DsSpace.x8),
        PresetRow<FabPreset<CountdownDraft>>(
          presets: countdownPresets,
          isActive: (p) => p.isActive(draft, now),
          onSelected: _applyPreset,
          labelOf: (p) => p.label(l10n),
        ),
        if (widget.maximized || state.isEdit) ...<Widget>[
          const SizedBox(height: DsSpace.x8),
          ToggleTile(
            label: l10n.fabRepeatYearly,
            value: draft.yearlyRepeat,
            onChanged: _toggleYearly,
          ),
          ToggleTile(
            label: l10n.fabShowAge,
            value: draft.showAge,
            onChanged: (v) => _updateDraft(draft.copyWith(showAge: v)),
          ),
          SettingTile(
            label: l10n.fabAlertOffset,
            value: '${draft.alertOffsetDays}d',
            onTap: () => _showBigWheel(context, 3),
          ),
          SettingTile(
            label: l10n.fabAlertTime,
            value:
                '${(draft.alertTimeMinute ~/ 60).toString().padLeft(2, '0')}:${(draft.alertTimeMinute % 60).toString().padLeft(2, '0')}',
            onTap: () => _showAlertTime(context),
          ),
          SettingTile(
            label: l10n.fabAlarmStyle,
            value: draft.alarmPreset.title,
            onTap: () => _showAlarmStyle(context),
          ),
          SettingTile(
            label: l10n.fabLinkedTo,
            value: countdownLinkLabel(l10n, draft.linkedType),
            onTap: () => _showLinkedTo(context),
          ),
        ],
      ],
    );
  }
}
