// Date/time helpers. Timed items: UTC epoch ms + IANA zone id.
// All-day items: 'YYYY-MM-DD' local date strings (never timestamps).

String dateKey(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-'
    '${local.month.toString().padLeft(2, '0')}-'
    '${local.day.toString().padLeft(2, '0')}';

int epochMs(DateTime utc) => utc.toUtc().millisecondsSinceEpoch;

int nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

/// Adds calendar days to a local DateTime without assuming a day is 24 hours.
DateTime addCalendarDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

/// Whole calendar days from [from]'s date to [to]'s date (DST independent).
int calendarDaysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

const int msPerMinute = 60000;
const int msPerHour = 3600000;
const int msPerDay = 86400000;

/// Minimum span of a materialized all-day occurrence. All-day dates are
/// date-only but cached as UTC midnight to one millisecond before the next
/// midnight, so their span is just under 24h. Shared by Today and Calendar so
/// both classify the same rows as date-level instead of timed.
bool isAllDayOccurrence(int startUtc, int endUtc) =>
    endUtc - startUtc >= const Duration(hours: 23).inMilliseconds;
