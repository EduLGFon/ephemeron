part of '../quick_create_pill.dart';

const Map<String?, String> _taskRepeatOptions = <String?, String>{
  null: 'None',
  'FREQ=DAILY': 'Daily',
  'FREQ=WEEKLY': 'Weekly',
  'FREQ=MONTHLY': 'Monthly',
  'FREQ=YEARLY': 'Yearly',
};

extension _QuickCreatePillTaskSelectors on _QuickCreatePillState {
  List<_PillSelector> _taskSelectors(
    BuildContext context,
    QuickAddStrings strings,
    double extent,
  ) {
    final lists = (ref.watch(taskListsProvider).value ?? const <TaskList>[])
        .where((list) => list.deletedAt == null)
        .toList(growable: false);
    return <_PillSelector>[
      _dateSelector(
        context,
        strings,
        label: strings.sectionDate,
        headerKey: const ValueKey<String>('quick-create-date-label'),
      ),
      _timeSelector(
        context,
        label: strings.sectionTime,
        headerKey: const ValueKey<String>('quick-create-time-label'),
        prefix: 'quick-create-time',
        value: _displayTime,
        onHour: (hour) => _setTime(hour: hour),
        onMinute: (minute) => _setTime(minute: minute),
      ),
      _PillSelector(
        label: strings.sectionPlanned,
        headerKey: const ValueKey<String>('quick-create-planned-label'),
        wheel: KeyedSubtree(
          key: ValueKey<String>(
            'quick-create-planned-wheel-$_plannedDateWheelNonce',
          ),
          child: WheelPicker<_PillDate>(
            key: const ValueKey<String>('quick-create-planned-wheel'),
            items: _plannedDateItems(),
            value: _plannedDateChoice,
            onChanged: _onPlannedWheelChanged,
            itemExtent: extent,
            semanticsLabel: strings.sectionPlanned,
          ),
        ),
      ),
      _prioritySelector(context, strings),
      if (lists.isNotEmpty) _listSelector(context, strings, lists),
      _repeatSelector(
        context,
        strings,
        keyName: 'quick-create-repeat-wheel',
        options: _taskRepeatOptions,
        value: _effectiveTaskRepeat,
        onChanged: (value) => _update(() {
          _taskRepeatSet = true;
          _taskRepeat = value;
        }),
      ),
      _reminderSelector(
        context,
        strings,
        keyName: 'quick-create-reminder-wheel',
        value: _taskReminderOffset,
        onChanged: (value) => _update(() => _taskReminderOffset = value),
      ),
      _alarmSelector(
        context,
        strings,
        keyName: 'quick-create-alarm-wheel',
        value: _taskAlarm,
        onChanged: (value) => _update(() => _taskAlarm = value),
      ),
      _boolSelector(
        context,
        label: strings.sectionPinned,
        keyName: 'quick-create-pinned-wheel',
        value: _taskPinned,
        onChanged: (value) => _update(() => _taskPinned = value),
      ),
    ];
  }
}
