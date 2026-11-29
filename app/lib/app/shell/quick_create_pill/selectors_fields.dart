part of '../quick_create_pill.dart';

/// Reusable wheel builders shared by the entity-specific selector lists.
extension _QuickCreatePillFieldSelectors on _QuickCreatePillState {
  _PillSelector _dateSelector(
    BuildContext context,
    QuickAddStrings strings, {
    required String label,
    Key? headerKey,
  }) {
    return _PillSelector(
      label: label,
      headerKey: headerKey,
      wheel: KeyedSubtree(
        key: ValueKey<String>('quick-create-date-wheel-$_dateWheelNonce'),
        child: WheelPicker<_PillDate>(
          key: const ValueKey<String>('quick-create-date-wheel'),
          items: _dateItems(strings),
          value: _selectedDateChoice,
          onChanged: _onDateWheelChanged,
          itemExtent: _wheelExtent(context),
          semanticsLabel: label,
        ),
      ),
    );
  }

  List<WheelItem<_PillDate>> _dateItems(QuickAddStrings strings) {
    return <WheelItem<_PillDate>>[
      if (_kind == QuickCreateKind.task)
        const WheelItem<_PillDate>(
          value: _PillDate.none,
          label: 'No date',
          key: ValueKey<String>('quick-create-date-none'),
        ),
      WheelItem<_PillDate>(
        value: _PillDate.today,
        label: strings.today,
        key: const ValueKey<String>('quick-create-date-today'),
      ),
      WheelItem<_PillDate>(
        value: _PillDate.tomorrow,
        label: strings.tomorrow,
        key: const ValueKey<String>('quick-create-date-tomorrow'),
      ),
      if (_kind == QuickCreateKind.countdown)
        WheelItem<_PillDate>(
          value: _PillDate.in30Days,
          label: strings.countdownDefault,
          key: const ValueKey<String>('quick-create-date-in30'),
        ),
      WheelItem<_PillDate>(
        value: _PillDate.pickDate,
        label: strings.pickDate,
        key: const ValueKey<String>('quick-create-date-pick'),
      ),
    ];
  }

  _PillDate? get _plannedDateChoice {
    if (_plannedDate == null) return _PillDate.none;
    if (_isToday(_plannedDate)) return _PillDate.today;
    if (_isTomorrow(_plannedDate)) return _PillDate.tomorrow;
    return _PillDate.pickDate;
  }

  List<WheelItem<_PillDate>> _plannedDateItems() {
    return const <WheelItem<_PillDate>>[
      WheelItem<_PillDate>(
        value: _PillDate.none,
        label: 'No date',
        key: ValueKey<String>('quick-create-planned-none'),
      ),
      WheelItem<_PillDate>(
        value: _PillDate.today,
        label: 'Today',
        key: ValueKey<String>('quick-create-planned-today'),
      ),
      WheelItem<_PillDate>(
        value: _PillDate.tomorrow,
        label: 'Tomorrow',
        key: ValueKey<String>('quick-create-planned-tomorrow'),
      ),
      WheelItem<_PillDate>(
        value: _PillDate.pickDate,
        label: 'Pick',
        key: ValueKey<String>('quick-create-planned-pick'),
      ),
    ];
  }

  _PillSelector _prioritySelector(
    BuildContext context,
    QuickAddStrings strings,
  ) {
    return _PillSelector(
      label: strings.sectionPriority,
      headerKey: const ValueKey<String>('quick-create-prio-label'),
      wheel: WheelPicker<int>(
        key: const ValueKey<String>('quick-create-prio-wheel'),
        items: <WheelItem<int>>[
          for (var visual = 0; visual <= 4; visual++)
            WheelItem<int>(
              value: visual,
              label: visual == 0
                  ? strings.priorityNone
                  : strings.priorityLabel(visual),
              color: visual == 0 ? null : styleForVisualPriority(visual).color,
              key: ValueKey<String>('quick-create-prio-$visual'),
            ),
        ],
        value: _visualPriority,
        onChanged: _setPriority,
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionPriority,
      ),
    );
  }

  _PillSelector _listSelector(
    BuildContext context,
    QuickAddStrings strings,
    List<TaskList> lists,
  ) {
    return _PillSelector(
      label: strings.sectionList,
      headerKey: const ValueKey<String>('quick-create-list-label'),
      wheel: WheelPicker<String?>(
        key: const ValueKey<String>('quick-create-list-wheel'),
        items: <WheelItem<String?>>[
          const WheelItem<String?>(
            value: null,
            label: 'Default',
            key: ValueKey<String>('quick-create-list-default'),
          ),
          for (final list in lists)
            WheelItem<String?>(
              value: list.id,
              label: list.name,
              key: ValueKey<String>('quick-create-list-${list.id}'),
            ),
        ],
        value: lists.any((list) => list.id == _selectedListId)
            ? _selectedListId
            : null,
        onChanged: (id) => _update(() => _selectedListId = id),
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionList,
      ),
    );
  }

  _PillSelector _repeatSelector(
    BuildContext context,
    QuickAddStrings strings, {
    required String keyName,
    required Map<String?, String> options,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    final items = <WheelItem<String?>>[
      for (final entry in options.entries)
        WheelItem<String?>(
          value: entry.key,
          label: entry.value,
          key: ValueKey<String>('$keyName-${_rruleKey(entry.key)}'),
        ),
    ];
    if (value != null && !options.containsKey(value)) {
      items.add(
        WheelItem<String?>(
          value: value,
          label: 'Custom',
          key: ValueKey<String>('$keyName-custom'),
        ),
      );
    }
    return _PillSelector(
      label: strings.sectionRepeat,
      wheel: WheelPicker<String?>(
        key: ValueKey<String>(keyName),
        items: items,
        value: value,
        onChanged: onChanged,
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionRepeat,
      ),
    );
  }

  String _rruleKey(String? rrule) {
    if (rrule == null) return 'none';
    return rrule.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');
  }

  _PillSelector _reminderSelector(
    BuildContext context,
    QuickAddStrings strings, {
    required String keyName,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return _PillSelector(
      label: strings.sectionReminder,
      wheel: WheelPicker<int>(
        key: ValueKey<String>(keyName),
        items: <WheelItem<int>>[
          for (final minutes in ReminderOptions.presets)
            WheelItem<int>(
              value: minutes,
              label: ReminderOptions.label(minutes),
              key: ValueKey<String>('$keyName-$minutes'),
            ),
        ],
        value: value,
        onChanged: onChanged,
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionReminder,
      ),
    );
  }

  _PillSelector _alarmSelector(
    BuildContext context,
    QuickAddStrings strings, {
    required String keyName,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    return _PillSelector(
      label: strings.sectionAlarm,
      wheel: WheelPicker<String?>(
        key: ValueKey<String>(keyName),
        items: <WheelItem<String?>>[
          WheelItem<String?>(
            value: null,
            label: 'None',
            key: ValueKey<String>('$keyName-none'),
          ),
          for (final preset in AlarmPreset.values)
            WheelItem<String?>(
              value: preset.id,
              label: switch (preset) {
                AlarmPreset.notification => 'Notify',
                AlarmPreset.fullScreenShort => 'Full short',
                AlarmPreset.fullScreenLong => 'Full long',
              },
              key: ValueKey<String>('$keyName-${preset.id}'),
            ),
        ],
        value: value,
        onChanged: onChanged,
        itemExtent: _wheelExtent(context),
        semanticsLabel: strings.sectionAlarm,
      ),
    );
  }

  _PillSelector _boolSelector(
    BuildContext context, {
    required String label,
    required String keyName,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return _PillSelector(
      label: label,
      wheel: WheelPicker<bool>(
        key: ValueKey<String>(keyName),
        items: <WheelItem<bool>>[
          WheelItem<bool>(
            value: false,
            label: 'Off',
            key: ValueKey<String>('$keyName-off'),
          ),
          WheelItem<bool>(
            value: true,
            label: 'On',
            key: ValueKey<String>('$keyName-on'),
          ),
        ],
        value: value,
        onChanged: onChanged,
        itemExtent: _wheelExtent(context),
        semanticsLabel: label,
      ),
    );
  }

  _PillSelector _timeSelector(
    BuildContext context, {
    required String label,
    required String prefix,
    required TimeOfDay value,
    required ValueChanged<int> onHour,
    required ValueChanged<int> onMinute,
    Key? headerKey,
  }) {
    final extent = _wheelExtent(context);
    return _PillSelector(
      label: label,
      headerKey: headerKey,
      wide: true,
      wheel: Row(
        children: <Widget>[
          Expanded(
            child: WheelPicker<int>(
              key: ValueKey<String>('$prefix-hour-wheel'),
              items: <WheelItem<int>>[
                for (var hour = 0; hour < 24; hour++)
                  WheelItem<int>(
                    value: hour,
                    label: hour.toString().padLeft(2, '0'),
                    key: ValueKey<String>('$prefix-hour-$hour'),
                  ),
              ],
              value: value.hour,
              onChanged: onHour,
              itemExtent: extent,
              semanticsLabel: 'Hour',
            ),
          ),
          Expanded(
            child: WheelPicker<int>(
              key: ValueKey<String>('$prefix-minute-wheel'),
              items: <WheelItem<int>>[
                for (var minute = 0; minute < 60; minute++)
                  WheelItem<int>(
                    value: minute,
                    label: minute.toString().padLeft(2, '0'),
                    key: ValueKey<String>('$prefix-minute-$minute'),
                  ),
              ],
              value: value.minute,
              onChanged: onMinute,
              itemExtent: extent,
              semanticsLabel: 'Minute',
            ),
          ),
        ],
      ),
    );
  }
}
