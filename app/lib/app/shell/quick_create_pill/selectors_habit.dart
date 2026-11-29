part of '../quick_create_pill.dart';

const Map<String, String> _habitFrequencyOptions = <String, String>{
  'daily': 'Daily',
  'weekdays': 'Weekdays',
  'weekly': 'Weekly',
  'interval': 'Interval',
};

const List<String> _weekdayLabels = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

extension _QuickCreatePillHabitSelectors on _QuickCreatePillState {
  List<_PillSelector> _habitSelectors(
    BuildContext context,
    QuickAddStrings strings,
    double extent,
  ) {
    final sections =
        (ref.watch(habitSectionsProvider).value ?? const <HabitSection>[])
            .toList(growable: false);
    return <_PillSelector>[
      _PillSelector(
        label: strings.sectionFrequency,
        headerKey: const ValueKey<String>('quick-create-habit-frequency-label'),
        wheel: WheelPicker<String>(
          key: const ValueKey<String>('quick-create-habit-frequency-wheel'),
          items: <WheelItem<String>>[
            for (final entry in _habitFrequencyOptions.entries)
              WheelItem<String>(
                value: entry.key,
                label: entry.value,
                key: ValueKey<String>(
                  'quick-create-habit-frequency-${entry.key}',
                ),
              ),
          ],
          value: _habitFrequency,
          onChanged: (value) => _update(() {
            _habitFrequency = value;
            _habitFrequencyTouched = true;
          }),
          itemExtent: extent,
          semanticsLabel: strings.sectionFrequency,
        ),
      ),
      if (_habitFrequency == 'weekdays')
        _PillSelector(
          label: strings.sectionWeekdays,
          headerKey: const ValueKey<String>('quick-create-habit-days-label'),
          wheel: _MultiSelectWheel<int>(
            key: const ValueKey<String>('quick-create-habit-days-wheel'),
            items: <WheelItem<int>>[
              for (var day = 0; day < 7; day++)
                WheelItem<int>(
                  value: day,
                  label: _weekdayLabels[day],
                  key: ValueKey<String>('quick-create-habit-day-$day'),
                ),
            ],
            selected: <int>{
              for (var day = 0; day < 7; day++)
                if ((_habitWeekdaysMask & (1 << day)) != 0) day,
            },
            onToggle: _toggleHabitDay,
            itemExtent: extent,
            semanticsLabel: strings.sectionWeekdays,
          ),
        ),
      if (_habitFrequency == 'weekly')
        _PillSelector(
          label: strings.sectionPerWeek,
          wheel: WheelPicker<int>(
            key: const ValueKey<String>('quick-create-habit-target-wheel'),
            items: <WheelItem<int>>[
              for (var days = 1; days <= 7; days++)
                WheelItem<int>(
                  value: days,
                  label: '$days',
                  key: ValueKey<String>('quick-create-habit-target-$days'),
                ),
            ],
            value: _habitWeeklyTarget,
            onChanged: (value) => _update(() => _habitWeeklyTarget = value),
            itemExtent: extent,
            semanticsLabel: strings.sectionPerWeek,
          ),
        ),
      if (_habitFrequency == 'interval')
        _PillSelector(
          label: strings.sectionInterval,
          wheel: WheelPicker<int>(
            key: const ValueKey<String>('quick-create-habit-interval-wheel'),
            items: <WheelItem<int>>[
              for (var days = 2; days <= 30; days++)
                WheelItem<int>(
                  value: days,
                  label: '$days',
                  key: ValueKey<String>('quick-create-habit-interval-$days'),
                ),
            ],
            value: _habitIntervalDays,
            onChanged: (value) => _update(() => _habitIntervalDays = value),
            itemExtent: extent,
            semanticsLabel: strings.sectionInterval,
          ),
        ),
      _dateSelector(
        context,
        strings,
        label: strings.sectionStart,
        headerKey: const ValueKey<String>('quick-create-start-label'),
      ),
      if (sections.isNotEmpty) _sectionSelector(context, strings, sections),
      _boolSelector(
        context,
        label: strings.sectionReminder,
        keyName: 'quick-create-habit-reminder-wheel',
        value: _habitReminderOn,
        onChanged: (value) => _update(() {
          _habitReminderOn = value;
          _habitReminder ??= const TimeOfDay(hour: 9, minute: 0);
        }),
      ),
      if (_habitReminderOn)
        _timeSelector(
          context,
          label: strings.sectionTime,
          prefix: 'quick-create-habit-time',
          value: _habitReminder ?? const TimeOfDay(hour: 9, minute: 0),
          onHour: (hour) => _setHabitReminder(hour: hour),
          onMinute: (minute) => _setHabitReminder(minute: minute),
        ),
      _alarmSelector(
        context,
        strings,
        keyName: 'quick-create-habit-alarm-wheel',
        value: _habitAlarm,
        onChanged: (value) => _update(() => _habitAlarm = value),
      ),
    ];
  }

  _PillSelector _sectionSelector(
    BuildContext context,
    QuickAddStrings strings,
    List<HabitSection> sections,
  ) {
    return _PillSelector(
      label: strings.sectionSection,
      wheel: WheelPicker<String?>(
        key: const ValueKey<String>('quick-create-habit-section-wheel'),
        items: <WheelItem<String?>>[
          const WheelItem<String?>(
            value: null,
            label: 'None',
            key: ValueKey<String>('quick-create-habit-section-none'),
          ),
          for (final section in sections)
            WheelItem<String?>(
              value: section.id,
              label: section.name,
              key: ValueKey<String>('quick-create-habit-section-${section.id}'),
            ),
        ],
        value: sections.any((section) => section.id == _habitSectionId)
            ? _habitSectionId
            : null,
        onChanged: (id) => _update(() => _habitSectionId = id),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionSection,
      ),
    );
  }

  static const Map<String, int> _weekdayCodes = <String, int>{
    'MO': 0,
    'TU': 1,
    'WE': 2,
    'TH': 3,
    'FR': 4,
    'SA': 5,
    'SU': 6,
  };

  /// Mirrors recurrence typed in the field ("every Monday") into the habit
  /// frequency wheels until the user picks a frequency by hand.
  void _applyHabitRrule(String? rrule) {
    if (_habitFrequencyTouched) return;
    if (rrule == null || rrule == 'FREQ=DAILY') {
      _habitFrequency = 'daily';
      return;
    }
    if (rrule.startsWith('FREQ=WEEKLY')) {
      final match = RegExp(r'BYDAY=([A-Z,]+)').firstMatch(rrule);
      if (match == null) {
        _habitFrequency = 'weekly';
        return;
      }
      var mask = 0;
      for (final code in match.group(1)!.split(',')) {
        final bit = _weekdayCodes[code];
        if (bit != null) mask |= 1 << bit;
      }
      if (mask != 0) {
        _habitFrequency = 'weekdays';
        _habitWeekdaysMask = mask;
      } else {
        _habitFrequency = 'weekly';
      }
      return;
    }
    _habitFrequency = 'daily';
  }

  void _toggleHabitDay(int day) {
    final next = _habitWeekdaysMask ^ (1 << day);
    if (next == 0) return;
    _update(() => _habitWeekdaysMask = next);
  }

  void _setHabitReminder({int? hour, int? minute}) {
    final current = _habitReminder ?? const TimeOfDay(hour: 9, minute: 0);
    _update(() {
      _habitReminderOn = true;
      _habitReminder = TimeOfDay(
        hour: hour ?? current.hour,
        minute: minute ?? current.minute,
      );
    });
  }
}
