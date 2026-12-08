// Compact and maximized habit quick-add layout.
//
// Habits have no description field. The compact surface carries the title,
// section chip, four wheels and four presets; the maximized surface adds the
// conditional and secondary fields in HabitMaximizedFields.
import 'dart:async';

import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart' show HabitSection;
import 'package:ephemeron/features/habits/application/habits_providers.dart'
    show habitSectionsProvider;
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/habit_edit/habit_delete.dart';
import 'package:ephemeron/features/quick_add/presentation/habit_edit/habit_parity.dart';
import 'package:ephemeron/features/quick_add/presentation/maximized/maximized_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/preset_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/time_columns.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_alternatives.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

const Key kHabitSectionChipKey = ValueKey<String>('habit-section-chip');
const Key kHabitPresetsKey = ValueKey<String>('habit-presets');

class HabitQuickAddLayout extends ConsumerStatefulWidget {
  const HabitQuickAddLayout({super.key, required this.maximized});

  final bool maximized;

  @override
  ConsumerState<HabitQuickAddLayout> createState() =>
      _HabitQuickAddLayoutState();
}

class _HabitQuickAddLayoutState extends ConsumerState<HabitQuickAddLayout> {
  static const List<_HabitPreset> _presets = <_HabitPreset>[
    _DailyHabitPreset(),
    _WeekdaysHabitPreset(),
    _ThreePerWeekHabitPreset(),
    _Every2DaysHabitPreset(),
  ];

  /// Frequency labels only change with the locale, so keep them across draft
  /// ticks instead of rebuilding the wheel list on every keystroke.
  List<_FrequencyChoice>? _choicesCache;
  AppLocalizations? _choicesL10n;

  List<_FrequencyChoice> _choicesFor(AppLocalizations l10n) {
    final cached = _choicesCache;
    if (cached != null && identical(_choicesL10n, l10n)) return cached;
    final choices = _frequencyChoices(l10n);
    _choicesCache = choices;
    _choicesL10n = l10n;
    return choices;
  }

  void _update(HabitDraft Function(HabitDraft) update, {FabField? userField}) {
    ref.read(quickAddControllerProvider.notifier).updateDraft((current) {
      if (current is! HabitDraft) return current;
      return update(current);
    }, userField: userField);
  }

  void _setFrequency(String key) {
    _update((draft) => _withFrequency(draft, key), userField: FabField.repeat);
  }

  void _togglePreset(_HabitPreset preset) {
    final current = ref.read(quickAddControllerProvider).draft;
    if (current is! HabitDraft) return;
    final now = ref.read(quickAddClockProvider)();
    final active = preset.isActive(current, now);
    _update(
      (draft) => active ? preset.undo(draft, now) : preset.apply(draft, now),
      userField: FabField.repeat,
    );
  }

  void _openOverlay({
    required String title,
    required List<WheelEntry> entries,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
    List<Widget>? presets,
  }) {
    showBigWheelOverlay<void>(
      context,
      title: title,
      entries: entries,
      selectedIndex: selectedIndex,
      onSelected: onSelected,
      presets: presets,
    );
  }

  Future<void> _addSection() async {
    final name = await askHabitSectionName(context);
    if (!mounted || name == null || name.trim().isEmpty) return;
    await createAndSelectHabitSection(
      ref,
      name: name,
      onSelected: (id) => _update(
        (draft) => draft.copyWith(sectionId: id),
        userField: FabField.container,
      ),
    );
  }

  void _openSectionOverlay(
    HabitDraft draft,
    List<HabitSection> sections,
    AppLocalizations l10n,
  ) {
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabNone),
      for (final section in sections)
        WheelEntry(label: section.name, value: section.id),
    ];
    var selected = entries.indexWhere(
      (entry) => entry.value == draft.sectionId,
    );
    if (selected < 0) selected = 0;
    _openOverlay(
      title: l10n.fabSection,
      entries: entries,
      selectedIndex: selected,
      onSelected: (index) {
        if (!mounted) return;
        final sectionId = entries[index].value as String?;
        _update(
          (d) => d.copyWith(sectionId: sectionId),
          userField: FabField.container,
        );
      },
      presets: <Widget>[
        habitNewSectionChip(
          onPressed: (overlayContext) {
            // Close the wheel overlay before opening the name prompt.
            Navigator.of(overlayContext).pop();
            unawaited(_addSection());
          },
        ),
      ],
    );
  }

  Future<void> _openColumnOverlay(
    int column,
    HabitDraft draft,
    AppLocalizations l10n,
  ) async {
    switch (column) {
      case 0:
        final choices = _choicesFor(l10n);
        final picked = await showOptionsInput<String>(
          context,
          title: l10n.fabRepeat,
          options: <String, String>{
            for (final choice in choices) choice.label: choice.key,
          },
          selected: _frequencyKey(draft),
        );
        if (!mounted) return;
        if (picked != null) _setFrequency(picked);
      case 1:
        final entries = habitGoalEntries(l10n);
        final picked = await showOptionsInput<String>(
          context,
          title: l10n.fabGoal,
          options: <String, String>{
            for (var i = 0; i < kHabitGoalTypes.length; i++)
              entries[i].label: kHabitGoalTypes[i],
          },
          selected: draft.goalType ?? 'check',
        );
        if (!mounted) return;
        if (picked != null) {
          _update((d) => d.copyWith(goalType: picked));
        }
      case 2:
        final value = await askHabitFreeAmount(
          context,
          initial: draft.goalAmount,
        );
        if (!mounted) return;
        if (value != null || draft.goalAmount != null) {
          _update((d) => d.copyWith(goalAmount: value));
        }
      case 3:
      case 4:
        final value = await showTimeInput(
          context,
          minuteOfDay: draft.reminderMinute ?? 8 * 60,
          title: l10n.fabRemind,
        );
        if (!mounted) return;
        if (value != null) {
          _update(
            (d) => d.copyWith(reminderMinute: value == -1 ? null : value),
            userField: FabField.time,
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(quickAddControllerProvider);
    final draft = state.draft;
    final sections = ref.watch(habitSectionsProvider).value ?? <HabitSection>[];
    if (draft is! HabitDraft) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final now = ref.read(quickAddClockProvider)();
    final section = sections.cast<HabitSection?>().firstWhere(
      (item) => item?.id == draft.sectionId,
      orElse: () => null,
    );
    final sectionLabel = section == null
        ? l10n.fabSection
        : '${l10n.fabSection}: ${section.name}';

    final choices = _choicesFor(l10n);
    final frequencyIndex = choices.indexWhere(
      (choice) => choice.key == _frequencyKey(draft),
    );
    final columns = <WheelColumnSpec>[
      WheelColumnSpec(
        label: l10n.fabRepeat,
        entries: [
          for (final choice in choices) WheelEntry(label: choice.label),
        ],
        selectedIndex: frequencyIndex < 0 ? 0 : frequencyIndex,
        loop: true,
        onSelected: (index) => _setFrequency(choices[index].key),
      ),
      WheelColumnSpec(
        label: l10n.fabGoal,
        entries: habitGoalEntries(l10n),
        selectedIndex: habitGoalIndex(draft.goalType),
        loop: true,
        onSelected: (index) =>
            _update((d) => d.copyWith(goalType: kHabitGoalTypes[index])),
      ),
      WheelColumnSpec(
        label: l10n.fabAmount,
        entries: habitAmountEntries(l10n),
        selectedIndex: habitAmountIndex(draft.goalAmount),
        loop: true,
        onSelected: (index) =>
            _update((d) => d.copyWith(goalAmount: habitAmountValue(index))),
      ),
      ...timeWheelColumns(
        label: l10n.fabRemind,
        minuteOfDay: draft.reminderMinute ?? 8 * 60,
        onChanged: (value) => _update(
          (d) => d.copyWith(reminderMinute: value),
          userField: FabField.time,
        ),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(child: TokenizedTitleField(hintText: l10n.fabTitleHint)),
              const SizedBox(width: DsSpace.x8),
              Flexible(
                child: ActionChip(
                  key: kHabitSectionChipKey,
                  label: Text(
                    sectionLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () => _openSectionOverlay(draft, sections, l10n),
                ),
              ),
              if (state.isEdit && state.entityId != null) ...<Widget>[
                const SizedBox(width: DsSpace.x4),
                IconButton(
                  key: kHabitDeleteKey,
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete habit',
                  onPressed: () => deleteHabitWithUndo(
                    context: context,
                    ref: ref,
                    habitId: state.entityId!,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: DsSpace.x16),
          SharedBandWheelRow(
            columns: columns,
            onTapColumn: (index) => _openColumnOverlay(index, draft, l10n),
          ),
          if (!widget.maximized) ...<Widget>[
            const SizedBox(height: DsSpace.x8),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    l10n.fabAmount,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: DsSpace.x8),
                SizedBox(
                  width: 96,
                  child: HabitFreeAmountField(
                    value: draft.goalAmount,
                    onChanged: (value) =>
                        _update((d) => d.copyWith(goalAmount: value)),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: DsSpace.x12),
          PresetRow<_HabitPreset>(
            key: kHabitPresetsKey,
            presets: _presets,
            isActive: (preset) => preset.isActive(draft, now),
            onSelected: _togglePreset,
            labelOf: (preset) => preset.label(l10n),
          ),
          if (widget.maximized)
            HabitMaximizedFields(draft: draft, l10n: l10n, update: _update),
        ],
      ),
    );
  }
}

typedef _FrequencyChoice = ({String key, String label});

List<_FrequencyChoice> _frequencyChoices(AppLocalizations l10n) =>
    <_FrequencyChoice>[
      (key: 'daily', label: l10n.fabDailyPreset),
      (key: 'weekdays', label: l10n.fabWeekdaysPreset),
      (key: 'three', label: l10n.fabThreePerWeek),
      (key: 'twoDays', label: l10n.fabEvery2Days),
      (key: 'weekly', label: l10n.streamCaptureRepeatWeekly),
      (key: 'interval', label: l10n.fabEveryNDays),
    ];

String _frequencyKey(HabitDraft draft) => switch (draft.frequency) {
  'weekdays' => 'weekdays',
  'weekly' => draft.weeklyTarget == 3 ? 'three' : 'weekly',
  'interval' => draft.intervalDays == 2 ? 'twoDays' : 'interval',
  _ => 'daily',
};

/// Keeps only the fields belonging to the selected frequency so stale mode
/// settings never leak into another repeat mode.
HabitDraft _withFrequencyFields(
  HabitDraft draft,
  String frequency, {
  int? weeklyTarget,
  int? intervalDays,
}) {
  return draft.copyWith(
    frequency: frequency,
    weekdaysMask: frequency == 'weekdays' ? draft.weekdaysMask : 0,
    weeklyTarget: frequency == 'weekly' ? (weeklyTarget ?? 1) : null,
    intervalDays: frequency == 'interval' ? (intervalDays ?? 2) : null,
  );
}

HabitDraft _withFrequency(HabitDraft draft, String key) => switch (key) {
  'weekdays' => _withFrequencyFields(draft, 'weekdays'),
  'three' => _withFrequencyFields(draft, 'weekly', weeklyTarget: 3),
  'twoDays' => _withFrequencyFields(draft, 'interval', intervalDays: 2),
  'weekly' => _withFrequencyFields(draft, 'weekly', weeklyTarget: 1),
  'interval' => _withFrequencyFields(draft, 'interval', intervalDays: 2),
  _ => _withFrequencyFields(draft, 'daily'),
};

/// Pure frequency presets. Pressing an active preset restores the defaults of
/// the fields it touched; no other draft field is modified.
abstract class _HabitPreset {
  const _HabitPreset();

  String get id;

  String label(AppLocalizations l10n);

  HabitDraft apply(HabitDraft draft, DateTime now);

  HabitDraft undo(HabitDraft draft, DateTime now);

  bool isActive(HabitDraft draft, DateTime now);
}

class _DailyHabitPreset extends _HabitPreset {
  const _DailyHabitPreset();

  @override
  String get id => 'daily';

  @override
  String label(AppLocalizations l10n) => l10n.fabDailyPreset;

  @override
  HabitDraft apply(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, 'daily');

  @override
  HabitDraft undo(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, HabitDraft.defaults(now).frequency);

  @override
  bool isActive(HabitDraft draft, DateTime now) => draft.frequency == 'daily';
}

class _WeekdaysHabitPreset extends _HabitPreset {
  const _WeekdaysHabitPreset();

  @override
  String get id => 'weekdays';

  @override
  String label(AppLocalizations l10n) => l10n.fabWeekdaysPreset;

  @override
  HabitDraft apply(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, 'weekdays');

  @override
  HabitDraft undo(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, HabitDraft.defaults(now).frequency);

  @override
  bool isActive(HabitDraft draft, DateTime now) =>
      draft.frequency == 'weekdays';
}

class _ThreePerWeekHabitPreset extends _HabitPreset {
  const _ThreePerWeekHabitPreset();

  @override
  String get id => 'three-per-week';

  @override
  String label(AppLocalizations l10n) => l10n.fabThreePerWeek;

  @override
  HabitDraft apply(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, 'weekly', weeklyTarget: 3);

  @override
  HabitDraft undo(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, HabitDraft.defaults(now).frequency);

  @override
  bool isActive(HabitDraft draft, DateTime now) =>
      draft.frequency == 'weekly' && draft.weeklyTarget == 3;
}

class _Every2DaysHabitPreset extends _HabitPreset {
  const _Every2DaysHabitPreset();

  @override
  String get id => 'every-2-days';

  @override
  String label(AppLocalizations l10n) => l10n.fabEvery2Days;

  @override
  HabitDraft apply(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, 'interval', intervalDays: 2);

  @override
  HabitDraft undo(HabitDraft draft, DateTime now) =>
      _withFrequencyFields(draft, HabitDraft.defaults(now).frequency);

  @override
  bool isActive(HabitDraft draft, DateTime now) =>
      draft.frequency == 'interval' && draft.intervalDays == 2;
}
