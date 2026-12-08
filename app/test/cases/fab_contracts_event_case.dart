import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fab_contracts_support.dart';

const _occurrence = 1772528400000; // 2026-03-03 09:00 UTC.

Future<String> _series(AppDatabase db) async {
  await insertContractCalendar(db, 'cal');
  final repo = EventRepository(db, OccurrenceRepository(db));
  return repo.createEvent(
    calendarId: 'cal',
    title: 'Series',
    startUtc: DateTime.utc(2026, 3, 2, 9),
    endUtc: DateTime.utc(2026, 3, 2, 9, 30),
    tzId: 'UTC',
    rrule: 'FREQ=DAILY;COUNT=5',
  );
}

Future<Event> _row(AppDatabase db, String id) async {
  return (db.select(db.events)..where((e) => e.id.equals(id))).getSingle();
}

List<String> _categories(Event event) {
  final raw = event.extendedPropertiesJson;
  if (raw == null) return const <String>[];
  final ms = (jsonDecode(raw) as Map)['ms'];
  final values = ms is Map ? ms['categories'] : null;
  return values is List
      ? values.whereType<String>().toList()
      : const <String>[];
}

void main() {
  test('single scope through submit edits one occurrence', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: _occurrence,
        scope: EditScope.single,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Special');

    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    expect(rows, hasLength(2));
    final exception = rows.firstWhere((e) => e.recurringMasterId == master);
    expect(exception.title, 'Special');
    expect((await _row(h.db, master)).title, 'Series');
  });

  test('occurrence edit defaults to single scope', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: _occurrence,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Only one');

    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    expect(rows, hasLength(2));
    expect(
      rows.firstWhere((e) => e.recurringMasterId == master).title,
      'Only one',
    );
  });

  test('series edit defaults to all scope', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Whole series');

    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    expect(rows, hasLength(1));
    expect(rows.single.title, 'Whole series');
  });

  test('following scope through submit splits the series', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: _occurrence,
        scope: EditScope.following,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Later');

    expect(await h.ctrl.submit(), isTrue);
    final rows = (await h.db.select(h.db.events).get()).where(
      (e) => e.deletedAt == null,
    );
    expect(rows, hasLength(2));
    final split = rows.firstWhere((e) => e.id != master);
    expect(split.title, 'Later');
    expect(split.rrule, isNotNull);
    expect((await _row(h.db, master)).title, 'Series');
  });

  test(
    'all scope on an exception edits the series and keeps its rrule',
    () async {
      final h = newFabContractHarness();
      final master = await _series(h.db);
      final repo = EventRepository(h.db, OccurrenceRepository(h.db));
      final exceptionId = await repo.editOccurrence(
        master,
        DateTime.fromMillisecondsSinceEpoch(_occurrence, isUtc: true),
        scope: EditScope.single,
        title: 'Special',
      );
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          entityId: exceptionId,
          occurrenceStartMs: _occurrence,
          scope: EditScope.all,
          mode: QuickCreateMode.edit,
        ),
      );
      h.ctrl.setPlainTitle('Renamed series');

      expect(await h.ctrl.submit(), isTrue);
      expect((await _row(h.db, master)).title, 'Renamed series');
      expect((await _row(h.db, master)).rrule, 'FREQ=DAILY;COUNT=5');
      expect((await _row(h.db, exceptionId)).title, 'Special');
    },
  );

  test(
    'single scope writes side effects to the exception, not the series',
    () async {
      final h = newFabContractHarness();
      final master = await _series(h.db);
      final repo = EventRepository(h.db, OccurrenceRepository(h.db));
      await repo.setAttendees(master, const ['master@example.com']);
      await (h.db.update(h.db.events)..where((e) => e.id.equals(master))).write(
        EventsCompanion(
          extendedPropertiesJson: Value(
            jsonEncode({
              'ms': {
                'categories': ['Original'],
              },
            }),
          ),
        ),
      );
      final exceptionId = await repo.editOccurrence(
        master,
        DateTime.fromMillisecondsSinceEpoch(_occurrence, isUtc: true),
        scope: EditScope.single,
        title: 'Special',
      );
      await (h.db.update(h.db.events)..where((e) => e.id.equals(exceptionId)))
          .write(const EventsCompanion(rrule: Value('SENTINEL')));

      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          entityId: exceptionId,
          occurrenceStartMs: _occurrence,
          mode: QuickCreateMode.edit,
        ),
      );
      h.ctrl.setPlainTitle('Occurrence only');
      h.ctrl.updateDraft(
        (d) => (d as EventDraft).copyWith(
          guests: const ['other@example.com'],
          categories: const ['Changed'],
        ),
      );

      expect(await h.ctrl.submit(), isTrue);
      expect((await _row(h.db, exceptionId)).rrule, 'SENTINEL');
      expect((await repo.attendeesOf(master)).map((a) => a.email), [
        'master@example.com',
      ]);
      expect(_categories(await _row(h.db, master)), ['Original']);
      expect((await repo.attendeesOf(exceptionId)).map((a) => a.email), [
        'other@example.com',
      ]);
      expect(_categories(await _row(h.db, exceptionId)), ['Changed']);
    },
  );

  test('categories round-trip through create and update', () async {
    final h = newFabContractHarness();
    await insertContractCalendar(h.db, 'cal');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        containerId: 'cal',
        initialTitle: 'Categorized',
        initialDate: DateTime(2026, 3, 5),
        initialStart: DateTime(2026, 3, 5, 10),
        initialEnd: DateTime(2026, 3, 5, 11),
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(categories: const ['Work', 'Urgent']),
    );
    expect(await h.ctrl.submit(), isTrue);
    final created = (await h.db.select(h.db.events).get()).single;
    expect(_categories(created), ['Work', 'Urgent']);

    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: created.id,
        mode: QuickCreateMode.edit,
      ),
    );
    expect(
      (h.container.read(quickAddControllerProvider).draft as EventDraft)
          .categories,
      ['Work', 'Urgent'],
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(categories: const ['Home']),
    );
    expect(await h.ctrl.submit(), isTrue);
    expect(_categories(await _row(h.db, created.id)), ['Home']);
  });

  test(
    'linked description note keeps full text with capped event notes',
    () async {
      final h = newFabContractHarness();
      await insertContractCalendar(h.db, 'cal');
      final long = 'a' * 9000;
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          containerId: 'cal',
          initialTitle: 'Long description',
          initialDate: DateTime(2026, 3, 5),
          initialStart: DateTime(2026, 3, 5, 10),
          initialEnd: DateTime(2026, 3, 5, 11),
          initialText: long,
        ),
      );
      expect(await h.ctrl.submit(), isTrue);
      var event = (await h.db.select(h.db.events).get()).single;
      expect(event.notes, NoteRepository.cappedEventNotes(long));
      var notes = await h.db.select(h.db.notes).get();
      expect(notes, hasLength(1));
      expect(notes.single.body, long);
      expect(notes.single.linkedEventId, event.id);
      expect(event.notesOverflowNoteId, notes.single.id);

      final longer = 'b' * 9000;
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          entityId: event.id,
          mode: QuickCreateMode.edit,
        ),
      );
      h.ctrl.updateDraft(
        (d) => (d as EventDraft).copyWith(description: longer),
      );
      expect(await h.ctrl.submit(), isTrue);
      event = await _row(h.db, event.id);
      notes = await h.db.select(h.db.notes).get();
      expect(notes, hasLength(1));
      expect(notes.single.body, longer);
      expect(event.notes, NoteRepository.cappedEventNotes(longer));
    },
  );

  test('whitespace-only description does not create a note', () async {
    final h = newFabContractHarness();
    await insertContractCalendar(h.db, 'cal');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        containerId: 'cal',
        initialTitle: 'No description',
        initialDate: DateTime(2026, 3, 5),
        initialStart: DateTime(2026, 3, 5, 10),
        initialEnd: DateTime(2026, 3, 5, 11),
        initialText: '   \n  ',
      ),
    );

    expect(await h.ctrl.submit(), isTrue);
    final event = (await h.db.select(h.db.events).get()).single;
    expect(event.notes, isNull);
    expect(event.notesOverflowNoteId, isNull);
    expect(await h.db.select(h.db.notes).get(), isEmpty);
  });

  test('all-scope date edit resets earlier exceptions', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final exceptionId = await repo.editOccurrence(
      master,
      DateTime.fromMillisecondsSinceEpoch(_occurrence, isUtc: true),
      scope: EditScope.single,
      title: 'Special',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) =>
          (d as EventDraft).copyWith(date: d.date.add(const Duration(days: 7))),
    );

    expect(await h.ctrl.submit(), isTrue);
    expect((await _row(h.db, exceptionId)).deletedAt, isNotNull);
  });

  test('read-only event surfaces a typed visible error', () async {
    final h = newFabContractHarness();
    await insertContractCalendar(h.db, 'cal');
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final id = await repo.createEvent(
      calendarId: 'cal',
      title: 'Locked',
      startUtc: DateTime.utc(2026, 3, 4, 9),
      endUtc: DateTime.utc(2026, 3, 4, 10),
      tzId: 'UTC',
    );
    await (h.db.update(h.db.calendars)..where((c) => c.id.equals('cal'))).write(
      const CalendarsCompanion(readOnly: Value(true)),
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Changed');

    expect(await h.ctrl.submit(), isFalse);
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'read_only');
    expect(state.busy, isFalse);
    expect((await _row(h.db, id)).title, 'Locked');
  });

  test('single scope writes description, categories and guests to the exception only', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final notesRepo = NoteRepository(h.db, attachmentDir: null);
    final noteId = await notesRepo.ensureDescriptionNote(
      master,
      'Original description',
    );
    await repo.setAttendees(master, const ['master@example.com']);
    await (h.db.update(h.db.events)..where((e) => e.id.equals(master))).write(
      EventsCompanion(
        extendedPropertiesJson: Value(
          jsonEncode({
            'ms': {
              'categories': ['Original'],
            },
          }),
        ),
      ),
    );

    const description = 'Single description';
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: _occurrence,
        scope: EditScope.single,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(
        description: description,
        categories: const ['Single'],
        guests: const ['single@example.com'],
      ),
    );

    expect(await h.ctrl.submit(), isTrue);
    final exception = (await h.db.select(h.db.events).get()).firstWhere(
      (e) => e.recurringMasterId == master,
    );
    expect(exception.notes, NoteRepository.cappedEventNotes(description));
    expect(_categories(exception), ['Single']);
    expect((await repo.attendeesOf(exception.id)).map((a) => a.email), [
      'single@example.com',
    ]);
    final exceptionNote = await notesRepo.getNote(
      exception.notesOverflowNoteId!,
    );
    expect(exceptionNote!.body, description);
    expect(exceptionNote.linkedEventId, exception.id);

    final series = await _row(h.db, master);
    expect(series.notes, isNull);
    expect(series.notesOverflowNoteId, noteId);
    expect((await notesRepo.getNote(noteId!))!.body, 'Original description');
    expect(_categories(series), ['Original']);
    expect((await repo.attendeesOf(master)).map((a) => a.email), [
      'master@example.com',
    ]);
  });

  test('following scope writes side effects to the split branch', () async {
    final h = newFabContractHarness();
    final master = await _series(h.db);
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final notesRepo = NoteRepository(h.db, attachmentDir: null);
    final noteId = await notesRepo.ensureDescriptionNote(
      master,
      'Original description',
    );
    await repo.setAttendees(master, const ['master@example.com']);
    await (h.db.update(h.db.events)..where((e) => e.id.equals(master))).write(
      EventsCompanion(
        extendedPropertiesJson: Value(
          jsonEncode({
            'ms': {
              'categories': ['Original'],
            },
          }),
        ),
      ),
    );

    const description = 'Later description';
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: _occurrence,
        scope: EditScope.following,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(
        description: description,
        categories: const ['Following'],
        guests: const ['following@example.com'],
      ),
    );

    expect(await h.ctrl.submit(), isTrue);
    final split = (await h.db.select(h.db.events).get()).firstWhere(
      (e) =>
          e.deletedAt == null && e.recurringMasterId == null && e.id != master,
    );
    expect(split.rrule, isNotNull);
    expect(split.notes, NoteRepository.cappedEventNotes(description));
    expect(_categories(split), ['Following']);
    expect((await repo.attendeesOf(split.id)).map((a) => a.email), [
      'following@example.com',
    ]);
    final splitNote = await notesRepo.getNote(split.notesOverflowNoteId!);
    expect(splitNote!.body, description);
    expect(splitNote.linkedEventId, split.id);

    final original = await _row(h.db, master);
    expect(original.notes, isNull);
    expect(original.notesOverflowNoteId, noteId);
    expect(_categories(original), ['Original']);
    expect((await repo.attendeesOf(master)).map((a) => a.email), [
      'master@example.com',
    ]);
  });

  test('overlapping event surfaces a typed visible conflict error', () async {
    final h = newFabContractHarness();
    await insertContractCalendar(h.db, 'cal');
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final id = await repo.createEvent(
      calendarId: 'cal',
      title: 'First',
      startUtc: DateTime.utc(2026, 3, 4, 9),
      endUtc: DateTime.utc(2026, 3, 4, 10),
      tzId: 'UTC',
    );
    await repo.createEvent(
      calendarId: 'cal',
      title: 'Second',
      startUtc: DateTime.utc(2026, 3, 4, 9, 30),
      endUtc: DateTime.utc(2026, 3, 4, 10, 30),
      tzId: 'UTC',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Changed');

    expect(await h.ctrl.submit(), isFalse);
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'conflict');
    expect(state.busy, isFalse);
    expect((await _row(h.db, id)).title, 'First');
  });
}
