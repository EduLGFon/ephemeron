part of '../../event_editor_sheet.dart';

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

/// Persists changed categories on the event row already queued by the
/// repository save. No second outbox row is enqueued: the sync engine reads
/// the current event row when it pushes the create/update, so this patch
/// rides along with the single row the repository enqueued.
extension on _EventEditorState {
  Future<void> _saveCategories(String eventId) async {
    final names = _categories.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final db = ref.read(appDatabaseProvider);
    final existing = await (db.select(
      db.events,
    )..where((e) => e.id.equals(eventId))).getSingleOrNull();
    if (existing == null) return;
    final current = eventCategoriesOf(existing);
    if (current.length == names.length) {
      var unchanged = true;
      for (var i = 0; i < names.length; i++) {
        if (current[i] != names[i]) {
          unchanged = false;
          break;
        }
      }
      if (unchanged) return;
    }
    final ext = <String, dynamic>{};
    if (existing.extendedPropertiesJson != null) {
      try {
        final decoded = jsonDecode(existing.extendedPropertiesJson!);
        if (decoded is Map) {
          ext.addAll(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        // Corrupt raw JSON is replaced by the new value, not surfaced.
      }
    }
    final ms = ext['ms'] is Map
        ? Map<String, dynamic>.from(ext['ms'] as Map)
        : <String, dynamic>{};
    if (names.isEmpty) {
      ms.remove('categories');
    } else {
      ms['categories'] = names;
    }
    if (ms.isEmpty) {
      ext.remove('ms');
    } else {
      ext['ms'] = ms;
    }
    await (db.update(db.events)..where((e) => e.id.equals(eventId))).write(
      EventsCompanion(extendedPropertiesJson: Value(jsonEncode(ext))),
    );
  }
}
