part of '../quick_create_pill.dart';

const Map<String?, String> _eventRepeatOptions = <String?, String>{
  null: 'None',
  'FREQ=DAILY': 'Daily',
  'FREQ=WEEKLY': 'Weekly',
  'FREQ=MONTHLY': 'Monthly',
  'FREQ=YEARLY': 'Yearly',
  'FREQ=MONTHLY;BYMONTHDAY=-1': 'Last day',
};

const Map<int, String> _eventDurationOptions = <int, String>{
  15: '15 min',
  30: '30 min',
  45: '45 min',
  60: '1 h',
  90: '1.5 h',
  120: '2 h',
  180: '3 h',
  240: '4 h',
  480: '8 h',
};

const Map<String?, String> _timezoneOptions = <String?, String>{
  null: 'Local',
  'UTC': 'UTC',
  'America/Sao_Paulo': 'São Paulo',
  'America/New_York': 'New York',
  'Europe/London': 'London',
  'Asia/Tokyo': 'Tokyo',
};

extension _QuickCreatePillEventSelectors on _QuickCreatePillState {
  List<_PillSelector> _eventSelectors(
    BuildContext context,
    QuickAddStrings strings,
    double extent,
  ) {
    final calendars = (ref.watch(calendarsProvider).value ?? const <Calendar>[])
        .where((calendar) => calendar.deletedAt == null && !calendar.readOnly)
        .toList(growable: false);
    return <_PillSelector>[
      if (calendars.isNotEmpty) _calendarSelector(context, strings, calendars),
      _dateSelector(
        context,
        strings,
        label: strings.sectionDate,
        headerKey: const ValueKey<String>('quick-create-date-label'),
      ),
      _boolSelector(
        context,
        label: strings.sectionAllDay,
        keyName: 'quick-create-all-day-wheel',
        value: _eventAllDay,
        onChanged: (value) => _update(() => _eventAllDay = value),
      ),
      if (!_eventAllDay)
        _timeSelector(
          context,
          label: strings.sectionTime,
          headerKey: const ValueKey<String>('quick-create-time-label'),
          prefix: 'quick-create-time',
          value: _displayTime,
          onHour: (hour) => _setTime(hour: hour),
          onMinute: (minute) => _setTime(minute: minute),
        ),
      _eventLengthSelector(context, strings),
      _repeatSelector(
        context,
        strings,
        keyName: 'quick-create-event-repeat-wheel',
        options: _eventRepeatOptions,
        value: _effectiveEventRepeat,
        onChanged: (value) => _update(() {
          _eventRepeatSet = true;
          _eventRepeat = value;
        }),
      ),
      _reminderSelector(
        context,
        strings,
        keyName: 'quick-create-event-reminder-wheel',
        value: _eventReminderOffset,
        onChanged: (value) => _update(() => _eventReminderOffset = value),
      ),
      _alarmSelector(
        context,
        strings,
        keyName: 'quick-create-event-alarm-wheel',
        value: _eventAlarm,
        onChanged: (value) => _update(() => _eventAlarm = value),
      ),
      _eventColorSelector(context, strings),
      _timezoneSelector(context, strings),
      _boolSelector(
        context,
        label: strings.sectionMeet,
        keyName: 'quick-create-meet-wheel',
        value: _eventMeet,
        onChanged: (value) => _update(() => _eventMeet = value),
      ),
    ];
  }

  _PillSelector _eventLengthSelector(
    BuildContext context,
    QuickAddStrings strings,
  ) {
    final options = _eventAllDay
        ? <int, String>{for (var days = 1; days <= 7; days++) days: '$days d'}
        : _eventDurationOptions;
    return _PillSelector(
      label: _eventAllDay ? strings.sectionDays : strings.sectionLength,
      wheel: WheelPicker<int>(
        key: const ValueKey<String>('quick-create-duration-wheel'),
        items: <WheelItem<int>>[
          for (final entry in options.entries)
            WheelItem<int>(
              value: entry.key,
              label: entry.value,
              key: ValueKey<String>('quick-create-duration-${entry.key}'),
            ),
        ],
        value: _eventAllDay ? _eventAllDayDays : _eventDurationMin,
        onChanged: (value) => _update(() {
          if (_eventAllDay) {
            _eventAllDayDays = value;
          } else {
            _eventDurationMin = value;
          }
        }),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionLength,
      ),
    );
  }

  _PillSelector _eventColorSelector(
    BuildContext context,
    QuickAddStrings strings,
  ) {
    return _PillSelector(
      label: strings.sectionColor,
      wheel: WheelPicker<String?>(
        key: const ValueKey<String>('quick-create-color-wheel'),
        items: <WheelItem<String?>>[
          const WheelItem<String?>(
            value: null,
            label: 'Default',
            key: ValueKey<String>('quick-create-color-default'),
          ),
          for (final entry in googleCalendarColors.entries)
            WheelItem<String?>(
              value: entry.key,
              label: 'Color ${entry.key}',
              color: entry.value,
              key: ValueKey<String>('quick-create-color-${entry.key}'),
            ),
        ],
        value: googleCalendarColors.containsKey(_eventColorId)
            ? _eventColorId
            : null,
        onChanged: (color) => _update(() => _eventColorId = color),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionColor,
      ),
    );
  }

  _PillSelector _timezoneSelector(
    BuildContext context,
    QuickAddStrings strings,
  ) {
    return _PillSelector(
      label: strings.sectionTimezone,
      wheel: WheelPicker<String?>(
        key: const ValueKey<String>('quick-create-timezone-wheel'),
        items: <WheelItem<String?>>[
          for (final entry in _timezoneOptions.entries)
            WheelItem<String?>(
              value: entry.key,
              label: entry.value,
              key: ValueKey<String>(
                'quick-create-timezone-${entry.key ?? 'local'}',
              ),
            ),
        ],
        value: _timezoneOptions.containsKey(_eventTimezone)
            ? _eventTimezone
            : null,
        onChanged: (timezone) => _update(() => _eventTimezone = timezone),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionTimezone,
      ),
    );
  }

  _PillSelector _calendarSelector(
    BuildContext context,
    QuickAddStrings strings,
    List<Calendar> calendars,
  ) {
    return _PillSelector(
      label: strings.sectionCalendar,
      wheel: WheelPicker<String?>(
        key: const ValueKey<String>('quick-create-calendar-wheel'),
        items: <WheelItem<String?>>[
          const WheelItem<String?>(
            value: null,
            label: 'Default',
            key: ValueKey<String>('quick-create-calendar-default'),
          ),
          for (final calendar in calendars)
            WheelItem<String?>(
              value: calendar.id,
              label: calendar.name,
              key: ValueKey<String>('quick-create-calendar-${calendar.id}'),
            ),
        ],
        value: calendars.any((calendar) => calendar.id == _eventCalendarId)
            ? _eventCalendarId
            : null,
        onChanged: (id) => _update(() => _eventCalendarId = id),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionCalendar,
      ),
    );
  }
}
