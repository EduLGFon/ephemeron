import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:ephemeron/domain/recurrence/recurrence_rule.dart';
import 'package:ephemeron/domain/tasks/recurring_task.dart';

DateTime utc(int y, int m, int d, [int h = 9, int min = 0]) =>
    DateTime.utc(y, m, d, h, min);

void main() {
  setUpAll(() => tzdata.initializeTimeZones());

  test('daily keeps wall clock across DST', () {
    final start = utc(2026, 3, 7, 14);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY;COUNT=4',
      tzId: 'America/New_York',
    );
    expect(out.length, 4);
    for (final o in out) {
      final t = tz.TZDateTime.from(o, tz.getLocation('America/New_York'));
      expect(t.hour, 9);
      expect(t.minute, 0);
    }
  });

  test('monthly 31st skips short months', () {
    final start = utc(2026, 1, 31, 10);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=MONTHLY;COUNT=5',
    );
    expect(out.length, 5);
    expect(out[0].month, 1);
    expect(out[1].month, 3);
    expect(out[2].month, 5);
  });

  test('leap day yearly defaults to Feb 28 on non-leap years', () {
    final start = utc(2024, 2, 29, 8);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=YEARLY;COUNT=3',
    );
    expect(out.length, 3);
    expect(out[0].month, 2);
    expect(out[0].day, 29);
    expect(out[1].month, 2);
    expect(out[1].day, 28);
    expect(out[2].month, 2);
    expect(out[2].day, 28);
  });

  test('UNTIL date form for all-day', () {
    final start = utc(2026, 1, 1);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY;UNTIL=20260105',
      allDay: true,
    );
    expect(out.length, 5);
    expect(out.last.day, 5);
  });

  test('UNTIL UTC Z for timed', () {
    final start = utc(2026, 1, 1, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY;UNTIL=20260103T090000Z',
    );
    expect(out.length, 3);
  });

  test('EXDATE removes occurrence', () {
    final start = utc(2026, 1, 1, 9);
    final ex = utc(2026, 1, 2, 9).millisecondsSinceEpoch;
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY;COUNT=4',
      exdateUtcMs: {ex},
    );
    expect(out.length, 3);
    expect(out.any((d) => d.day == 2), false);
  });

  test('RDATE adds occurrence', () {
    final start = utc(2026, 1, 1, 9);
    final rd = utc(2026, 1, 10, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY;COUNT=3',
      rdatesUtc: [rd],
    );
    expect(out.length, 4);
  });

  test('cap at 1000 for infinite series', () {
    final start = utc(2026, 1, 1, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=DAILY',
      cap: 1000,
    );
    expect(out.length, 1000);
  });

  test('BYDAY ordinals monthly: 2nd Monday', () {
    final start = utc(2026, 1, 1, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=MONTHLY;BYDAY=2MO;COUNT=3',
    );
    for (final o in out) {
      expect(o.weekday, DateTime.monday);
    }
    expect(out[0].day, 12);
  });

  test('BYMONTHDAY -1 last day', () {
    final start = utc(2026, 1, 31, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3',
    );
    expect(out[0].day, 31);
    expect(out[1].day, 28);
    expect(out[2].day, 31);
  });

  test('weekly interval with WKST', () {
    final start = utc(2026, 1, 5, 9);
    final out = expandOccurrences(
      startUtc: start,
      rrule: 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;COUNT=3;WKST=MO',
    );
    expect(out.length, 3);
    expect(out[1].difference(out[0]).inDays, 14);
  });

  test('weekdays preset skips weekends and advances recurring tasks', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 1, 2, 14), // Friday
      rrule: 'FREQ=WEEKDAYS;COUNT=3',
      tzId: 'America/New_York',
    );
    expect(out.map((d) => DateTime.utc(d.year, d.month, d.day)).toList(), [
      DateTime.utc(2026, 1, 2),
      DateTime.utc(2026, 1, 5),
      DateTime.utc(2026, 1, 6),
    ]);
    expect(
      nextTaskDueDate(
        currentDueUtc: DateTime.utc(2026, 1, 2, 14),
        completedAtUtc: DateTime.utc(2026, 1, 2, 15),
        rrule: 'FREQ=WEEKDAYS',
        mode: 'from_due_date',
        tzId: 'America/New_York',
      ),
      DateTime.utc(2026, 1, 5, 14),
    );
  });

  test('weekdays interval counts weekdays rather than calendar days', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 1, 5), // Monday
      rrule: 'FREQ=WEEKDAYS;INTERVAL=3;COUNT=4',
    );
    expect(out, [
      utc(2026, 1, 5),
      utc(2026, 1, 8),
      utc(2026, 1, 13),
      utc(2026, 1, 16),
    ]);
  });

  test('weekdays interval works before reference Monday epoch', () {
    final out = expandOccurrences(
      startUtc: utc(2023, 12, 29), // Friday
      rrule: 'FREQ=WEEKDAYS;INTERVAL=2;COUNT=4',
    );
    expect(out, [
      utc(2023, 12, 29),
      utc(2024, 1, 2),
      utc(2024, 1, 4),
      utc(2024, 1, 8),
    ]);
  });

  test('daily expansion does not duplicate the fall-back day', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 10, 31, 13), // 09:00 EDT
      rrule: 'FREQ=DAILY;COUNT=4',
      tzId: 'America/New_York',
    );
    expect(out, [
      DateTime.utc(2026, 10, 31, 13),
      DateTime.utc(2026, 11, 1, 14),
      DateTime.utc(2026, 11, 2, 14),
      DateTime.utc(2026, 11, 3, 14),
    ]);
  });

  test('weekly interval uses calendar weeks across DST', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 3, 2, 14), // Monday 09:00 EST
      rrule: 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;COUNT=3',
      tzId: 'America/New_York',
    );
    expect(out, [
      DateTime.utc(2026, 3, 2, 14),
      DateTime.utc(2026, 3, 16, 13),
      DateTime.utc(2026, 3, 30, 13),
    ]);
  });

  test('daily and weekly month/weekday limits are respected', () {
    final inFeb = expandOccurrences(
      startUtc: utc(2026, 1, 30),
      rrule: 'FREQ=DAILY;BYMONTH=2;COUNT=3',
    );
    expect(inFeb.map((d) => d.month), [2, 2, 2]);

    final mondays = expandOccurrences(
      startUtc: utc(2026, 1, 5),
      rrule: 'FREQ=DAILY;BYDAY=MO;COUNT=3',
    );
    expect(mondays, [utc(2026, 1, 5), utc(2026, 1, 12), utc(2026, 1, 19)]);
  });

  test('monthly BYMONTHDAY and BYDAY union rather than shadowing', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 1, 1),
      rrule: 'FREQ=MONTHLY;BYMONTHDAY=15;BYDAY=MO;COUNT=4',
    );
    expect(out, [
      utc(2026, 1, 5),
      utc(2026, 1, 12),
      utc(2026, 1, 15),
      utc(2026, 1, 19),
    ]);
  });

  test('BYSETPOS selects last weekday per month and ignores out-of-range', () {
    final out = expandOccurrences(
      startUtc: utc(2026, 1, 1),
      rrule: 'FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=3',
    );
    expect(out, [utc(2026, 1, 30), utc(2026, 2, 27), utc(2026, 3, 31)]);
    final outOfRange = expandOccurrences(
      startUtc: utc(2026, 1, 1),
      rrule: 'FREQ=MONTHLY;BYDAY=MO;BYSETPOS=10,-10;COUNT=1',
    );
    expect(outOfRange, isEmpty);
  });

  test('BYSETPOS first and last weekday of week across DST', () {
    final out = expandOccurrences(
      startUtc: DateTime.utc(2026, 3, 2, 14),
      rrule: 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=1,-1;COUNT=4',
      tzId: 'America/New_York',
    );
    expect(out, [
      DateTime.utc(2026, 3, 2, 14),
      DateTime.utc(2026, 3, 6, 14),
      DateTime.utc(2026, 3, 9, 13),
      DateTime.utc(2026, 3, 13, 13),
    ]);
  });

  test('toRfcRrule converts WEEKDAYS for provider sync', () {
    expect(
      toRfcRrule('RRULE:FREQ=WEEKDAYS;COUNT=3'),
      'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=3',
    );
    expect(
      toRfcRrule('FREQ=WEEKDAYS;BYDAY=MO;INTERVAL=2'),
      'FREQ=WEEKLY;BYDAY=MO;INTERVAL=2',
    );
    expect(toRfcRrule('FREQ=DAILY'), 'FREQ=DAILY');
  });

  test('lowercase BYDAY and malformed numeric lists degrade safely', () {
    final tuesdays = expandOccurrences(
      startUtc: utc(2026, 1, 5),
      rrule: 'FREQ=WEEKLY;BYDAY=tu;COUNT=2',
    );
    expect(tuesdays, [utc(2026, 1, 6), utc(2026, 1, 13)]);
    expect(
      expandOccurrences(
        startUtc: utc(2026, 1, 1),
        rrule:
            'FREQ=MONTHLY;BYMONTHDAY=abc,15;BYMONTH=bad,1;BYSETPOS=bad;COUNT=1',
      ),
      [utc(2026, 1, 15)],
    );
  });
}
