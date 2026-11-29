part of '../quick_create_pill.dart';

extension _QuickCreatePillCreate on _QuickCreatePillState {
  Future<void> _save() async {
    if (_busy) return;
    final parsed = _parsed;
    if (parsed == null || parsed.title.trim().isEmpty) return;
    final strings = QuickAddStrings.of(context);
    _update(() => _busy = true);
    var openedEditor = false;
    try {
      switch (_kind) {
        case QuickCreateKind.task:
          await _ensureAlarmPermission(_taskAlarm);
          if (!mounted) return;
          await _createTask(parsed);
        case QuickCreateKind.event:
          await _ensureAlarmPermission(_eventAlarm);
          if (!mounted) return;
          openedEditor = await _createEvent(parsed);
        case QuickCreateKind.habit:
          await _ensureAlarmPermission(_habitAlarm);
          if (!mounted) return;
          await _createHabit(parsed);
        case QuickCreateKind.countdown:
          await _ensureAlarmPermission(_countdownAlarm);
          if (!mounted) return;
          await _createCountdown(parsed);
      }
    } catch (_) {
      if (!mounted) return;
      _update(() => _busy = false);
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(strings.saveFailed)));
      return;
    }
    if (!mounted) return;
    _QuickCreatePillState._lastKind = _kind;
    if (openedEditor) {
      _close(clear: true);
      return;
    }
    AppFeedback.success();
    _close(clear: true);
  }

  Future<void> _ensureAlarmPermission(String? alarm) async {
    final preset = AlarmPreset.tryParse(alarm);
    if (preset == null) return;
    await AppPermissions.ensureAlarmPrereqs(
      context,
      exactAlarm: preset.needsAlarmClock,
      fullScreen: preset.usesFullScreen,
    );
  }

  Future<void> _createTask(QuickAddParsed parsed) async {
    final repo = ref.read(taskRepositoryProvider);
    final listId = await _resolveTaskList(parsed);
    final due = _effectiveDue;
    await repo.createTask(
      title: parsed.title,
      listId: listId,
      priority: _effectivePriority,
      dueDate: due == null ? null : formatYmd(due),
      dueTime: due == null || (due.hour == 0 && due.minute == 0)
          ? null
          : due.hour * 60 + due.minute,
      plannedDate: _plannedDate == null ? null : formatYmd(_plannedDate!),
      rrule: _effectiveTaskRepeat,
      tags: parsed.tags,
      reminders: encodeReminderOffsets(<int>[_taskReminderOffset]),
      alarmPreset: _taskAlarm,
      pinned: _taskPinned,
    );
    ref.read(occurrenceDirtyProvider.notifier).markDirty();
    if (listId != null) {
      try {
        final settings = await ref.read(settingsRepositoryProvider.future);
        await settings.setSelectedTaskListId(listId);
      } catch (_) {}
    }
  }

  Future<String?> _resolveTaskList(QuickAddParsed parsed) async {
    final repo = ref.read(taskRepositoryProvider);
    final lists = await ref.read(taskListsProvider.future);
    final selected = _selectedListId;
    if (selected != null &&
        lists.any((l) => l.id == selected && l.deletedAt == null)) {
      return selected;
    }
    final parsedList = parsed.list;
    if (parsedList != null) {
      final match = lists
          .where(
            (l) =>
                l.deletedAt == null &&
                l.name.toLowerCase() == parsedList.toLowerCase(),
          )
          .firstOrNull;
      return match?.id ?? await repo.createList(parsedList);
    }
    try {
      final settings = await ref.read(settingsRepositoryProvider.future);
      final last = settings.selectedTaskListId;
      if (last != null &&
          lists.any((l) => l.id == last && l.deletedAt == null)) {
        return last;
      }
    } catch (_) {}
    return null;
  }

  /// Returns true when no writable calendar exists and the full event editor
  /// was opened with the selected title, time and options instead.
  Future<bool> _createEvent(QuickAddParsed parsed) async {
    final calendars = await ref.read(calendarsProvider.future);
    final writable = calendars
        .where((c) => c.deletedAt == null && !c.readOnly)
        .toList();
    final start = _eventStartFor(DateTime.now(), _effectiveDue);
    final end = start.add(Duration(minutes: _eventDurationMin));
    if (writable.isEmpty) {
      if (!mounted) return true;
      await showEventEditor(
        context,
        initialStart: start,
        initialEnd: _eventAllDay ? null : end,
        initialAllDay: _eventAllDay ? true : null,
        restoredDraft: <String, dynamic>{
          'title': parsed.title,
          if (_eventAllDay) 'allDay': true,
          if (!_eventAllDay) 'startMs': start.millisecondsSinceEpoch,
          if (!_eventAllDay) 'endMs': end.millisecondsSinceEpoch,
          if (_effectiveEventRepeat != null) 'rrule': _effectiveEventRepeat,
          'reminders': <int>[_eventReminderOffset],
          if (_eventAlarm != null) 'alarmPreset': _eventAlarm,
          if (_eventColorId != null) 'colorId': _eventColorId,
          if (_eventTimezone != null) 'tzId': _eventTimezone,
          if (_eventMeet) 'addMeet': true,
        },
      );
      return true;
    }
    final settings = await ref.read(settingsRepositoryProvider.future);
    final defaultId = settings.defaultCalendarId;
    final selectedId = _eventCalendarId;
    final calendar =
        writable.where((c) => c.id == selectedId).firstOrNull ??
        writable.where((c) => c.id == defaultId).firstOrNull ??
        writable.first;
    final repo = ref.read(eventRepositoryProvider);
    final rrule = _effectiveEventRepeat;
    if (_eventAllDay) {
      final day = DateTime(start.year, start.month, start.day);
      await repo.createEvent(
        calendarId: calendar.id,
        title: parsed.title,
        startDate: formatYmd(day),
        endDate: formatYmd(day.add(Duration(days: _eventAllDayDays))),
        allDay: true,
        rrule: rrule,
        colorId: _eventColorId,
        tzId: _eventTimezone,
        createMeet: _eventMeet,
        reminders: encodeReminderOffsets(<int>[_eventReminderOffset]),
        alarmPreset: _eventAlarm,
      );
    } else {
      await repo.createEvent(
        calendarId: calendar.id,
        title: parsed.title,
        startUtc: start.toUtc(),
        endUtc: end.toUtc(),
        rrule: rrule,
        colorId: _eventColorId,
        tzId: _eventTimezone,
        createMeet: _eventMeet,
        reminders: encodeReminderOffsets(<int>[_eventReminderOffset]),
        alarmPreset: _eventAlarm,
      );
    }
    ref.read(occurrenceDirtyProvider.notifier).markDirty();
    try {
      await settings.setDefaultCalendarId(calendar.id);
    } catch (_) {}
    return false;
  }

  Future<void> _createHabit(QuickAddParsed parsed) async {
    final start = _effectiveDue ?? DateTime.now();
    await ref
        .read(habitRepositoryProvider)
        .createHabit(
          name: parsed.title,
          sectionId: _habitSectionId,
          frequency: _habitFrequency,
          weekdaysMask: _habitFrequency == 'weekdays' ? _habitWeekdaysMask : 0,
          weeklyTarget: _habitFrequency == 'weekly' ? _habitWeeklyTarget : null,
          intervalDays: _habitFrequency == 'interval'
              ? _habitIntervalDays
              : null,
          startDate: habitDateKey(start),
          reminderTime: _habitReminderOn && _habitReminder != null
              ? formatHhmm(_habitReminder!.hour, _habitReminder!.minute)
              : null,
          alarmPreset: _habitAlarm,
        );
  }

  Future<void> _createCountdown(QuickAddParsed parsed) async {
    final target =
        _effectiveDue ?? DateTime.now().add(const Duration(days: 30));
    await ref
        .read(countdownRepositoryProvider)
        .createCountdown(
          title: parsed.title,
          targetDate: formatYmd(target),
          yearlyRepeat: _countdownYearly,
          showAge: _countdownShowAge,
          alertOffsetDays: _countdownAlertDays,
          alertTimeMin:
              _countdownAlertTime.hour * 60 + _countdownAlertTime.minute,
          alarmPreset: _countdownAlarm,
        );
  }
}
