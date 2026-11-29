part of '../quick_create_pill.dart';

const Map<int, String> _countdownAlertDayOptions = <int, String>{
  0: 'On day',
  1: '1 day',
  3: '3 days',
  7: '7 days',
};

extension _QuickCreatePillCountdownSelectors on _QuickCreatePillState {
  List<_PillSelector> _countdownSelectors(
    BuildContext context,
    QuickAddStrings strings,
    double extent,
  ) {
    return <_PillSelector>[
      _dateSelector(
        context,
        strings,
        label: strings.sectionDate,
        headerKey: const ValueKey<String>('quick-create-date-label'),
      ),
      _PillSelector(
        label: strings.sectionAlertDays,
        wheel: WheelPicker<int>(
          key: const ValueKey<String>('quick-create-countdown-alert-days'),
          items: <WheelItem<int>>[
            for (final entry in _countdownAlertDayOptions.entries)
              WheelItem<int>(
                value: entry.key,
                label: entry.value,
                key: ValueKey<String>(
                  'quick-create-countdown-alert-days-${entry.key}',
                ),
              ),
          ],
          value: _countdownAlertDays,
          onChanged: (value) => _update(() => _countdownAlertDays = value),
          itemExtent: extent,
          semanticsLabel: strings.sectionAlertDays,
        ),
      ),
      _timeSelector(
        context,
        label: strings.sectionAlertTime,
        headerKey: const ValueKey<String>(
          'quick-create-countdown-alert-time-label',
        ),
        prefix: 'quick-create-countdown-alert-time',
        value: _countdownAlertTime,
        onHour: (hour) => _setCountdownAlertTime(hour: hour),
        onMinute: (minute) => _setCountdownAlertTime(minute: minute),
      ),
      _boolSelector(
        context,
        label: strings.sectionYearly,
        keyName: 'quick-create-countdown-yearly-wheel',
        value: _countdownYearly,
        onChanged: (value) => _update(() => _countdownYearly = value),
      ),
      _boolSelector(
        context,
        label: strings.sectionShowAge,
        keyName: 'quick-create-countdown-show-age-wheel',
        value: _countdownShowAge,
        onChanged: (value) => _update(() => _countdownShowAge = value),
      ),
      _alarmSelector(
        context,
        strings,
        keyName: 'quick-create-countdown-alarm-wheel',
        value: _countdownAlarm,
        onChanged: (value) => _update(() => _countdownAlarm = value),
      ),
    ];
  }

  void _setCountdownAlertTime({int? hour, int? minute}) {
    final current = _countdownAlertTime;
    _update(() {
      _countdownAlertTime = TimeOfDay(
        hour: hour ?? current.hour,
        minute: minute ?? current.minute,
      );
    });
  }
}
