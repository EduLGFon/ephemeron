part of '../headless_widget_push.dart';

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

/// Rebuilds the occurrence window headless (pure Dart + drift, no channels)
/// so background agenda widgets read fresh data instead of a stale cache.
Future<void> rebuildOccurrenceWindowHeadless(AppDatabase db) async {
  try {
    final now = DateTime.now().toUtc();
    await OccurrenceRepository(db).rebuildWindow(
      windowStartUtc: now.subtract(const Duration(days: 1)),
      windowEndUtc: now.add(const Duration(days: 8)),
    );
  } catch (_) {}
}

/// Pushes the month calendar widget payload headless (pure Dart + drift).
Future<void> pushMonthCalendarWidget(AppDatabase db) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final theme = prefs.getString('month_widget_theme') ?? 'light';
    final themeObj = WidgetSurfaceTheme.parse(theme);
    final anchor = prefs.getString('month_widget_anchor');
    final now = DateTime.now();
    DateTime month = DateTime(now.year, now.month);
    if (anchor != null && anchor.isNotEmpty) {
      final parsed = _tryParseMonthKey(anchor);
      if (parsed != null) month = DateTime(parsed.year, parsed.month);
    }
    final monthKey = _monthKey(month);
    final firstDay = prefs.getInt('calendar.weekStart') ?? DateTime.sunday;
    final gridStart = weekStartFor(
      DateTime(month.year, month.month, 1),
      weekStartDay: firstDay,
    );
    final gridStartKey = dateKey(gridStart);
    final lastDay = DateTime(
      gridStart.year,
      gridStart.month,
      gridStart.day + 41,
    );
    final gridEndKey = dateKey(lastDay);

    final rows = await db.select(db.occurrenceCache).get();
    // filter grid rows
    final gridRows = rows.where((o) {
      final key = o.dayKey;
      // within grid range by date string? compare day keys lexical works for yyyy-MM-dd
      return key.compareTo(gridStartKey) >= 0 && key.compareTo(gridEndKey) <= 0;
    }).toList();

    final habitRepo = HabitRepository(db);
    final habits = await habitRepo
        .watchCalendarEntries(gridStartKey, gridEndKey)
        .first;

    final time24h = prefs.getBool('settings.time24h') ?? true;
    final palette = await WidgetPalette.load(themeObj);

    String fmtTime(DateTime dt) {
      if (time24h) {
        return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      }
      final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final m = dt.minute.toString().padLeft(2, '0');
      final ampm = dt.hour < 12 ? 'AM' : 'PM';
      return '$h:$m $ampm';
    }

    final eventsByDay = <String, List<Map<String, dynamic>>>{};
    for (final o in gridRows) {
      final key = o.dayKey;
      final start = DateTime.fromMillisecondsSinceEpoch(o.startUtc);
      final durationMs = o.endUtc - o.startUtc;
      final allDay = durationMs >= const Duration(hours: 23).inMilliseconds;
      final title = (o.title ?? '').trim();
      final color = headlessEventColorHex(o.colorId, palette);
      final time = allDay ? 'All day' : fmtTime(start.toLocal());
      eventsByDay.putIfAbsent(key, () => <Map<String, dynamic>>[]).add({
        'title': title.isEmpty ? 'Untitled' : title,
        'color': color,
        'time': time,
        'allDay': allDay,
        '_startUtc': o.startUtc,
      });
    }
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

    final daysMap = <String, Map<String, dynamic>>{};
    final eventDays = <int>{};
    for (var i = 0; i < 42; i++) {
      final day = DateTime(gridStart.year, gridStart.month, gridStart.day + i);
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
      if (key.startsWith(monthKey)) {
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

    // selected key: read previous from HomeWidget prefs? Contract: read previous selection from HomeWidget.getWidgetData.
    String? prevSelected;
    try {
      prevSelected = await HomeWidget.getWidgetData<String>(
        'month_calendar_selected_key',
      );
    } catch (_) {}
    final shownMonthKey = monthKey;
    String selectedKey;
    if (prevSelected != null && prevSelected.startsWith('$shownMonthKey-')) {
      selectedKey = prevSelected;
    } else if (todayKey.startsWith('$shownMonthKey-')) {
      selectedKey = todayKey;
    } else {
      selectedKey = dateKey(DateTime(month.year, month.month, 1));
    }

    final paletteExtra = await headlessWidgetPaletteExtra(themeObj);

    final extra = <String, String>{
      'year': month.year.toString(),
      'month': month.month.toString(),
      'first_day': firstDay.toString(),
      'event_days': sortedDays.join(','),
      'today_key': todayKey,
      'month_key': monthKey,
      'theme': theme,
      'days': jsonEncode(daysMap),
      'selected_key': selectedKey,
    };
    extra.addAll(paletteExtra);

    await _push(
      'month_calendar',
      'MonthCalendarWidgetProvider',
      _monthTitle(month),
      body,
      extra: extra,
    );
  } catch (_) {}
}
