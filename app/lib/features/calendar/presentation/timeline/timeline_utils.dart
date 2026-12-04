// Shared day math, occurrence filters, event colors, and per-day placements.
// Used by the timeline view, event blocks, and interaction handling.
import 'package:material_ui/material_ui.dart';

import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../domain/habits/habit_calendar_entry.dart';
import '../../application/calendar_state.dart';
import '../google_calendar_colors.dart';
import 'timeline_layout.dart';

/// Day columns rendered around the visible range for swipes.
const int timelineBufferDays = calendarDayBufferDays;

int timelineStripCount(int dayCount) => dayCount + timelineBufferDays * 2;

DateTime timelineStripAnchor(DateTime anchor) =>
    timelineDayStart(anchor, -timelineBufferDays);

DateTime timelineDayStart(DateTime anchor, int index) {
  return DateTime(
    anchor.year,
    anchor.month,
    anchor.day,
  ).add(Duration(days: index));
}

DateTime timelineDayStartForKey(
  DateTime anchor,
  int dayCount,
  String dayKeyValue,
) {
  for (var i = 0; i < dayCount; i++) {
    final d = timelineDayStart(anchor, i);
    if (dateKey(d) == dayKeyValue) return d;
  }
  return timelineDayStart(anchor, 0);
}

int timelineDayIndex(DateTime anchor, int dayCount, String dayKeyValue) {
  for (var i = 0; i < dayCount; i++) {
    if (dateKey(timelineDayStart(anchor, i)) == dayKeyValue) return i;
  }
  return 0;
}

double timelineMinutesOf(DateTime t, DateTime midnight) =>
    t.difference(midnight).inSeconds / 60.0;

bool timelineIsVisibleDay(DateTime anchor, int dayCount, String dayKeyValue) {
  for (var i = 0; i < dayCount; i++) {
    if (dateKey(timelineDayStart(anchor, i)) == dayKeyValue) return true;
  }
  return false;
}

bool timelineIsAllDay(OccurrenceCacheData o) =>
    isAllDayOccurrence(o.startUtc, o.endUtc);

/// True when the occurrence has fully ended (attended/past).
/// Synchronous on cached timestamps so styling works with no attendee data.
bool timelineIsPast(OccurrenceCacheData o, {int? nowMs}) {
  final now = nowMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
  return o.endUtc < now;
}

/// Pure selection-bounds helper for empty-grid long-press. Anchor and pointer
/// are slot positions (day index + minutes); the pointer slot is inclusive and
/// the returned end is exclusive. A zero/negative span becomes 30 minutes.
({int startDay, int startMin, int endDay, int endMin}) timelineSelectionBounds({
  required int anchorDay,
  required int anchorMin,
  required int pointerDay,
  required int pointerMin,
  required int stripCount,
}) {
  final aDay = anchorDay.clamp(0, stripCount - 1);
  final aMin = (anchorMin ~/ 30) * 30;
  final pDay = pointerDay.clamp(0, stripCount - 1);
  final pMin = (pointerMin ~/ 30) * 30;
  var aTotal = aDay * 1440 + aMin;
  var pTotal = pDay * 1440 + pMin;
  int startTotal;
  int endTotal;
  if (pTotal < aTotal) {
    startTotal = pTotal;
    endTotal = aTotal + 30;
  } else {
    startTotal = aTotal;
    endTotal = pTotal + 30;
  }
  final maxTotal = stripCount * 1440;
  if (endTotal > maxTotal) endTotal = maxTotal;
  if (endTotal - startTotal < 30) {
    endTotal = (startTotal + 30).clamp(0, maxTotal);
  }
  final startDay = (startTotal ~/ 1440).clamp(0, stripCount - 1);
  final startM = startTotal % 1440;
  final endDay = ((endTotal - 1) ~/ 1440).clamp(0, stripCount - 1);
  final endM = endTotal % 1440;
  return (
    startDay: startDay,
    startMin: startM,
    endDay: endDay,
    endMin: endM == 0 ? 1440 : endM,
  );
}

/// Pure per-day segmentation for the empty-grid selection overlay.
List<({int day, int startMin, int endMin})> timelineSelectionSegments({
  required int startDay,
  required int startMin,
  required int endDay,
  required int endMin,
}) {
  final out = <({int day, int startMin, int endMin})>[];
  for (var d = startDay; d <= endDay; d++) {
    final s = d == startDay ? startMin : 0;
    final e = d == endDay ? endMin : 1440;
    out.add((day: d, startMin: s, endMin: e <= s ? s + 30 : e));
  }
  return out;
}

Color timelineEventColor(BuildContext context, String? colorId) {
  if (colorId != null && colorId.isNotEmpty) {
    final parsed = googleCalendarColors[colorId] ?? tryParseCssHex(colorId);
    if (parsed != null) return parsed;
  }
  return Theme.of(context).colorScheme.primary;
}

/// Height used for a timed habit block in the hourly grid.
const double timelineHabitBlockMinutes = 30;

/// Half-line offset that centres an hour label on its hour line. The grid is
/// inset by this amount in the view so the 00:00 label clears the all-day
/// strip while every label stays exactly one hour apart.
const double timelineHourLabelCenterOffset = 7;

/// Top offset for an hour label in the gutter. Every hour uses the same
/// offset, preserving the hour spacing drag, zoom and layout math relies on.
double timelineHourLabelTop(int hour, double hourHeight) =>
    hour * hourHeight - timelineHourLabelCenterOffset;

/// Distinct layout key for a habit entry. Event ids come from occurrence row
/// ids, so the prefix keeps habit and event placements from colliding.
String timelineHabitItemId(HabitCalendarEntry entry) =>
    'habit:${entry.habitId}@${entry.dayKey}';

/// Normalized [0, 1] horizontal rects for one day column, keyed by
/// occurrence row id (not event id, so recurring instances stay distinct)
/// and by [timelineHabitItemId] for timed habit entries. Events and habits
/// share one lane layout so overlaps split the same width.
Map<String, TimelinePlacement> timelinePlacementsFor({
  required DateTime anchor,
  required int dayCount,
  required List<OccurrenceCacheData> timed,
  List<HabitCalendarEntry> timedHabits = const [],
}) {
  final out = <String, TimelinePlacement>{};
  final byDay = <String, List<OccurrenceCacheData>>{};
  for (final o in timed) {
    byDay.putIfAbsent(o.dayKey, () => []).add(o);
  }
  final habitsByDay = <String, List<HabitCalendarEntry>>{};
  for (final h in timedHabits) {
    if (h.timeMinutes == null) continue;
    habitsByDay.putIfAbsent(h.dayKey, () => []).add(h);
  }
  final days = {...byDay.keys, ...habitsByDay.keys};
  for (final dayKeyValue in days) {
    final midnight = timelineDayStartForKey(anchor, dayCount, dayKeyValue);
    final items = <TimelineItem>[];
    for (final o in byDay[dayKeyValue] ?? const <OccurrenceCacheData>[]) {
      final s = DateTime.fromMillisecondsSinceEpoch(o.startUtc);
      final e = DateTime.fromMillisecondsSinceEpoch(o.endUtc);
      var sMin = timelineMinutesOf(s, midnight).clamp(0.0, 1440.0);
      var eMin = timelineMinutesOf(e, midnight).clamp(0.0, 1440.0);
      if (eMin <= sMin) {
        // Spans midnight or zero-length: show at least 30min, clamp to day.
        eMin = (sMin + 30).clamp(0.0, 1440.0);
        if (eMin <= sMin) eMin = 1440.0;
      }
      items.add(TimelineItem(id: o.id, startMin: sMin, endMin: eMin));
    }
    for (final h in habitsByDay[dayKeyValue] ?? const <HabitCalendarEntry>[]) {
      final sMin = (h.timeMinutes ?? 0).clamp(0, 1440).toDouble();
      final eMin = (sMin + timelineHabitBlockMinutes).clamp(0.0, 1440.0);
      items.add(
        TimelineItem(
          id: timelineHabitItemId(h),
          startMin: sMin,
          endMin: eMin,
          canContain: false,
        ),
      );
    }
    out.addAll(layoutDayEvents(items));
  }
  return out;
}

/// Computes how many title lines fit in [contentHeight] given the actual text
/// [style] and [textScaler], optionally reserving a source-label line.
///
/// Callers pass the post-padding content height (for example
/// `LayoutBuilder`'s `constraints.maxHeight` inside a padded `Container`).
/// [sourceLabelHeightFactor] must match the rendered label's height factor so
/// the reservation does not underestimate its line box.
/// Returns at least 1 so a short block still shows a single (ellipsized) line;
/// non-finite or invalid measurements safely fall back to 1.
/// Pure and deterministic so it can be unit-tested without a widget tree.
int timelineTitleMaxLines({
  required double contentHeight,
  required TextStyle style,
  required TextScaler textScaler,
  bool reserveSourceLabel = false,
  double sourceLabelFontSize = 9.0,
  double sourceLabelHeightFactor = 1.45,
}) {
  if (!contentHeight.isFinite || contentHeight <= 0) return 1;
  final rawFontSize = style.fontSize ?? 12.0;
  final heightFactor = style.height ?? 1.2;
  if (!rawFontSize.isFinite || rawFontSize <= 0) return 1;
  final fontSize = textScaler.scale(rawFontSize);
  if (!fontSize.isFinite || fontSize <= 0) return 1;
  if (!heightFactor.isFinite || heightFactor <= 0) return 1;
  final lineHeight = fontSize * heightFactor;
  if (!lineHeight.isFinite || lineHeight <= 0) return 1;

  var usable = contentHeight;
  if (reserveSourceLabel) {
    if (!sourceLabelFontSize.isFinite || sourceLabelFontSize < 0) return 1;
    if (!sourceLabelHeightFactor.isFinite || sourceLabelHeightFactor <= 0) {
      return 1;
    }
    final labelSize = textScaler.scale(sourceLabelFontSize);
    if (!labelSize.isFinite || labelSize < 0) return 1;
    usable -= labelSize * sourceLabelHeightFactor;
  }
  if (!usable.isFinite || usable <= 0) return 1;
  final lines = (usable / lineHeight).floor();
  if (lines < 1) return 1;
  if (lines > 99) return 99;
  return lines;
}

/// Whether a source label fits without stealing the title's last usable line.
///
/// Requires room for at least two title lines after reserving the label, so a
/// label is never shown when it would leave only a single title line.
bool timelineShowSourceLabel({
  required double contentHeight,
  required TextStyle style,
  required TextScaler textScaler,
  double sourceLabelFontSize = 9.0,
  double sourceLabelHeightFactor = 1.45,
}) {
  return timelineTitleMaxLines(
        contentHeight: contentHeight,
        style: style,
        textScaler: textScaler,
        reserveSourceLabel: true,
        sourceLabelFontSize: sourceLabelFontSize,
        sourceLabelHeightFactor: sourceLabelHeightFactor,
      ) >=
      2;
}
