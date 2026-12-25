// FAB event edit pane: legacy restored drafts, recurring scope submit,
// conflict/read-only error surfacing, and the color selection parity check
// ported from the deleted old-editor cases.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart'
    show AppDatabase, Calendar, CalendarsCompanion, Contact, EventsCompanion;
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/presentation/event_parity_fields.dart';
import 'package:ephemeron/features/contacts/application/contacts_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_event.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fab_contracts_support.dart';
import '../support/test_fixtures.dart';

late AppDatabase db;

Future<String> _setupSeries({String rrule = 'FREQ=DAILY;COUNT=5'}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal1',
          name: 'c',
          createdAt: now,
          updatedAt: now,
        ),
      );
  final repo = EventRepository(db, OccurrenceRepository(db));
  return repo.createEvent(
    calendarId: 'cal1',
    title: 'Standup',
    startUtc: DateTime.utc(2026, 3, 2, 9),
    endUtc: DateTime.utc(2026, 3, 2, 9, 30),
    tzId: 'UTC',
    rrule: rrule,
  );
}

Widget _wrap({
  bool maximized = false,
  List<Calendar> calendars = const <Calendar>[],
}) {
  return ProviderScope(
    overrides: [
      quickAddClockProvider.overrideWithValue(() => fabContractNow),
      calendarsProvider.overrideWith((ref) => Stream.value(calendars)),
      contactsProvider.overrideWith((ref) => Stream.value(const <Contact>[])),
      appDatabaseProvider.overrideWithValue(db),
    ],
    child: MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Material(
          type: MaterialType.transparency,
          child: SizedBox(
            width: 320,
            height: 800,
            child: EventQuickAddLayout(maximized: maximized),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());

  test(
    'event restoredDraft applies legacy fields instead of initials',
    () async {
      final h = newFabContractHarness();
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          initialTitle: 'Should not apply',
          restoredDraft: <String, dynamic>{
            'title': 'Stale',
            'location': 'Room 1',
            'notes': 'Agenda',
            'attendees': 'a@x.com, b@x.com',
            'categories': 'Work, urgent',
            'calendarId': 'cal-9',
            'allDay': true,
            'colorId': '5',
            'tzId': 'UTC',
            'addMeet': true,
            'reminders': [5, 30],
            'alarmPreset': 'full_short',
            'startMs': DateTime(2026, 3, 2, 9).millisecondsSinceEpoch,
            'endMs': DateTime(2026, 3, 2, 10, 30).millisecondsSinceEpoch,
            'rrule': 'FREQ=DAILY',
          },
        ),
      );
      final state = h.container.read(quickAddControllerProvider);
      expect(state.error, isNull);
      final draft = state.draft as EventDraft;
      expect(draft.title, 'Stale');
      expect(draft.location, 'Room 1');
      expect(draft.description, 'Agenda');
      expect(draft.guests, ['a@x.com', 'b@x.com']);
      expect(draft.categories, ['Work', 'urgent']);
      expect(draft.calendarId, 'cal-9');
      expect(draft.isAllDay, isTrue);
      expect(draft.colorId, '5');
      expect(draft.timezone, 'UTC');
      expect(draft.createMeet, isTrue);
      expect(draft.reminderMinutes, [5, 30]);
      expect(draft.alarmPreset.id, 'full_short');
      expect(draft.date, DateTime(2026, 3, 2));
      expect(draft.startMinute, 9 * 60);
      expect(draft.durationMin, 90);
      expect(draft.rrule, 'FREQ=DAILY');
    },
  );

  test('event restoredDraft list attendees and categories', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        restoredDraft: const {
          'attendees': ['a@x.com'],
          'categories': ['Home'],
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.guests, ['a@x.com']);
    expect(draft.categories, ['Home']);
  });

  test('event create containerId wins over restored calendarId', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        containerId: 'picked',
        restoredDraft: const {'calendarId': 'stale'},
      ),
    );
    expect(
      (h.container.read(quickAddControllerProvider).draft as EventDraft)
          .calendarId,
      'picked',
    );
  });

  test('event edit overlays restoredDraft on the loaded entity', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final id = await repo.createEvent(
      calendarId: cal,
      title: 'Real',
      startUtc: DateTime.utc(2026, 3, 5, 18),
      endUtc: DateTime.utc(2026, 3, 5, 20),
      tzId: 'UTC',
      location: 'Hall',
      rrule: 'FREQ=WEEKLY',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: id,
        mode: QuickCreateMode.edit,
        restoredDraft: <String, dynamic>{
          'title': 'Stale',
          'startMs': DateTime(2026, 3, 6, 9).millisecondsSinceEpoch,
          'endMs': DateTime(2026, 3, 6, 10).millisecondsSinceEpoch,
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    // Draft text/timing win; entity-only fields survive.
    expect(draft.title, 'Stale');
    expect(draft.location, 'Hall');
    expect(draft.date, DateTime(2026, 3, 6));
    expect(draft.rrule, 'FREQ=WEEKLY');
  });

  test('explicit slot request sets date, start and duration', () async {
    final h = newFabContractHarness();
    final start = DateTime(2026, 5, 14, 15, 30);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'Slot',
        initialDate: DateTime(2026, 5, 14),
        initialStart: start,
        initialEnd: start.add(const Duration(hours: 1)),
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    // Explicit grid timing applies when no stale draft overrides it.
    expect(draft.title, 'Slot');
    expect(draft.date, DateTime(2026, 5, 14));
    expect(draft.startMinute, 15 * 60 + 30);
    expect(draft.endDate, DateTime(2026, 5, 14));
    expect(draft.endMinute, 16 * 60 + 30);
    expect(draft.durationMin, 60);
    expect(draft.isAllDay, isFalse);
  });

  test('explicit slot request preserves end date across days', () async {
    final h = newFabContractHarness();
    final start = DateTime(2026, 5, 14, 23, 30);
    final end = DateTime(2026, 5, 16, 1, 15);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'Overnight',
        initialDate: start,
        initialStart: start,
        initialEnd: end,
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.date, DateTime(2026, 5, 14));
    expect(draft.startMinute, 23 * 60 + 30);
    expect(draft.endDate, DateTime(2026, 5, 16));
    expect(draft.endMinute, 1 * 60 + 15);
    expect(draft.durationMin, 25 * 60 + 45);
  });

  test('explicit all-day request starts an all-day draft', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialDate: DateTime(2026, 5, 14),
        initialAllDay: true,
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.isAllDay, isTrue);
    expect(draft.date, DateTime(2026, 5, 14));
  });

  test('explicit slot timing wins over a stale restored event draft', () async {
    final h = newFabContractHarness();
    final start = DateTime(2026, 5, 14, 15, 30);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialDate: DateTime(2026, 5, 14),
        initialStart: start,
        initialEnd: start.add(const Duration(hours: 1)),
        restoredDraft: <String, dynamic>{
          'title': 'Stale',
          'startMs': DateTime(2026, 3, 6, 9).millisecondsSinceEpoch,
          'endMs': DateTime(2026, 3, 6, 10).millisecondsSinceEpoch,
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    // Restored text survives, but the explicit grid slot wins on timing.
    expect(draft.title, 'Stale');
    expect(draft.date, DateTime(2026, 5, 14));
    expect(draft.startMinute, 15 * 60 + 30);
    expect(draft.durationMin, 60);
  });

  test('explicit all-day creation wins over a stale timed draft', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialDate: DateTime(2026, 5, 14),
        initialAllDay: true,
        restoredDraft: <String, dynamic>{
          'title': 'Stale',
          'allDay': false,
          'startMs': DateTime(2026, 3, 6, 9).millisecondsSinceEpoch,
          'endMs': DateTime(2026, 3, 6, 10).millisecondsSinceEpoch,
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.isAllDay, isTrue);
    expect(draft.date, DateTime(2026, 5, 14));
  });

  test('no explicit time restores the new-event draft timing', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        restoredDraft: <String, dynamic>{
          'title': 'Restored',
          'startMs': DateTime(2026, 3, 6, 9).millisecondsSinceEpoch,
          'endMs': DateTime(2026, 3, 6, 10).millisecondsSinceEpoch,
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.title, 'Restored');
    expect(draft.date, DateTime(2026, 3, 6));
    expect(draft.startMinute, 9 * 60);
    expect(draft.durationMin, 60);
  });

  test('editing an exception does not conflict with itself', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    final occ = DateTime.utc(2026, 3, 3, 9);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: occ.millisecondsSinceEpoch,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Special');
    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    final exception = rows.firstWhere(
      (e) => e.id != master && e.recurringMasterId == master,
    );

    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: exception.id,
        mode: QuickCreateMode.edit,
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    expect(h.container.read(quickAddControllerProvider).error, isNull);
  });

  test('occurrence edit submits a single exception by default', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    final occ = DateTime.utc(2026, 3, 3, 9);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: occ.millisecondsSinceEpoch,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Special standup');
    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    expect(rows, hasLength(2));
    final ex = rows.firstWhere((e) => e.id != master);
    expect(ex.title, 'Special standup');
    expect(ex.recurringMasterId, master);
    expect(ex.originalStart, occ.millisecondsSinceEpoch);
  });

  test('following scope splits the series on submit', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 10),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: DateTime.utc(2026, 3, 4, 9).millisecondsSinceEpoch,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setScope(EditScope.following);
    h.ctrl.setPlainTitle('New title');
    expect(await h.ctrl.submit(), isTrue);
    final rows = (await h.db.select(h.db.events).get())
        .where((e) => e.deletedAt == null)
        .toList();
    expect(rows, hasLength(2));
    final split = rows.firstWhere((e) => e.id != master);
    expect(split.title, 'New title');
    expect(split.rrule, isNotNull);
  });

  test('all scope patches the series master', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Renamed');
    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.events).get();
    expect(rows, hasLength(1));
    expect(rows.single.title, 'Renamed');
  });

  test('genuine overlap fails submit with conflict', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    await repo.createEvent(
      calendarId: cal,
      title: 'Overlap',
      startUtc: DateTime.utc(2026, 3, 3, 9, 15),
      endUtc: DateTime.utc(2026, 3, 3, 9, 45),
      tzId: 'UTC',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: DateTime.utc(2026, 3, 3, 9).millisecondsSinceEpoch,
        mode: QuickCreateMode.edit,
      ),
    );
    expect(await h.ctrl.submit(), isFalse);
    expect(h.container.read(quickAddControllerProvider).error, 'conflict');
  });

  test('read-only calendar fails submit without saving', () async {
    final h = newFabContractHarness();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await h.db
        .into(h.db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'ro',
            name: 'ro',
            readOnly: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    // Bypass the writable guard the repository enforces on create: the
    // editor-era test inserted the row directly too.
    const eventId = 'ev-ro-1';
    await h.db
        .into(h.db.events)
        .insert(
          EventsCompanion.insert(
            id: eventId,
            calendarId: 'ro',
            title: const Value('Event'),
            startUtc: Value(now),
            endUtc: Value(now + 3600000),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: eventId,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Changed');
    expect(await h.ctrl.submit(), isFalse);
    expect(h.container.read(quickAddControllerProvider).error, 'read_only');
    expect(
      (await EventRepository(
        h.db,
        OccurrenceRepository(h.db),
      ).getEvent(eventId))!.title,
      'Event',
    );
  });

  test('create without a writable calendar reports no_calendar', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'Blocked',
        initialDate: DateTime(2026, 3, 2),
        initialStart: DateTime(2026, 3, 2, 9),
        initialEnd: DateTime(2026, 3, 2, 10),
      ),
    );
    expect(await h.ctrl.submit(), isFalse);
    expect(h.container.read(quickAddControllerProvider).error, 'no_calendar');
    expect(await h.db.select(h.db.events).get(), isEmpty);
  });

  test('description edit writes one update and syncs the note', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final notesRepo = NoteRepository(h.db, attachmentDir: null);
    final cal = await repo.createCalendar('C');
    final id = await repo.createEvent(
      calendarId: cal,
      title: 'Description',
      startUtc: DateTime.utc(2026, 3, 3, 9),
      endUtc: DateTime.utc(2026, 3, 3, 9, 30),
      tzId: 'UTC',
      notes: 'old',
    );
    await notesRepo.ensureDescriptionNote(id, 'old');
    await h.db.delete(h.db.outbox).go();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(description: 'new description'),
    );
    expect(await h.ctrl.submit(), isTrue);
    final updates =
        await (h.db.select(h.db.outbox)..where(
              (o) =>
                  o.entity.equals('event') &
                  o.entityId.equals(id) &
                  o.op.equals('update'),
            ))
            .get();
    expect(updates, hasLength(1));
    final saved = await repo.getEvent(id);
    expect(saved!.notes, 'new description');
    expect(
      (await notesRepo.getNote(saved.notesOverflowNoteId!))!.body,
      'new description',
    );
  });

  test('single-occurrence edit leaves series attendees alone', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final master = await repo.createEvent(
      calendarId: cal,
      title: 'Standup',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    await repo.setAttendees(master, ['master@example.com']);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: master,
        occurrenceStartMs: DateTime.utc(2026, 3, 3, 9).millisecondsSinceEpoch,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('Special');
    expect(await h.ctrl.submit(), isTrue);
    expect((await repo.attendeesOf(master)).map((a) => a.email), [
      'master@example.com',
    ]);
    final rows = await h.db.select(h.db.events).get();
    final ex = rows.firstWhere((e) => e.id != master);
    expect(await repo.attendeesOf(ex.id), isEmpty);
  });

  test('categories edit round-trips through one update', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final id = await repo.createEvent(
      calendarId: cal,
      title: 'Categorized',
      startUtc: DateTime.utc(2026, 3, 3, 9),
      endUtc: DateTime.utc(2026, 3, 3, 9, 30),
      tzId: 'UTC',
    );
    await h.db.delete(h.db.outbox).go();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as EventDraft).copyWith(categories: const ['home', 'urgent']),
    );
    expect(await h.ctrl.submit(), isTrue);
    final outbox = await h.db.select(h.db.outbox).get();
    expect(outbox, hasLength(1));
    expect(outbox.single.op, 'update');
    expect(eventCategoriesOf(await repo.getEvent(id)), ['home', 'urgent']);
  });

  test('create with description syncs a linked note', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    await repo.createCalendar('C');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'Noted',
        initialDate: DateTime(2026, 3, 3),
        initialStart: DateTime(2026, 3, 3, 9),
        initialEnd: DateTime(2026, 3, 3, 10),
        initialText: 'meeting notes here',
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    final event = (await h.db.select(h.db.events).get()).single;
    final notes = await (h.db.select(
      h.db.notes,
    )..where((n) => n.linkedEventId.equals(event.id))).get();
    expect(notes, hasLength(1));
    expect(notes.single.body, 'meeting notes here');
  });

  test('create honors containerId as the target calendar', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final first = await repo.createCalendar('First');
    final second = await repo.createCalendar('Second');
    // The harness activates calendarsProvider before the inserts; refresh it
    // so submit resolves the requested container deterministically.
    h.container.invalidate(calendarsProvider);
    await h.container.read(calendarsProvider.future);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'Moved',
        initialDate: DateTime(2026, 3, 3),
        initialStart: DateTime(2026, 3, 3, 9),
        initialEnd: DateTime(2026, 3, 3, 10),
        containerId: second,
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    final event = (await h.db.select(h.db.events).get()).single;
    expect(event.calendarId, second);
    expect(event.calendarId, isNot(first));
  });

  test(
    'event create uses and persists the remembered default calendar',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final localDb = newTestDb();
      addTearDown(localDb.close);
      final repo = EventRepository(localDb, OccurrenceRepository(localDb));
      final first = await repo.createCalendar('First');
      final preferred = await repo.createCalendar('Preferred');
      await SettingsRepository(prefs).setDefaultCalendarId(preferred);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(localDb),
          quickAddClockProvider.overrideWithValue(() => fabContractNow),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(container.listen(calendarsProvider, (_, _) {}).close);
      final ctrl = container.read(quickAddControllerProvider.notifier);
      await ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          initialTitle: 'Default',
          initialDate: DateTime(2026, 3, 3),
          initialStart: DateTime(2026, 3, 3, 9),
          initialEnd: DateTime(2026, 3, 3, 10),
        ),
      );
      expect(await ctrl.submit(), isTrue);
      final event = (await localDb.select(localDb.events).get()).single;
      expect(event.calendarId, preferred);
      expect(event.calendarId, isNot(first));
      expect(SettingsRepository(prefs).defaultCalendarId, preferred);
    },
  );

  testWidgets('color wheel shows stored color and selects a new one', (
    tester,
  ) async {
    await initializeDateFormatting();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal-1',
            name: 'Local',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: 'ev-1',
            calendarId: 'cal-1',
            title: const Value('Color event'),
            startUtc: Value(nowMs),
            endUtc: Value(nowMs + 3600000),
            colorId: const Value('8'),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    final container = await _pumpEdit(tester, 'ev-1', maximized: true);
    // Stored color renders selected, including high off-screen indices.
    final selected = find.byKey(const ValueKey('8'));
    await tester.ensureVisible(selected);
    await tester.pumpAndSettle();
    expect(selected, findsOneWidget);
    final semantics = tester.widget<Semantics>(
      find.ancestor(of: selected, matching: find.byType(Semantics)).first,
    );
    expect(semantics.properties.selected, isTrue);
    await tester.tap(selected);
    await tester.pump();
    // Selecting another color moves the selection.
    final other = find.byKey(const ValueKey('3'));
    await tester.ensureVisible(other);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.pump();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).colorId,
      '3',
    );
    expect(tester.takeException(), isNull);
    await _dispose(tester);
  });

  testWidgets('all-day edit keeps all-day wheels', (tester) async {
    final id = await _setupSeries(rrule: '');
    final container = await _pumpEdit(tester, id, maximized: false);
    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft((d) => (d as EventDraft).copyWith(isAllDay: true));
    await tester.pump();
    expect(find.text('DAYS'), findsOneWidget);
    expect(find.text('Start'), findsNothing);
    expect(tester.takeException(), isNull);
    await _dispose(tester);
  });
}

/// Unmounts the pumped tree and pumps once so Drift's stream-close zero
/// timer fires before the test invariant check / tearDownAll DB close.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<ProviderContainer> _pumpEdit(
  WidgetTester tester,
  String eventId, {
  bool maximized = false,
}) async {
  await initializeDateFormatting();
  final calendars = await db.select(db.calendars).get();
  await tester.pumpWidget(_wrap(maximized: maximized, calendars: calendars));
  final container = ProviderScope.containerOf(
    tester.element(find.byType(EventQuickAddLayout)),
  );
  await container
      .read(quickAddControllerProvider.notifier)
      .open(
        QuickCreateRequest(
          kind: QuickAddKind.event,
          entityId: eventId,
          mode: QuickCreateMode.edit,
        ),
      );
  await tester.pumpAndSettle();
  return container;
}
