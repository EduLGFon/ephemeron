import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/data/repositories/event_repository.dart'
    show EditScope;
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/presentation/google_calendar_colors.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/domain/alarms/reminder.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/categories_field.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/contacts_picker.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/custom_repeat_dialog.dart';
import 'package:ephemeron/features/quick_add/presentation/event_edit/scope_selector.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/color_dots_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/preset_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chips_input.dart';
import 'package:ephemeron/features/sync/application/sync_providers/sync_parity_strings.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/time_columns.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_alternatives.dart';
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
  /// Wheel labels are stable across draft ticks. Cache the three expensive
  /// lists by locale (and day/rrule where they matter) so typing a title does
  /// not rebuild hundreds of rows on every frame.
  List<WheelEntry>? _dateEntriesCache;
  DateTime? _dateEntriesDay;
  AppLocalizations? _dateEntriesL10n;
  List<WheelEntry>? _endDateEntriesCache;
  DateTime? _endDateEntriesStart;
  int? _endDateEntriesSpan;
  AppLocalizations? _endDateEntriesL10n;
  List<WheelEntry>? _repeatEntriesCache;
  String? _repeatEntriesRrule;
  AppLocalizations? _repeatEntriesL10n;

  static final List<WheelEntry> _daysEntries = List<WheelEntry>.unmodifiable(
    <WheelEntry>[
      for (var i = 1; i <= 14; i++) WheelEntry(label: '$i', value: i),
    ],
  );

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

  List<WheelEntry> _dateEntries(
    BuildContext context,
    AppLocalizations l10n,
    DateTime today,
  ) {
    final cached = _dateEntriesCache;
    if (cached != null &&
        identical(_dateEntriesL10n, l10n) &&
        _dateEntriesDay == today) {
      return cached;
    }
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabToday, value: today),
      WheelEntry(
        label: l10n.fabTomorrow,
        value: today.add(const Duration(days: 1)),
      ),
    ];
    for (var i = 2; i <= 14; i++) {
      final d = today.add(Duration(days: i));
      entries.add(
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
      entries.add(
        WheelEntry(
          label:
              '${DeviceDateFormat.weekday(context, d)} ${DeviceDateFormat.shortDate(context, d)}',
          value: d,
        ),
      );
    }
    _dateEntriesCache = entries;
    _dateEntriesDay = today;
    _dateEntriesL10n = l10n;
    return entries;
  }

  List<WheelEntry> _endDateEntries(
    BuildContext context,
    AppLocalizations l10n,
    DateTime startDate,
    DateTime endDate,
    DateTime today,
  ) {
    final start = _dateOnly(startDate);
    final end = _dateOnly(endDate);
    var span = end.difference(start).inDays;
    if (span < 0) span = 0;
    final maxSpan = span > 60 ? span : 60;
    final cached = _endDateEntriesCache;
    if (cached != null &&
        identical(_endDateEntriesL10n, l10n) &&
        _endDateEntriesStart == start &&
        _endDateEntriesSpan == maxSpan) {
      return cached;
    }
    final entries = <WheelEntry>[];
    for (var i = 0; i <= maxSpan; i++) {
      final d = start.add(Duration(days: i));
      final label = d == today
          ? l10n.fabToday
          : d == _dateOnly(today.add(const Duration(days: 1)))
          ? l10n.fabTomorrow
          : '${DeviceDateFormat.weekday(context, d)} ${DeviceDateFormat.shortDate(context, d)}';
      entries.add(WheelEntry(label: label, value: d));
    }
    _endDateEntriesCache = entries;
    _endDateEntriesStart = start;
    _endDateEntriesSpan = maxSpan;
    _endDateEntriesL10n = l10n;
    return entries;
  }

  List<WheelEntry> _repeatEntries(AppLocalizations l10n, String? rrule) {
    final cached = _repeatEntriesCache;
    if (cached != null &&
        identical(_repeatEntriesL10n, l10n) &&
        _repeatEntriesRrule == rrule) {
      return cached;
    }
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabNone, value: null),
      WheelEntry(label: l10n.fabDailyPreset, value: 'FREQ=DAILY'),
      WheelEntry(label: l10n.fabWeekdaysPreset, value: 'FREQ=WEEKDAYS'),
      WheelEntry(label: l10n.fabWeekly, value: 'FREQ=WEEKLY'),
      WheelEntry(label: l10n.fabMonthly, value: 'FREQ=MONTHLY'),
      WheelEntry(label: l10n.fabYearly, value: 'FREQ=YEARLY'),
    ];
    if (rrule != null && !entries.any((e) => e.value == rrule)) {
      entries.add(WheelEntry(label: l10n.fabCustom, value: rrule));
    }
    _repeatEntriesCache = entries;
    _repeatEntriesRrule = rrule;
    _repeatEntriesL10n = l10n;
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(
      quickAddControllerProvider.select((state) => state.draft),
    );
    if (draft is! EventDraft) {
      return const SizedBox.shrink();
    }
    _syncControllers(draft);
    // Edit affordance: occurrence scope + entity context. The shell already
    // surfaces conflict/read-only errors; this pane must not duplicate them.
    final editContext = ref.watch(
      quickAddControllerProvider.select(
        (state) => (
          isEdit: state.isEdit,
          occurrenceStartMs: state.occurrenceStartMs,
          scope: state.scope,
        ),
      ),
    );
    final l10n = AppLocalizations.of(context);
    final strings = SyncParityStrings.of(context);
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
      final picked = await showDialog<String>(
        context: context,
        builder: (context) => _AccountCalendarDialog(
          calendars: calendars,
          selectedId: draft.calendarId,
          l10n: l10n,
        ),
      );
      if (!mounted || picked == null) return;
      controller.updateDraft(
        (d) => (d as EventDraft).copyWith(
          calendarId: picked.isEmpty ? null : picked,
        ),
        userField: FabField.container,
      );
    }

    // Date entries
    final today = _dateOnly(now);
    final dateEntries = _dateEntries(context, l10n, today);
    int dateSelectedIndex = dateEntries.indexWhere(
      (e) => _dateOnly(e.value as DateTime) == _dateOnly(draft.date),
    );
    if (dateSelectedIndex < 0) dateSelectedIndex = 0;

    final endDateEntries = _endDateEntries(
      context,
      l10n,
      draft.date,
      draft.endDate,
      today,
    );
    int endDateSelectedIndex = endDateEntries.indexWhere(
      (e) => _dateOnly(e.value as DateTime) == _dateOnly(draft.endDate),
    );
    if (endDateSelectedIndex < 0) endDateSelectedIndex = 0;

    // Repeat entries
    final repeatEntries2 = _repeatEntries(l10n, draft.rrule);
    int repeatSelectedIndex = repeatEntries2.indexWhere(
      (e) => e.value == draft.rrule,
    );
    if (repeatSelectedIndex < 0) repeatSelectedIndex = 0;

    // Days entries for all-day
    final daysEntries = _daysEntries;
    int daysSelectedIndex = daysEntries.indexWhere(
      (e) => e.value == draft.allDayDays,
    );
    if (daysSelectedIndex < 0) daysSelectedIndex = 0;

    final repeatColumn = WheelColumnSpec(
      label: l10n.fabRepeat,
      entries: repeatEntries2,
      selectedIndex: repeatSelectedIndex,
      loop: true,
      onSelected: (i) {
        final v = repeatEntries2[i].value as String?;
        controller.updateDraft(
          (d) => (d as EventDraft).copyWith(rrule: v),
          userField: FabField.repeat,
        );
      },
    );

    final columns = draft.isAllDay
        ? <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabDate,
              entries: dateEntries,
              selectedIndex: dateSelectedIndex,
              loop: true,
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
              loop: true,
              onSelected: (i) {
                final v = daysEntries[i].value as int;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(allDayDays: v),
                  userField: FabField.duration,
                );
              },
            ),
            repeatColumn,
          ]
        : <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabStartDate,
              entries: dateEntries,
              selectedIndex: dateSelectedIndex,
              loop: true,
              onSelected: (i) {
                final v = dateEntries[i].value as DateTime;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(date: _dateOnly(v)),
                  userField: FabField.date,
                );
              },
            ),
            ...timeWheelColumns(
              label: l10n.fabStart,
              minuteOfDay: draft.startMinute,
              onChanged: (v) => controller.updateDraft(
                (d) => (d as EventDraft).copyWith(startMinute: v),
                userField: FabField.time,
              ),
            ),
            repeatColumn,
          ];
    final endColumns = draft.isAllDay
        ? const <WheelColumnSpec>[]
        : <WheelColumnSpec>[
            WheelColumnSpec(
              label: l10n.fabEndDate,
              entries: endDateEntries,
              selectedIndex: endDateSelectedIndex,
              loop: false,
              onSelected: (i) {
                final v = endDateEntries[i].value as DateTime;
                controller.updateDraft(
                  (d) => (d as EventDraft).copyWith(endDate: _dateOnly(v)),
                  userField: FabField.duration,
                );
              },
            ),
            ...timeWheelColumns(
              label: l10n.fabEnd,
              minuteOfDay: draft.endMinute,
              onChanged: (v) => controller.updateDraft(
                (d) => (d as EventDraft).copyWith(endMinute: v),
                userField: FabField.duration,
              ),
            ),
          ];

    Future<void> pickRepeat() async {
      final repeatOptions = <String, String>{
        l10n.fabNone: '',
        l10n.fabDailyPreset: 'FREQ=DAILY',
        l10n.fabWeekdaysPreset: 'FREQ=WEEKDAYS',
        l10n.fabWeekly: 'FREQ=WEEKLY',
        l10n.fabMonthly: 'FREQ=MONTHLY',
        l10n.fabYearly: 'FREQ=YEARLY',
        l10n.fabCustom: '__custom__',
      };
      final current =
          (ref.read(quickAddControllerProvider).draft as EventDraft).rrule;
      final rrule = await showRepeatInput(
        context,
        rrule: current,
        title: l10n.fabRepeat,
        options: repeatOptions,
      );
      if (!context.mounted) return;
      if (rrule == '__custom__') {
        final custom = await showEventCustomRepeatDialog(context, ref, current);
        if (!mounted || custom == null) return;
        controller.updateDraft(
          (d) =>
              (d as EventDraft).copyWith(rrule: custom.isEmpty ? null : custom),
          userField: FabField.repeat,
        );
        return;
      }
      if (rrule != null) {
        controller.updateDraft(
          (d) =>
              (d as EventDraft).copyWith(rrule: rrule.isEmpty ? null : rrule),
          userField: FabField.repeat,
        );
      }
    }

    Future<void> openCustomRepeat() async {
      final current =
          (ref.read(quickAddControllerProvider).draft as EventDraft).rrule;
      final custom = await showEventCustomRepeatDialog(context, ref, current);
      if (!mounted || custom == null) return;
      controller.updateDraft(
        (d) =>
            (d as EventDraft).copyWith(rrule: custom.isEmpty ? null : custom),
        userField: FabField.repeat,
      );
    }

    Future<void> openStartColumn(int index) async {
      if (draft.isAllDay) {
        if (index == 0) {
          final picked = await showDateInput(context, initial: draft.date);
          if (!mounted) return;
          if (picked != null) {
            controller.updateDraft(
              (d) => (d as EventDraft).copyWith(date: _dateOnly(picked)),
              userField: FabField.date,
            );
          }
        } else if (index == 1) {
          final days = await showNumberInput(
            context,
            value: draft.allDayDays,
            title: l10n.fabDays,
            min: 1,
            max: 60,
          );
          if (!mounted) return;
          if (days != null) {
            controller.updateDraft(
              (d) => (d as EventDraft).copyWith(allDayDays: days),
              userField: FabField.duration,
            );
          }
        } else {
          await pickRepeat();
        }
        return;
      }
      if (index == 0) {
        final picked = await showDateInput(context, initial: draft.date);
        if (!mounted) return;
        if (picked != null) {
          controller.updateDraft(
            (d) => (d as EventDraft).copyWith(date: _dateOnly(picked)),
            userField: FabField.date,
          );
        }
      } else if (index == 1 || index == 2) {
        final minute = await showTimeInput(
          context,
          minuteOfDay: draft.startMinute,
          title: l10n.fabStart,
        );
        if (!mounted) return;
        if (minute != null && minute >= 0) {
          controller.updateDraft(
            (d) => (d as EventDraft).copyWith(startMinute: minute),
            userField: FabField.time,
          );
        }
      } else {
        await pickRepeat();
      }
    }

    Future<void> openEndColumn(int index) async {
      if (index == 0) {
        final picked = await showDateInput(
          context,
          initial: draft.endDate,
          firstDate: _dateOnly(draft.date),
        );
        if (!mounted) return;
        if (picked != null) {
          controller.updateDraft(
            (d) => (d as EventDraft).copyWith(endDate: _dateOnly(picked)),
            userField: FabField.duration,
          );
        }
      } else {
        final minute = await showTimeInput(
          context,
          minuteOfDay: draft.endMinute,
          title: l10n.fabEnd,
        );
        if (!mounted) return;
        if (minute != null && minute >= 0) {
          controller.updateDraft(
            (d) => (d as EventDraft).copyWith(endMinute: minute),
            userField: FabField.duration,
          );
        }
      }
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
      // Wheels: timed events edit start and end date/time explicitly.
      SharedBandWheelRow(columns: columns, onTapColumn: openStartColumn),
      if (!draft.isAllDay) ...[
        const SizedBox(height: DsSpace.x8),
        SharedBandWheelRow(columns: endColumns, onTapColumn: openEndColumn),
      ],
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

    // Occurrence scope is only meaningful when editing a recurring series
    // or one of its occurrences. Defaults match the submit contract: a
    // loaded occurrence edits a single instance, a series edits everything.
    final showScope =
        editContext.isEdit &&
        (editContext.occurrenceStartMs != null ||
            (draft.rrule?.isNotEmpty ?? false));
    if (showScope) {
      children.addAll(<Widget>[
        const SizedBox(height: DsSpace.x8),
        EventScopeSelector(
          current:
              editContext.scope ??
              (editContext.occurrenceStartMs != null
                  ? EditScope.single
                  : EditScope.all),
        ),
      ]);
    }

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
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey<String>('event-pick-contacts'),
            onPressed: () async {
              final email = await showEventContactsPicker(context);
              if (!mounted || email == null || email.isEmpty) return;
              final current =
                  (ref.read(quickAddControllerProvider).draft as EventDraft)
                      .guests;
              if (current.contains(email)) return;
              controller.updateDraft(
                (d) => (d as EventDraft).copyWith(
                  guests: <String>[...current, email],
                ),
              );
            },
            icon: const Icon(Icons.contacts_outlined),
            label: Text(strings.syncParityPickContacts),
          ),
        ),
        Text(
          strings.syncParityCategories,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        EventCategoriesField(
          values: draft.categories,
          hintText: strings.syncParityCategoriesHint,
          onChanged: (v) => controller.updateDraft(
            (d) => (d as EventDraft).copyWith(categories: v),
          ),
        ),
        SettingTile(
          key: const ValueKey<String>('event-custom-repeat'),
          label: l10n.fabRepeat,
          // Raw RRULE strings can be long; cap the trailing width so the
          // tile never overflows at 320dp (SettingTile trails are
          // unbounded, so the ellipsis alone cannot shrink them).
          value: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              draft.rrule == null || draft.rrule!.isEmpty
                  ? l10n.fabCustom
                  : draft.rrule!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
            ),
          ),
          onTap: openCustomRepeat,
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

class _AccountCalendarDialog extends StatefulWidget {
  const _AccountCalendarDialog({
    required this.calendars,
    required this.selectedId,
    required this.l10n,
  });

  final List<Calendar> calendars;
  final String? selectedId;
  final AppLocalizations l10n;

  @override
  State<_AccountCalendarDialog> createState() => _AccountCalendarDialogState();
}

class _AccountCalendarDialogState extends State<_AccountCalendarDialog> {
  late final List<String> _accounts;
  late final Map<String, List<Calendar>> _byAccount;
  int _accountIndex = 0;
  int _calendarIndex = 0;

  @override
  void initState() {
    super.initState();
    _byAccount = <String, List<Calendar>>{};
    for (final calendar in widget.calendars) {
      final key =
          calendar.googleAccount ??
          calendar.microsoftAccount ??
          calendar.source;
      _byAccount.putIfAbsent(key, () => <Calendar>[]).add(calendar);
    }
    _accounts = _byAccount.keys.toList(growable: false);
    if (widget.selectedId != null) {
      for (var i = 0; i < _accounts.length; i++) {
        final index = _byAccount[_accounts[i]]!.indexWhere(
          (c) => c.id == widget.selectedId,
        );
        if (index >= 0) {
          _accountIndex = i;
          _calendarIndex = index;
          break;
        }
      }
    }
  }

  String _accountLabel(String key) {
    if (key.isEmpty || key == 'device') return widget.l10n.fabLocal;
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final calendars = _accounts.isEmpty
        ? const <Calendar>[]
        : _byAccount[_accounts[_accountIndex]]!;
    final safeCalendarIndex = calendars.isEmpty
        ? 0
        : _calendarIndex.clamp(0, calendars.length - 1);
    return AlertDialog(
      title: Text(widget.l10n.fabCalendar),
      content: SizedBox(
        width: 380,
        height: 210,
        child: _accounts.isEmpty
            ? Center(child: Text(widget.l10n.fabCalendar))
            : SharedBandWheelRow(
                height: 170,
                columns: <WheelColumnSpec>[
                  WheelColumnSpec(
                    label: widget.l10n.fabAccount,
                    entries: <WheelEntry>[
                      for (final key in _accounts)
                        WheelEntry(label: _accountLabel(key), value: key),
                    ],
                    selectedIndex: _accountIndex,
                    onSelected: (i) => setState(() {
                      _accountIndex = i;
                      _calendarIndex = 0;
                    }),
                  ),
                  WheelColumnSpec(
                    label: widget.l10n.fabCalendar,
                    entries: <WheelEntry>[
                      for (final c in calendars)
                        WheelEntry(label: c.name, value: c.id),
                    ],
                    selectedIndex: safeCalendarIndex,
                    onSelected: (i) => setState(() => _calendarIndex = i),
                  ),
                ],
              ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context)
              .pop(calendars.isEmpty ? '' : calendars[safeCalendarIndex].id),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}
