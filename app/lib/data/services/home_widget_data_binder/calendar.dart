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
      final anchor = prefs.getString('month_widget_anchor');
      final now = DateTime.now();
      final month = (anchor == null || anchor.isEmpty)
          ? DateTime(now.year, now.month)
          : (_tryParseMonthKey(anchor) ?? DateTime(now.year, now.month));
      final monthStart = DateTime(month.year, month.month, 1);
      final nextMonthStart = DateTime(month.year, month.month + 1, 1);
      final repo = ref.read(occurrenceRepositoryProvider);
      final occs = await repo.watchWindow(monthStart, nextMonthStart).first;
      final monthPrefix = _monthKey(month);
      final eventDays = <int>{};
      for (final o in occs) {
        final key = o.dayKey;
        if (!key.startsWith(monthPrefix)) continue;
        final parts = key.split('-');
        if (parts.length != 3) continue;
        final day = int.tryParse(parts[2]);
        if (day != null) eventDays.add(day);
      }
      final sortedDays = eventDays.toList()..sort();
      final isCurrentMonth = month.year == now.year && month.month == now.month;
      String body;
      if (isCurrentMonth) {
        final todayKey =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
        final titles = occs
            .where((o) => o.dayKey == todayKey)
            .take(5)
            .map((o) => o.title ?? '')
            .where((t) => t.isNotEmpty)
            .toList();
        body = titles.isEmpty ? 'No events today.' : titles.join('\n');
      } else {
        body = '${sortedDays.length} events';
      }
      final todayKey =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      await _svc.update(
        keyPrefix: 'month_calendar',
        provider: 'MonthCalendarWidgetProvider',
        title: _monthTitle(month),
        body: body,
        extra: {
          'year': month.year.toString(),
          'month': month.month.toString(),
          'first_day': firstDay.toString(),
          'event_days': sortedDays.join(','),
          'today_key': todayKey,
          'month_key': _monthKey(month),
          'theme': theme,
        },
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
