// Maximized-only habit fields plus the wheel data shared with the compact
// habit layout. All visible text comes from AppLocalizations; all styling from
// the current theme and Ds tokens.
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/core/time/picker_memory.dart' show formatHhmm;
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/habit_edit/habit_parity.dart'
    show askHabitFreeAmount;
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/weekday_mask_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Write-through callback supplied by the habit layout.
typedef HabitDraftUpdate = void Function(
  HabitDraft Function(HabitDraft) update, {
  FabField? userField,
});

const Key kHabitMaxWeekdayMask = ValueKey<String>('habit-max-weekday-mask');
const Key kHabitMaxWeeklyTarget = ValueKey<String>('habit-max-weekly-target');
const Key kHabitMaxInterval = ValueKey<String>('habit-max-interval');
const Key kHabitMaxIncrement = ValueKey<String>('habit-max-increment');
const Key kHabitMaxStartDate = ValueKey<String>('habit-max-start-date');
const Key kHabitMaxDuration = ValueKey<String>('habit-max-duration');
const Key kHabitMaxGoalType = ValueKey<String>('habit-max-goal-type');
const Key kHabitMaxUnit = ValueKey<String>('habit-max-unit');
const Key kHabitMaxAmount = ValueKey<String>('habit-max-amount');
const Key kHabitMaxFreeAmount = ValueKey<String>('habit-max-free-amount');
const Key kHabitMaxReminder = ValueKey<String>('habit-max-reminder');
const Key kHabitMaxAlarmStyle = ValueKey<String>('habit-max-alarm-style');

const List<String> kHabitGoalTypes = <String>['check', 'time', 'count'];
const List<int> kHabitDurationDays = <int>[7, 30, 90, 365];
const int _kFirstReminderMinute = 5 * 60;
const int _kLastReminderMinute = 23 * 60;
const int _kReminderStepMinutes = 5;

String habitGoalLabel(AppLocalizations l10n, String goalType) =>
    switch (goalType) {
      'time' => l10n.fabTime,
      'count' => l10n.fabAmount,
      _ => l10n.streamMarkActionComplete,
    };

// Single-entry caches keyed by the localization instance. Locale changes
// replace the list; unchanged locales reuse it across parent rebuilds.
AppLocalizations? _goalEntriesL10n;
List<WheelEntry>? _goalEntriesCache;

List<WheelEntry> habitGoalEntries(AppLocalizations l10n) {
  final cached = _goalEntriesCache;
  if (cached != null && identical(_goalEntriesL10n, l10n)) return cached;
  final entries = <WheelEntry>[
    for (final type in kHabitGoalTypes)
      WheelEntry(label: habitGoalLabel(l10n, type), value: type),
  ];
  _goalEntriesCache = entries;
  _goalEntriesL10n = l10n;
  return entries;
}

int habitGoalIndex(String? goalType) {
  final index = kHabitGoalTypes.indexOf(goalType ?? 'check');
  return index < 0 ? 0 : index;
}

/// '—' followed by every five-minute slot from 05:00 through 23:00.
List<WheelEntry> habitReminderEntries(AppLocalizations l10n) => <WheelEntry>[
  WheelEntry(label: l10n.fabNone),
  for (
    var minute = _kFirstReminderMinute;
    minute <= _kLastReminderMinute;
    minute += _kReminderStepMinutes
  )
    WheelEntry(label: formatHhmm(minute ~/ 60, minute % 60), value: minute),
];

int habitReminderIndex(int? minute) {
  if (minute == null) return 0;
  final slot = ((minute - _kFirstReminderMinute) / _kReminderStepMinutes)
      .round()
      .clamp(
        0,
        (_kLastReminderMinute - _kFirstReminderMinute) ~/ _kReminderStepMinutes,
      );
  // Entry 0 is the 'none' slot, so the first five-minute value is index 1.
  return slot + 1;
}

int? habitReminderMinute(int index) => index <= 0
    ? null
    : _kFirstReminderMinute + (index - 1) * _kReminderStepMinutes;

AppLocalizations? _amountEntriesL10n;
List<WheelEntry>? _amountEntriesCache;

List<WheelEntry> habitAmountEntries(AppLocalizations l10n) {
  final cached = _amountEntriesCache;
  if (cached != null && identical(_amountEntriesL10n, l10n)) return cached;
  final entries = <WheelEntry>[
    WheelEntry(label: l10n.fabNone),
    for (var amount = 1; amount <= 30; amount++)
      WheelEntry(label: '$amount', value: amount),
  ];
  _amountEntriesCache = entries;
  _amountEntriesL10n = l10n;
  return entries;
}

int habitAmountIndex(double? amount) =>
    amount == null ? 0 : amount.round().clamp(1, 30);

double? habitAmountValue(int index) => index <= 0 ? null : index.toDouble();

List<WheelEntry> _alarmEntries(AppLocalizations l10n) => <WheelEntry>[
  WheelEntry(label: l10n.fabRemind, value: AlarmPreset.notification),
  WheelEntry(label: l10n.fabAlert, value: AlarmPreset.fullScreenShort),
  WheelEntry(label: l10n.fabAlarmStyle, value: AlarmPreset.fullScreenLong),
];

String _alarmLabel(AppLocalizations l10n, AlarmPreset preset) =>
    switch (preset) {
      AlarmPreset.notification => l10n.fabRemind,
      AlarmPreset.fullScreenShort => l10n.fabAlert,
      AlarmPreset.fullScreenLong => l10n.fabAlarmStyle,
    };

String _durationLabel(AppLocalizations l10n, int? days) =>
    days == null ? l10n.fabNoEnd : '$days ${l10n.fabDays}';

/// Extra fields shown only in the maximized habit layout, in spec order.
class HabitMaximizedFields extends StatelessWidget {
  const HabitMaximizedFields({
    super.key,
    required this.draft,
    required this.l10n,
    required this.update,
  });

  final HabitDraft draft;
  final AppLocalizations l10n;
  final HabitDraftUpdate update;

  Future<void> _pickStartDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: draft.startDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (!context.mounted || picked == null) return;
    update(
      (d) => d.copyWith(
        startDate: DateTime(picked.year, picked.month, picked.day),
      ),
    );
  }

  Future<void> _pickUnit(BuildContext context) async {
    var value = draft.unit ?? '';
    // TextFormField owns and disposes its controller; a controller held here
    // is still attached while the dialog plays its pop animation.
    final next = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.fabUnit),
        content: TextFormField(
          initialValue: value,
          maxLines: 1,
          decoration: InputDecoration(labelText: l10n.fabUnit),
          onChanged: (text) => value = text,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(
              MaterialLocalizations.of(dialogContext).cancelButtonLabel,
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(value.trim()),
            child: Text(
              MaterialLocalizations.of(dialogContext).saveButtonLabel,
            ),
          ),
        ],
      ),
    );
    if (!context.mounted || next == null) return;
    update((d) => d.copyWith(unit: next.isEmpty ? null : next));
  }

  void _openOverlay({
    required BuildContext context,
    required String title,
    required List<WheelEntry> entries,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
  }) {
    showBigWheelOverlay<void>(
      context,
      title: title,
      entries: entries,
      selectedIndex: selectedIndex,
      onSelected: onSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fields = <Widget>[];

    if (draft.frequency == 'weekdays') {
      fields.add(
        WeekdayMaskRow(
          key: kHabitMaxWeekdayMask,
          value: draft.weekdaysMask,
          onChanged: (mask) => update((d) => d.copyWith(weekdaysMask: mask)),
        ),
      );
    }

    if (draft.frequency == 'weekly') {
      fields.add(
        SettingTile(
          key: kHabitMaxWeeklyTarget,
          label: l10n.fabWeeklyTarget,
          value: draft.weeklyTarget?.toString() ?? l10n.fabNone,
          onTap: () {
            final entries = <WheelEntry>[
              for (var n = 1; n <= 7; n++) WheelEntry(label: '$n', value: n),
            ];
            _openOverlay(
              context: context,
              title: l10n.fabWeeklyTarget,
              entries: entries,
              selectedIndex: ((draft.weeklyTarget ?? 1) - 1).clamp(0, 6),
              onSelected: (index) => update(
                (d) => d.copyWith(weeklyTarget: entries[index].value as int),
              ),
            );
          },
        ),
      );
    }

    if (draft.frequency == 'interval') {
      fields.add(
        SettingTile(
          key: kHabitMaxInterval,
          label: l10n.fabEveryNDays,
          value: draft.intervalDays?.toString() ?? l10n.fabNone,
          onTap: () {
            final entries = <WheelEntry>[
              for (var n = 2; n <= 30; n++) WheelEntry(label: '$n', value: n),
            ];
            _openOverlay(
              context: context,
              title: l10n.fabEveryNDays,
              entries: entries,
              selectedIndex: ((draft.intervalDays ?? 2) - 2).clamp(0, 28),
              onSelected: (index) => update(
                (d) => d.copyWith(intervalDays: entries[index].value as int),
              ),
            );
          },
        ),
      );
    }

    fields.add(
      SettingTile(
        key: kHabitMaxIncrement,
        label: l10n.fabIncrement,
        value: draft.increment?.toString() ?? l10n.fabNone,
        onTap: () {
          final incrementEntries = <WheelEntry>[
            WheelEntry(label: l10n.fabNone),
            for (final step in <double>[1, 5, 10])
              WheelEntry(label: '$step', value: step),
          ];
          var selected = incrementEntries.indexWhere(
            (entry) => entry.value == draft.increment,
          );
          if (selected < 0) selected = 0;
          _openOverlay(
            context: context,
            title: l10n.fabIncrement,
            entries: incrementEntries,
            selectedIndex: selected,
            onSelected: (index) => update(
              (d) => d.copyWith(
                increment: incrementEntries[index].value as double?,
              ),
            ),
          );
        },
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxStartDate,
        label: l10n.fabStartDate,
        value: DeviceDateFormat.date(context, draft.startDate),
        onTap: () => _pickStartDate(context),
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxDuration,
        label: l10n.fabDuration,
        value: _durationLabel(l10n, draft.goalDurationDays),
        onTap: () {
          final entries = <WheelEntry>[
            WheelEntry(label: l10n.fabNoEnd),
            for (final days in kHabitDurationDays)
              WheelEntry(label: _durationLabel(l10n, days), value: days),
          ];
          final raw = draft.goalDurationDays == null
              ? 0
              : kHabitDurationDays.indexOf(draft.goalDurationDays!) + 1;
          _openOverlay(
            context: context,
            title: l10n.fabDuration,
            entries: entries,
            selectedIndex: raw < 0 ? 0 : raw,
            onSelected: (index) => update(
              (d) => d.copyWith(goalDurationDays: entries[index].value as int?),
            ),
          );
        },
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxGoalType,
        label: l10n.fabGoal,
        value: habitGoalLabel(l10n, draft.goalType ?? 'check'),
        onTap: () {
          final entries = habitGoalEntries(l10n);
          _openOverlay(
            context: context,
            title: l10n.fabGoal,
            entries: entries,
            selectedIndex: habitGoalIndex(draft.goalType),
            onSelected: (index) => update(
              (d) => d.copyWith(goalType: entries[index].value as String),
            ),
          );
        },
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxUnit,
        label: l10n.fabUnit,
        value: draft.unit ?? l10n.fabNone,
        onTap: () => _pickUnit(context),
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxAmount,
        label: l10n.fabAmount,
        value: draft.goalAmount?.toString() ?? l10n.fabNone,
        onTap: () {
          final entries = habitAmountEntries(l10n);
          _openOverlay(
            context: context,
            title: l10n.fabAmount,
            entries: entries,
            selectedIndex: habitAmountIndex(draft.goalAmount),
            onSelected: (index) =>
                update((d) => d.copyWith(goalAmount: habitAmountValue(index))),
          );
        },
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxFreeAmount,
        label: l10n.fabAmount,
        value: draft.goalAmount?.toString() ?? l10n.fabNone,
        onTap: () async {
          final value = await askHabitFreeAmount(
            context,
            initial: draft.goalAmount,
          );
          if (!context.mounted || (value == null && draft.goalAmount == null)) {
            return;
          }
          update((d) => d.copyWith(goalAmount: value));
        },
      ),
    );

    fields.add(
      SettingTile(
        key: kHabitMaxReminder,
        label: l10n.fabReminder,
        value: draft.reminderMinute == null
            ? l10n.fabNone
            : formatHhmm(
                draft.reminderMinute! ~/ 60,
                draft.reminderMinute! % 60,
              ),
        onTap: () {
          final entries = habitReminderEntries(l10n);
          _openOverlay(
            context: context,
            title: l10n.fabReminder,
            entries: entries,
            selectedIndex: habitReminderIndex(draft.reminderMinute),
            onSelected: (index) => update(
              (d) => d.copyWith(reminderMinute: habitReminderMinute(index)),
              userField: FabField.time,
            ),
          );
        },
      ),
    );

    final alarm = draft.alarmPreset;
    fields.add(
      SettingTile(
        key: kHabitMaxAlarmStyle,
        label: l10n.fabAlarmStyle,
        value: _alarmLabel(l10n, alarm),
        onTap: () {
          final alarmEntries = _alarmEntries(l10n);
          var selected = alarmEntries.indexWhere(
            (entry) => entry.value == alarm,
          );
          if (selected < 0) selected = 0;
          _openOverlay(
            context: context,
            title: l10n.fabAlarmStyle,
            entries: alarmEntries,
            selectedIndex: selected,
            onSelected: (index) => update(
              (d) => d.copyWith(
                alarmPreset: alarmEntries[index].value as AlarmPreset,
              ),
            ),
          );
        },
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final field in fields) ...<Widget>[
          const SizedBox(height: DsSpace.x8),
          field,
        ],
      ],
    );
  }
}
