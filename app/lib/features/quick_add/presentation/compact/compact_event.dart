import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/core/time/picker_memory.dart' show formatHhmm;
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/presentation/google_calendar_colors.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/domain/alarms/reminder.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/color_dots_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/preset_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chips_input.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/data/drift/app_database.dart' show Calendar;
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart'
    show showBigWheelOverlay;

abstract class FabPreset<D extends QuickAddDraft> {
  String get id;
  String label(AppLocalizations l10n);
  D apply(D draft, DateTime now);
  bool isActive(D draft, DateTime now);
}

class _EventPreset extends FabPreset<EventDraft> {
  _EventPreset(this.id, this._label, this._apply, this._isActive);
  @override
  final String id;
  final String Function(AppLocalizations) _label;
  final EventDraft Function(EventDraft, DateTime) _apply;
  final bool Function(EventDraft, DateTime) _isActive;
  @override
  String label(AppLocalizations l10n) => _label(l10n);
  @override
  EventDraft apply(EventDraft draft, DateTime now) => _apply(draft, now);
  @override
  bool isActive(EventDraft draft, DateTime now) => _isActive(draft, now);
}

DateTime _dateOnly(DateTime v) => DateTime(v.year, v.month, v.day);

final List<_EventPreset> _eventPresets = <_EventPreset>[
  _EventPreset(
    'now',
    (l) => l.fabNow,
    (d, now) => d.copyWith(
      isAllDay: false,
      date: _dateOnly(now),
      startMinute: now.hour * 60 + now.minute,
      durationMin: 60,
      rrule: null,
    ),
    (d, now) =>
        !d.isAllDay &&
        _dateOnly(d.date) == _dateOnly(now) &&
        d.startMinute == now.hour * 60 + now.minute,
  ),
  _EventPreset(
    'plus1h',
    (l) => l.fabPlus1h,
    (d, now) => d.copyWith(
      isAllDay: false,
      date: _dateOnly(now),
      startMinute: (now.hour * 60 + now.minute) + 60,
      durationMin: 60,
      rrule: null,
    ),
    (d, now) =>
        !d.isAllDay && d.startMinute == (now.hour * 60 + now.minute) + 60,
  ),
  _EventPreset(
    'tonight',
    (l) => l.fabTonight,
    (d, now) => d.copyWith(
      isAllDay: false,
      date: _dateOnly(now),
      startMinute: 18 * 60,
      durationMin: 60,
      rrule: null,
    ),
    (d, now) => !d.isAllDay && d.startMinute == 18 * 60,
  ),
  _EventPreset(
    'tomorrow9',
    (l) => l.fabTomorrow9,
    (d, now) => d.copyWith(
      isAllDay: false,
      date: _dateOnly(now.add(const Duration(days: 1))),
      startMinute: 9 * 60,
      durationMin: 60,
      rrule: null,
    ),
    (d, now) =>
        !d.isAllDay &&
        _dateOnly(d.date) == _dateOnly(now.add(const Duration(days: 1))) &&
        d.startMinute == 9 * 60,
  ),
  _EventPreset(
    'nextMon',
    (l) => l.fabNextMon,
    (d, now) {
      var date = _dateOnly(now);
      while (date.weekday != DateTime.monday || date == _dateOnly(now)) {
        date = date.add(const Duration(days: 1));
      }
      return d.copyWith(
        isAllDay: false,
        date: date,
        startMinute: 9 * 60,
        durationMin: 60,
        rrule: null,
      );
    },
    (d, now) {
      var date = _dateOnly(now);
      while (date.weekday != DateTime.monday || date == _dateOnly(now)) {
        date = date.add(const Duration(days: 1));
      }
      return !d.isAllDay &&
          _dateOnly(d.date) == date &&
          d.startMinute == 9 * 60 &&
          d.durationMin == 60;
    },
  ),
  _EventPreset(
    'allDay',
    (l) => l.fabAllDay,
    (d, now) => d.copyWith(isAllDay: !d.isAllDay),
    (d, now) => d.isAllDay,
  ),
  _EventPreset(
    'weekend',
    (l) => l.fabWeekend,
    (d, now) {
      var date = _dateOnly(now);
      while (date.weekday != DateTime.saturday) {
        date = date.add(const Duration(days: 1));
      }
      return d.copyWith(
        isAllDay: false,
        date: date,
        startMinute: 9 * 60,
        durationMin: 120,
        rrule: null,
      );
    },
    (d, now) {
      var date = _dateOnly(now);
      while (date.weekday != DateTime.saturday) {
        date = date.add(const Duration(days: 1));
      }
      return !d.isAllDay &&
          _dateOnly(d.date) == date &&
          d.startMinute == 9 * 60 &&
          d.durationMin == 120;
    },
  ),
];

// Timezone city names and unit symbols (15m, 1h, ...) are proper nouns/unit
// symbols, not localized words.
const Map<String?, String> _timezoneOptions = <String?, String>{
  'UTC': 'UTC',
  'America/Sao_Paulo': 'São Paulo',
  'America/New_York': 'New York',
  'Europe/London': 'London',
  'Asia/Tokyo': 'Tokyo',
};

class EventQuickAddLayout extends ConsumerStatefulWidget {
  const EventQuickAddLayout({super.key, required this.maximized});

  final bool maximized;

  @override
  ConsumerState<EventQuickAddLayout> createState() =>
      _EventQuickAddLayoutState();
}

class _EventQuickAddLayoutState extends ConsumerState<EventQuickAddLayout> {
  late final TextEditingController _descriptionController;
  late final TextEditingController _locationController;
  late final FocusNode _descriptionFocus;
  late final FocusNode _locationFocus;

  QuickAddDraft? _prePresetDraft;
  String? _activePresetId;

  @override
  void initState() {
    super.initState();
    final state = ref.read(quickAddControllerProvider);
    final draft = state.draft;
    final eventDraft = draft is EventDraft ? draft : null;
    _descriptionController = TextEditingController(
      text: eventDraft?.description ?? '',
    );
    _locationController = TextEditingController(
      text: eventDraft?.location ?? '',
    );
    _descriptionFocus = FocusNode();
    _locationFocus = FocusNode();
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    _locationController.dispose();
    _descriptionFocus.dispose();
    _locationFocus.dispose();
    super.dispose();
  }

  void _syncControllers(EventDraft draft) {
    if (!_descriptionFocus.hasFocus &&
        _descriptionController.text != draft.description) {
      _descriptionController.text = draft.description;
    }
    if (!_locationFocus.hasFocus &&
        _locationController.text != draft.location) {
      _locationController.text = draft.location;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(quickAddControllerProvider);
    final draft = state.draft;
    if (draft is! EventDraft) {
      return const SizedBox.shrink();
    }
    _syncControllers(draft);
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(quickAddControllerProvider.notifier);
    final now = ref.read(quickAddClockProvider)();
    final calendars = (ref.watch(calendarsProvider).value ?? const <Calendar>[])
        .where((c) => c.deletedAt == null && !c.readOnly)
        .toList();

    final containerName = draft.calendarId == null
        ? l10n.fabCalendar
        : (calendars
              .firstWhere(
                (c) => c.id == draft.calendarId,
                orElse: () => calendars.isNotEmpty
                    ? calendars.first
                    : Calendar(
                        id: '',
                        name: l10n.fabCalendar,
                        enabled: true,
                        readOnly: false,
                        source: '',
                        createdAt: 0,
                        updatedAt: 0,
                        dirty: false,
                        shared: false,
                      ),
              )
              .name);

    Future<void> openCalendarPicker() async {
      final entries = <WheelEntry>[
        WheelEntry(label: l10n.fabCalendar, value: null),
        for (final c in calendars) WheelEntry(label: c.name, value: c.id),
      ];
      final currentIndex = draft.calendarId == null
          ? 0
          : calendars.indexWhere((c) => c.id == draft.calendarId) + 1;
      final safeIndex = currentIndex.clamp(0, entries.length - 1);
      await showBigWheelOverlay<String?>(
        context,
        title: l10n.fabCalendar,
        entries: entries,
        selectedIndex: safeIndex,
        onSelected: (i) {
          final value = i < entries.length ? entries[i].value as String? : null;
          controller.updateDraft(
            (d) => (d as EventDraft).copyWith(calendarId: value),
            userField: FabField.container,
          );
        },
      );
    }

    // Date entries
    final today = _dateOnly(now);
    final dateEntries = <WheelEntry>[
      WheelEntry(label: l10n.fabToday, value: today),
      WheelEntry(
        label: l10n.fabTomorrow,
        value: today.add(const Duration(days: 1)),
      ),
    ];
    for (var i = 2; i <= 14; i++) {
      final d = today.add(Duration(days: i));
      dateEntries.add(
        WheelEntry(
          label:
              '${DeviceDateFormat.weekday(context, d)} ${DeviceDateFormat.shortDate(context, d)}',
          value: d,
        ),
      );
    }
    for (var w = 3; w <= 52; w++) {
      final d = today.add(Duration(days: w * 7));
      if (d.isAfter(today.add(const Duration(days: 365)))) break;
      dateEntries.add(
        WheelEntry(
          label:
              '${DeviceDateFormat.weekday(context, d)} ${DeviceDateFormat.shortDate(context, d)}',
          value: d,
        ),
      );
    }

    int dateSelectedIndex = dateEntries.indexWhere(
      (e) => _dateOnly(e.value as DateTime) == _dateOnly(draft.date),
    );
    if (dateSelectedIndex < 0) dateSelectedIndex = 0;

    // Start entries 5-min
    final startEntries = <WheelEntry>[
      for (var m = 0; m < 24 * 60; m += 5)
        WheelEntry(label: formatHhmm(m ~/ 60, m % 60), value: m),
    ];
    int startSelectedIndex = startEntries.indexWhere(
      (e) => e.value == draft.startMinute,
    );
    if (startSelectedIndex < 0) {
      // nearest
      startSelectedIndex = (draft.startMinute / 5).round().clamp(
        0,
        startEntries.length - 1,
      );
    }

    // Length entries (unit symbols are not localized words).
    final lengthEntries = <WheelEntry>[
      WheelEntry(label: '15m', value: 15),
      WheelEntry(label: '30m', value: 30),
      WheelEntry(label: '45m', value: 45),
      WheelEntry(label: '1h', value: 60),
      WheelEntry(label: '1.5h', value: 90),
      WheelEntry(label: '2h', value: 120),
      WheelEntry(label: '3h', value: 180),
      WheelEntry(label: '4h', value: 240),
      WheelEntry(label: '8h', value: 480),
      WheelEntry(label: l10n.fabAllDay, value: -1),
    ];
    int lengthSelectedIndex = lengthEntries.indexWhere(
      (e) => e.value == draft.durationMin,
    );
    if (draft.isAllDay) lengthSelectedIndex = lengthEntries.length - 1;
    if (lengthSelectedIndex < 0) lengthSelectedIndex = 0;

    // Repeat entries
    final repeatEntries2 = <WheelEntry>[
      WheelEntry(label: l10n.fabNone, value: null),
      WheelEntry(label: l10n.fabDailyPreset, value: 'FREQ=DAILY'),
      WheelEntry(label: l10n.fabWeekdaysPreset, value: 'FREQ=WEEKDAYS'),
      WheelEntry(label: l10n.fabWeekly, value: 'FREQ=WEEKLY'),
      WheelEntry(label: l10n.fabMonthly, value: 'FREQ=MONTHLY'),
      WheelEntry(label: l10n.fabYearly, value: 'FREQ=YEARLY'),
    ];
    if (draft.rrule != null &&
        !repeatEntries2.any((e) => e.value == draft.rrule)) {
      repeatEntries2.add(WheelEntry(label: l10n.fabCustom, value: draft.rrule));
    }
    int repeatSelectedIndex = repeatEntries2.indexWhere(
      (e) => e.value == draft.rrule,
    );
    if (repeatSelectedIndex < 0) repeatSelectedIndex = 0;

    // Days entries for all-day
    final daysEntries = <WheelEntry>[
      for (var i = 1; i <= 14; i++) WheelEntry(label: '$i', value: i),
    ];
    int daysSelectedIndex = daysEntries.indexWhere(
      (e) => e.value == draft.allDayDays,
    );
    if (daysSelectedIndex < 0) daysSelectedIndex = 0;

    final columns = draft.isAllDay
        ? <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabDate,
              entries: dateEntries,
              selectedIndex: dateSelectedIndex,
              onSelected: (i) {
                final v = dateEntries[i].value as DateTime;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(date: _dateOnly(v)),
                  userField: FabField.date,
                );
              },
            ),
            WheelColumnSpec(
              label: l10n.fabDays,
              entries: daysEntries,
              selectedIndex: daysSelectedIndex,
              onSelected: (i) {
                final v = daysEntries[i].value as int;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(allDayDays: v),
                  userField: FabField.duration,
                );
              },
            ),
            WheelColumnSpec(
              label: l10n.fabRepeat,
              entries: repeatEntries2,
              selectedIndex: repeatSelectedIndex,
              onSelected: (i) {
                final v = repeatEntries2[i].value as String?;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(rrule: v),
                  userField: FabField.repeat,
                );
              },
            ),
          ]
        : <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabDate,
              entries: dateEntries,
              selectedIndex: dateSelectedIndex,
              onSelected: (i) {
                final v = dateEntries[i].value as DateTime;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(date: _dateOnly(v)),
                  userField: FabField.date,
                );
              },
            ),
            WheelColumnSpec(
              label: l10n.fabStart,
              entries: startEntries,
              selectedIndex: startSelectedIndex,
              onSelected: (i) {
                final v = startEntries[i].value as int;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(startMinute: v),
                  userField: FabField.time,
                );
              },
              loop: true,
            ),
            WheelColumnSpec(
              label: l10n.fabLength,
              entries: lengthEntries,
              selectedIndex: lengthSelectedIndex,
              onSelected: (i) {
                final v = lengthEntries[i].value as int;
                if (v == -1) {
                  controller.updateDraft(
                    (d) => (d as EventDraft).copyWith(isAllDay: true),
                    userField: FabField.duration,
                  );
                } else {
                  controller.updateDraft(
                    (d) => (d as EventDraft).copyWith(
                      durationMin: v,
                      isAllDay: false,
                    ),
                    userField: FabField.duration,
                  );
                }
              },
            ),
            WheelColumnSpec(
              label: l10n.fabRepeat,
              entries: repeatEntries2,
              selectedIndex: repeatSelectedIndex,
              onSelected: (i) {
                final v = repeatEntries2[i].value as String?;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(rrule: v),
                  userField: FabField.repeat,
                );
              },
            ),
          ];

    Future<void> longPressColumn(int index) async {
      final col = columns[index];
      await showBigWheelOverlay<dynamic>(
        context,
        title: col.label,
        entries: col.entries,
        selectedIndex: col.selectedIndex,
        onSelected: col.onSelected,
      );
    }

    final colorSpecs = <ColorDotSpec>[
      for (var i = 1; i <= 11; i++)
        ColorDotSpec(
          id: '$i',
          color:
              googleCalendarColors['$i'] ??
              Theme.of(context).colorScheme.primary,
        ),
    ];

    final children = <Widget>[
      // Title row
      Row(
        children: <Widget>[
          Expanded(child: TokenizedTitleField(hintText: l10n.fabTitleHint)),
          const SizedBox(width: DsSpace.x8),
          ActionChip(label: Text(containerName), onPressed: openCalendarPicker),
        ],
      ),
      const SizedBox(height: DsSpace.x8),
      // Description
      AutoGrowTextField(
        controller: _descriptionController,
        focusNode: _descriptionFocus,
        hintText: l10n.fabDescriptionHint,
        maxLines: widget.maximized ? 8 : 4,
        onChanged: (v) => controller.updateDraft(
          (d) => (d as EventDraft).copyWith(description: v),
        ),
      ),
      const SizedBox(height: DsSpace.x8),
      // Wheels
      SharedBandWheelRow(columns: columns, onLongPressColumn: longPressColumn),
      const SizedBox(height: DsSpace.x8),
      // Presets
      PresetRow<_EventPreset>(
        presets: _eventPresets,
        isActive: (p) => _activePresetId == p.id || p.isActive(draft, now),
        onSelected: (p) {
          final active = _activePresetId == p.id;
          if (active) {
            if (_prePresetDraft != null) {
              final stored = _prePresetDraft!;
              controller.updateDraft((d) => stored);
            }
            _prePresetDraft = null;
            _activePresetId = null;
          } else {
            _prePresetDraft = draft;
            _activePresetId = p.id;
            controller.updateDraft((d) => p.apply(d as EventDraft, now));
          }
        },
        labelOf: (p) => p.label(l10n),
      ),
    ];

    if (widget.maximized) {
      children.addAll(<Widget>[
        const SizedBox(height: DsSpace.x8),
        ToggleTile(
          label: l10n.fabAllDay,
          value: draft.isAllDay,
          onChanged: (v) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(isAllDay: v),
            userField: FabField.duration,
          ),
        ),
        SettingTile(
          label: l10n.fabTimezone,
          value: draft.timezone == null
              ? l10n.fabLocal
              : (_timezoneOptions[draft.timezone] ?? draft.timezone!),
          onTap: () async {
            final entries = <WheelEntry>[
              WheelEntry(label: l10n.fabLocal, value: null),
              for (final e in _timezoneOptions.entries)
                WheelEntry(label: e.value, value: e.key),
            ];
            final idx = entries.indexWhere((e) => e.value == draft.timezone);
            await showBigWheelOverlay<dynamic>(
              context,
              title: l10n.fabTimezone,
              entries: entries,
              selectedIndex: idx < 0 ? 0 : idx,
              onSelected: (i) {
                final v = entries[i].value as String?;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(timezone: v),
                );
              },
            );
          },
        ),
        AutoGrowTextField(
          controller: _locationController,
          focusNode: _locationFocus,
          hintText: l10n.fabLocation,
          maxLines: 2,
          onChanged: (v) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(location: v),
          ),
        ),
        ColorDotsRow(
          value: draft.colorId,
          colors: colorSpecs,
          onChanged: (id) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(colorId: id),
          ),
          semanticsLabel: l10n.fabColor,
        ),
        ToggleTile(
          label: l10n.fabGoogleMeet,
          value: draft.createMeet,
          onChanged: (v) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(createMeet: v),
          ),
        ),
        TokenChipsInput(
          values: draft.guests,
          onChanged: (v) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(guests: v),
          ),
          hintText: l10n.fabGuests,
          validate: (c) {
            final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(c);
            return ok ? null : l10n.fabInvalidEmail;
          },
        ),
        SettingTile(
          label: l10n.fabReminders,
          value: draft.reminderMinutes.map(ReminderOptions.label).join(', '),
          onTap: () async {
            final selected = {...draft.reminderMinutes};
            await showDialog<void>(
              context: context,
              builder: (ctx) => StatefulBuilder(
                builder: (ctx, setState) => AlertDialog(
                  title: Text(l10n.fabReminders),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (final opt in ReminderOptions.presets)
                          CheckboxListTile(
                            title: Text(ReminderOptions.label(opt)),
                            value: selected.contains(opt),
                            onChanged: (v) {
                              setState(() {
                                if (v == true) {
                                  selected.add(opt);
                                } else {
                                  selected.remove(opt);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                  ),
                  actions: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(l10n.fabClose),
                    ),
                    FilledButton(
                      onPressed: () {
                        controller.updateDraft(
                          (d) => (d as EventDraft).copyWith(
                            reminderMinutes:
                                selected.isEmpty
                                      ? const <int>[ReminderOptions.m10]
                                      : selected.toList()
                                  ..sort(),
                          ),
                        );
                        Navigator.pop(ctx);
                      },
                      child: Text(l10n.fabApply),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        SettingTile(
          label: l10n.fabAlarmStyle,
          value: draft.alarmPreset.title,
          onTap: () async {
            final entries = <WheelEntry>[
              for (final p in AlarmPreset.values)
                WheelEntry(label: p.title, value: p),
            ];
            final idx = entries.indexWhere((e) => e.value == draft.alarmPreset);
            await showBigWheelOverlay<dynamic>(
              context,
              title: l10n.fabAlarmStyle,
              entries: entries,
              selectedIndex: idx < 0 ? 0 : idx,
              onSelected: (i) {
                final v = entries[i].value as AlarmPreset;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(alarmPreset: v),
                );
              },
            );
          },
        ),
      ]);
    }

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.x12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
