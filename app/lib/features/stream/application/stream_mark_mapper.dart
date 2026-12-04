// Pure mapping from calendar occurrence rows to Stream day marks.
//
// Units: occurrence timestamps are stored as UTC epoch milliseconds
// (startUtc/endUtc). StreamDayMark.startMs/endMs are epoch milliseconds in
// LOCAL time. All-day rows use their dayKey (a local date string) rather
// than startUtc.toLocal(), because the row is stored at UTC midnight.
import '../../../core/design/calendar_palette.dart';
import 'stream_day_mark.dart';

class OccurrenceRow {
  const OccurrenceRow({
    required this.id,
    required this.eventId,
    required this.sourceType,
    required this.startUtc,
    required this.endUtc,
    required this.dayKey,
    this.title,
    this.colorId,
  });

  final String id;
  final String eventId;
  final String sourceType;
  final int startUtc;
  final int endUtc;
  final String dayKey;
  final String? title;
  final String? colorId;
}

class StreamDayMarkMappingResult {
  const StreamDayMarkMappingResult({
    required this.marks,
    required this.skipped,
  });

  final List<StreamDayMark> marks;
  final int skipped;
}

const int _minVisibleDurationMs = 15 * 60 * 1000;

StreamDayMarkMappingResult mapOccurrencesToMarks(List<OccurrenceRow> rows) {
  final marks = <StreamDayMark>[];
  var skipped = 0;
  for (final row in rows) {
    if (!_valid(row)) {
      skipped++;
      continue;
    }
    final mark = _mapRow(row);
    if (mark == null) {
      skipped++;
      continue;
    }
    marks.add(mark);
  }
  marks.sort((a, b) => a.startMs.compareTo(b.startMs));
  return StreamDayMarkMappingResult(marks: marks, skipped: skipped);
}

bool _valid(OccurrenceRow row) {
  if (row.id.isEmpty || row.eventId.isEmpty || row.dayKey.isEmpty) return false;
  if (row.sourceType != 'event' && row.sourceType != 'task') return false;
  if (row.startUtc < 0) return false;
  return true;
}

StreamDayMark? _mapRow(OccurrenceRow row) {
  final allDay =
      (row.endUtc - row.startUtc) >= const Duration(hours: 23).inMilliseconds;
  return allDay ? _mapAllDayRow(row) : _mapTimedRow(row);
}

StreamDayMarkKind _kindOf(OccurrenceRow row) =>
    row.sourceType == 'task' ? StreamDayMarkKind.task : StreamDayMarkKind.event;

/// All-day rows use dayKey instead of the UTC instant, which can land on the
/// previous local day. A malformed key makes the row unmappable.
StreamDayMark? _mapAllDayRow(OccurrenceRow row) {
  final parts = row.dayKey.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  final spanMs = row.endUtc - row.startUtc;
  final days = spanMs <= 0
      ? 1
      : (spanMs / Duration(days: 1).inMilliseconds).ceil();
  final start = DateTime(y, m, d);
  final end = DateTime(y, m, d + days);
  return StreamDayMark(
    id: row.id,
    kind: _kindOf(row),
    startMs: start.millisecondsSinceEpoch,
    endMs: end.millisecondsSinceEpoch,
    title: row.title ?? '',
    colorArgb: _colorArgb(row.colorId),
    sourceTaskOrEventId: row.eventId,
    isAllDay: true,
  );
}

StreamDayMark _mapTimedRow(OccurrenceRow row) {
  final startLocal = DateTime.fromMillisecondsSinceEpoch(
    row.startUtc,
    isUtc: true,
  ).toLocal();
  final endLocal = DateTime.fromMillisecondsSinceEpoch(
    row.endUtc,
    isUtc: true,
  ).toLocal();
  var startMs = startLocal.millisecondsSinceEpoch;
  var endMs = endLocal.millisecondsSinceEpoch;
  if (endMs <= startMs || endMs - startMs < _minVisibleDurationMs) {
    endMs = startMs + _minVisibleDurationMs;
  }
  return StreamDayMark(
    id: row.id,
    kind: _kindOf(row),
    startMs: startMs,
    endMs: endMs,
    title: row.title ?? '',
    colorArgb: _colorArgb(row.colorId),
    sourceTaskOrEventId: row.eventId,
    isAllDay: false,
  );
}

int _colorArgb(String? colorId) =>
    googleCalendarColorArgb(colorId) ?? 0xFF1976D2;
