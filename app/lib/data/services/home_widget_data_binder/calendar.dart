part of '../home_widget_data_binder.dart';

const List<String> _monthNames = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _monthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

String _monthTitle(DateTime d) =>
    '${_monthNames[d.month - 1]} ${d.year.toString().padLeft(4, '0')}';

DateTime? _tryParseMonthKey(String raw) {
  final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final year = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  if (year < 1 || month < 1 || month > 12) return null;
  return DateTime(year, month);
}

extension HomeWidgetDataBinderCalendar on HomeWidgetDataBinder {
  Future<void> _refreshEvents() async {
    try {
      final repo = ref.read(occurrenceRepositoryProvider);
      final now = DateTime.now();
      final key =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final occs = await repo.watchDay(key).first;
      final titles = occs.take(5).map((o) => o.title).toList();
      await _svc.updateCollection(
        keyPrefix: 'day_agenda_collection',
        provider: 'DayAgendaCollectionProvider',
        title: 'Today',
        items: occs
            .take(5)
            .map((o) => {'id': o.id, 'title': o.title})
            .toList()
            .cast<Map<String, String>>(),
      );
      _mark('day_agenda_collection');
      await _svc.updateByPrefix(
        keyPrefix: 'next_events',
        title: titles.isEmpty ? 'No events' : titles.first,
        body: titles.length > 1 ? titles.skip(1).join('\n') : '',
      );
      _mark('next_events');
      await _refreshMonthCalendar();
    } catch (_) {}
  }

  /// Week payload shared by the text push and the image renderer.
  /// Honors the persisted week-widget options: [WeekWidgetOptions.dayCount]
  /// columns starting at the persisted anchor (or the current week / today
  /// when no anchor is stored). The anchor survives restart and refresh.
  Future<
    ({
      DateTime start,
      List<WeekCalendarDay> days,
      String title,
      String body,
      String dayKeys,
      WeekWidgetTheme theme,
    })
  >
  _weekCalendarData() async {
    var firstDay = DateTime.sunday;
    try {
      final settings = await ref.read(settingsRepositoryProvider.future);
      firstDay = settings.weekStart;
    } catch (_) {}
    final options = await WeekWidgetOptions.load();
    final dayCount = WeekWidgetOptions.sanitizeDayCount(options.dayCount);
    final now = DateTime.now();
    DateTime start;
    final anchor = options.anchorDayKey == null
        ? null
        : WeekWidgetOptions.tryParseDayKey(options.anchorDayKey!);
    if (anchor != null) {
      start = anchor;
    } else if (dayCount == 7) {
      start = weekStartFor(now, weekStartDay: firstDay);
    } else {
      final today = DateTime(now.year, now.month, now.day);
      start = today;
    }
    final end = start.add(Duration(days: dayCount));
    final occs = await ref
        .read(occurrenceRepositoryProvider)
        .watchWindow(start, end)
        .first;
    final days = buildWeekCalendar(
      occurrences: occs,
      weekStart: start,
      dayCount: dayCount,
    );
    return (
      start: start,
      days: days,
      title: weekCalendarTitle(start, dayCount: dayCount),
      body: weekCalendarBody(days),
      dayKeys: days.map((d) => dateKey(d.date)).join(','),
      theme: options.theme,
    );
  }

  Future<void> _refreshWeekCalendar() async {
    try {
      final data = await _weekCalendarData();
      await _svc.update(
        keyPrefix: 'week_calendar',
        provider: 'WeekCalendarWidgetProvider',
        title: data.title,
        body: data.body,
        extra: {'days': data.dayKeys, 'theme': data.theme.key},
      );
      _mark('week_calendar');
    } catch (_) {}
  }

  /// Re-renders the week widget immediately, bypassing the 15-minute
  /// throttle. Used after the user taps previous/next so the new range
  /// appears right away. The native provider cannot re-render the Flutter
  /// image by itself; this foreground re-render is the documented path.
  Future<void> refreshWeekCalendarNow({bool skipThrottle = true}) async {
    try {
      if (skipThrottle) {
        // Best-effort: still record the render time for the throttle.
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(
            'widget_image_last_week_calendar',
            DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {}
      }
      final data = await _weekCalendarData();
      final path = await WidgetImageService().renderWeekCalendar(
        days: data.days,
        now: DateTime.now(),
        theme: data.theme,
      );
      if (path != null) {
        await _svc.update(
          keyPrefix: 'week_calendar',
          provider: 'WeekCalendarWidgetProvider',
          title: data.title,
          body: data.body,
          imagePath: path,
          extra: {'days': data.dayKeys, 'theme': data.theme.key},
        );
      }
    } catch (_) {}
  }

  /// Shifts the persisted week-widget anchor by one visible span and
  /// re-renders the widget foreground. Returns the new anchor start.
  Future<DateTime> shiftWeekWidgetAnchor(int direction) async {
    final options = await WeekWidgetOptions.load();
    final dayCount = WeekWidgetOptions.sanitizeDayCount(options.dayCount);
    var firstDay = DateTime.sunday;
    try {
      final settings = await ref.read(settingsRepositoryProvider.future);
      firstDay = settings.weekStart;
    } catch (_) {}
    final now = DateTime.now();
    final current =
        (options.anchorDayKey == null
            ? null
            : WeekWidgetOptions.tryParseDayKey(options.anchorDayKey!)) ??
        (dayCount == 7
            ? weekStartFor(now, weekStartDay: firstDay)
            : DateTime(now.year, now.month, now.day));
    final shifted = WeekWidgetOptions.shiftAnchor(current, dayCount, direction);
    await options
        .copyWith(anchorDayKey: () => WeekWidgetOptions.dayKey(shifted))
        .save();
    await refreshWeekCalendarNow();
    return shifted;
  }

  /// Clears the persisted anchor so the widget shows the current week.
  Future<void> resetWeekWidgetAnchor() async {
    final options = await WeekWidgetOptions.load();
    await options.copyWith(anchorDayKey: () => null).save();
    await refreshWeekCalendarNow();
  }

  Future<void> _refreshMonthCalendar() async {
    try {
      final settings = await ref.read(settingsRepositoryProvider.future);
      final firstDay = settings.weekStart;
      final prefs = await SharedPreferences.getInstance();
      final theme = prefs.getString('month_widget_theme') ?? 'light';
      final themeObj = WidgetSurfaceTheme.parse(theme);
      final anchor = prefs.getString('month_widget_anchor');
      final now = DateTime.now();
      final month = (anchor == null || anchor.isEmpty)
          ? DateTime(now.year, now.month)
          : (_tryParseMonthKey(anchor) ?? DateTime(now.year, now.month));
      final monthStart = DateTime(month.year, month.month, 1);
      final gridStart = weekStartFor(monthStart, weekStartDay: firstDay);
      final gridStartKey = dateKey(gridStart);
      final lastDay = DateTime(
        gridStart.year,
        gridStart.month,
        gridStart.day + 41,
      );
      final gridEndKey = dateKey(lastDay);
      final repo = ref.read(occurrenceRepositoryProvider);
      final occs = await repo
          .watchWindow(
            gridStart,
            DateTime(gridStart.year, gridStart.month, gridStart.day + 42),
          )
          .first;
      final habitRepo = ref.read(habitRepositoryProvider);
      final habits = await habitRepo
          .watchCalendarEntries(gridStartKey, gridEndKey)
          .first;
      final palette = await WidgetPalette.load(themeObj);
      final time24h = settings.time24h;

      String fmtTime(DateTime dt) {
        if (time24h) {
          return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
        }
        final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
        final m = dt.minute.toString().padLeft(2, '0');
        final ampm = dt.hour < 12 ? 'AM' : 'PM';
        return '$h:$m $ampm';
      }

      // Group occurrences and habits by day.
      final eventsByDay = <String, List<Map<String, dynamic>>>{};
      for (final o in occs) {
        final key = o.dayKey;
        final start = DateTime.fromMillisecondsSinceEpoch(o.startUtc);
        final durationMs = o.endUtc - o.startUtc;
        final allDay = durationMs >= const Duration(hours: 23).inMilliseconds;
        final title = (o.title ?? '').trim();
        final color = widgetEventColorHex(o.colorId, palette);
        final time = allDay ? 'All day' : fmtTime(start.toLocal());
        eventsByDay.putIfAbsent(key, () => <Map<String, dynamic>>[]).add({
          'title': title.isEmpty ? 'Untitled' : title,
          'color': color,
          'time': time,
          'allDay': allDay,
          '_startUtc': o.startUtc,
        });
      }
      // Sort each day's events: all-day first then startUtc.
      for (final entry in eventsByDay.entries) {
        entry.value.sort((a, b) {
          final ad = a['allDay'] as bool;
          final bd = b['allDay'] as bool;
          if (ad != bd) return ad ? -1 : 1;
          return (a['_startUtc'] as int).compareTo(b['_startUtc'] as int);
        });
        for (final e in entry.value) {
          e.remove('_startUtc');
        }
      }

      final habitsByDay = <String, List<Map<String, dynamic>>>{};
      for (final h in habits) {
        habitsByDay.putIfAbsent(h.dayKey, () => <Map<String, dynamic>>[]).add({
          'name': h.habitName,
          'done': h.done,
          'skipped': h.skipped,
        });
      }

      // Build days map for all 42 grid cells.
      final daysMap = <String, Map<String, dynamic>>{};
      final eventDays = <int>{};
      for (var i = 0; i < 42; i++) {
        final day = DateTime(
          gridStart.year,
          gridStart.month,
          gridStart.day + i,
        );
        final key = dateKey(day);
        final evs = (eventsByDay[key] ?? const <Map<String, dynamic>>[])
            .map(
              (e) => {
                'title': e['title'],
                'color': e['color'],
                'time': e['time'],
                'allDay': e['allDay'],
              },
            )
            .toList();
        final hs = (habitsByDay[key] ?? const <Map<String, dynamic>>[])
            .map(
              (h) => {
                'name': h['name'],
                'done': h['done'],
                'skipped': h['skipped'],
              },
            )
            .toList();
        daysMap[key] = {'events': evs, 'habits': hs};
        if (key.startsWith(_monthKey(month))) {
          final parts = key.split('-');
          if (parts.length == 3) {
            final d = int.tryParse(parts[2]);
            if (d != null && evs.isNotEmpty) eventDays.add(d);
          }
        }
      }

      final sortedDays = eventDays.toList()..sort();
      final isCurrentMonth = month.year == now.year && month.month == now.month;
      final todayKey =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      String body;
      if (isCurrentMonth) {
        final titles = (eventsByDay[todayKey] ?? const <Map<String, dynamic>>[])
            .take(5)
            .map((e) => e['title'] as String)
            .where((t) => t.isNotEmpty)
            .toList();
        body = titles.isEmpty ? 'No events today.' : titles.join('\n');
      } else {
        body = '${sortedDays.length} events';
      }

      // Selected key.
      String? prevSelected;
      try {
        prevSelected = await HomeWidget.getWidgetData<String>(
          'month_calendar_selected_key',
        );
      } catch (_) {}
      final shownMonthKey = _monthKey(month);
      String selectedKey;
      if (prevSelected != null && prevSelected.startsWith('$shownMonthKey-')) {
        selectedKey = prevSelected;
      } else if (todayKey.startsWith('$shownMonthKey-')) {
        selectedKey = todayKey;
      } else {
        selectedKey = dateKey(monthStart);
      }

      final paletteExtra = await widgetPaletteExtra(themeObj);

      final extra = <String, String>{
        'year': month.year.toString(),
        'month': month.month.toString(),
        'first_day': firstDay.toString(),
        'event_days': sortedDays.join(','),
        'today_key': todayKey,
        'month_key': _monthKey(month),
        'theme': theme,
        'days': jsonEncode(daysMap),
        'selected_key': selectedKey,
      };
      extra.addAll(paletteExtra);

      await _svc.update(
        keyPrefix: 'month_calendar',
        provider: 'MonthCalendarWidgetProvider',
        title: _monthTitle(month),
        body: body,
        extra: extra,
      );
      _mark('month_calendar');
    } catch (_) {}
  }

  /// Shifts the persisted month-widget anchor by one month and re-renders.
  /// Returns the first day of the shifted month.
  Future<DateTime> shiftMonthWidgetAnchor(int direction) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final anchor = prefs.getString('month_widget_anchor');
    final base = (anchor == null || anchor.isEmpty)
        ? DateTime(now.year, now.month)
        : (_tryParseMonthKey(anchor) ?? DateTime(now.year, now.month));
    final shifted = DateTime(base.year, base.month + direction);
    await prefs.setString('month_widget_anchor', _monthKey(shifted));
    await _refreshMonthCalendar();
    return DateTime(shifted.year, shifted.month, 1);
  }

  /// Clears the persisted anchor so the widget shows the current month.
  Future<void> resetMonthWidgetAnchor() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('month_widget_anchor');
    await _refreshMonthCalendar();
  }
}
