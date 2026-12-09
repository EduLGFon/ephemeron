// Shared read helpers for event parity fields (Microsoft categories and
// reminder offsets). Moved verbatim from the deleted event_editor_sheet so
// the details sheet and tests keep a single import after the FAB rewire.
import 'dart:convert';

import '../../../data/drift/app_database.dart';
import '../../../domain/alarms/reminder.dart';

/// Categories imported from Microsoft are stored in the event's raw extended
/// properties so fields the engine does not model yet round-trip unchanged.
List<String> eventCategoriesOf(Event? event) {
  final raw = event?.extendedPropertiesJson;
  if (raw == null || raw.isEmpty) return const <String>[];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const <String>[];
    final ms = decoded['ms'];
    if (ms is! Map) return const <String>[];
    final value = ms['categories'];
    if (value is! List) return const <String>[];
    return value.whereType<String>().toList(growable: false);
  } catch (_) {
    return const <String>[];
  }
}

/// Reminder offsets shown by the details sheet. The FAB event pane remains
/// the single writer: this only reads the stored JSON column.
List<int> eventReminderOffsets(Event event) =>
    parseReminderOffsets(event.reminders, allDay: event.isAllDay);
