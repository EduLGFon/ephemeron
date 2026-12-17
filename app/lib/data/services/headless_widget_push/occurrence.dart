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
    final anchor = prefs.getString('month_widget_anchor');
    final now = DateTime.now();
    DateTime month = DateTime(now.year, now.month);
    if (anchor != null && anchor.isNotEmpty) {
      final parsed = _tryParseMonthKey(anchor);
      if (parsed != null) month = DateTime(parsed.year, parsed.month);
    }
    final monthKey = _monthKey(month);
    final rows = await db.select(db.occurrenceCache).get();
    final monthRows = rows.where((o) {
      final key = o.dayKey;
      return key.startsWith(monthKey);
    }).toList();
    final eventDays = <int>{};
    for (final o in monthRows) {
      final parts = o.dayKey.split('-');
      if (parts.length == 3) {
        final day = int.tryParse(parts[2]);
        if (day != null) eventDays.add(day);
      }
    }
    final sortedDays = eventDays.toList()..sort();
    final isCurrentMonth = month.year == now.year && month.month == now.month;
    String body;
    if (isCurrentMonth) {
      final todayKey =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final titles = monthRows
          .where((o) => o.dayKey == todayKey)
          .take(5)
          .map((o) => o.title ?? '')
          .where((t) => t.isNotEmpty)
          .toList();
      body = titles.isEmpty ? 'No events today.' : titles.join('\n');
    } else {
      body = '${sortedDays.length} events';
    }
    final firstDay = prefs.getInt('calendar.weekStart') ?? DateTime.sunday;
    final todayKey =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    await _push(
      'month_calendar',
      'MonthCalendarWidgetProvider',
      _monthTitle(month),
      body,
      extra: {
        'year': month.year.toString(),
        'month': month.month.toString(),
        'first_day': firstDay.toString(),
        'event_days': sortedDays.join(','),
        'today_key': todayKey,
        'month_key': monthKey,
        'theme': theme,
      },
    );
  } catch (_) {}
}
