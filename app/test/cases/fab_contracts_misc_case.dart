import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fab_contracts_support.dart';

void main() {
  test('parentId from a request is applied on create', () async {
    final h = newFabContractHarness();
    final parent = await TaskRepository(h.db).createTask(title: 'Parent');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        parentId: parent,
        initialTitle: 'Child',
      ),
    );
    expect(
      (h.container.read(quickAddControllerProvider).draft as TaskDraft)
          .parentId,
      parent,
    );

    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.tasks).get();
    expect(rows.firstWhere((t) => t.title == 'Child').parentId, parent);
  });

  test(
    'task restoredDraft applies legacy fields instead of initial fields',
    () async {
      final h = newFabContractHarness();
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.task,
          initialTitle: 'Should not apply',
          parentId: 'p1',
          restoredDraft: const {'title': 'Stale', 'notes': 'n', 'priority': 2},
        ),
      );

      final state = h.container.read(quickAddControllerProvider);
      expect(state.error, isNull);
      expect((state.draft as TaskDraft).title, 'Stale');
      expect((state.draft as TaskDraft).notes, 'n');
      expect((state.draft as TaskDraft).priority, 2);
      expect((state.draft as TaskDraft).parentId, 'p1');
    },
  );

  test(
    'restoredDraft is rejected without applying any initial field',
    () async {
      final h = newFabContractHarness();
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.note,
          initialTitle: 'Should not apply',
          restoredDraft: const {'title': 'Stale'},
        ),
      );
      final state = h.container.read(quickAddControllerProvider);
      expect(state.error, 'unsupported_restored_draft');
      expect(state.plainTitle, isEmpty);
      expect((state.draft as NoteDraft).title, isEmpty);
      expect(await h.ctrl.submit(), isFalse);
      expect(await h.db.select(h.db.habits).get(), isEmpty);
    },
  );

  test('detail mode never submits an update', () async {
    final h = newFabContractHarness();
    final id = await TaskRepository(h.db).createTask(title: 'Read only view');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.detail,
      ),
    );
    final state = h.container.read(quickAddControllerProvider);
    expect(state.mode, QuickCreateMode.detail);
    expect(state.isEdit, isFalse);
    expect(h.ctrl.canSubmit, isTrue);

    h.ctrl.setPlainTitle('Must not persist');
    expect(await h.ctrl.submit(), isFalse);
    final rows = await h.db.select(h.db.tasks).get();
    expect(rows, hasLength(1));
    expect(rows.single.title, 'Read only view');
  });

  test('entityId without explicit mode edits instead of duplicating', () async {
    final h = newFabContractHarness();
    final id = await TaskRepository(h.db).createTask(title: 'Original');
    await h.ctrl.open(
      QuickCreateRequest(kind: QuickAddKind.task, entityId: id),
    );
    expect(h.container.read(quickAddControllerProvider).isEdit, isTrue);

    h.ctrl.setPlainTitle('Updated in place');
    expect(await h.ctrl.submit(), isTrue);
    final rows = await h.db.select(h.db.tasks).get();
    expect(rows, hasLength(1));
    expect(rows.single.title, 'Updated in place');
  });

  test('countdown linked fields and notes round-trip through update', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        initialTitle: 'Deadline',
        initialDate: DateTime(2026, 4, 1),
        linkedType: 'event',
        linkedId: 'e1',
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    final created = (await h.db.select(h.db.countdowns).get()).single;
    expect(created.linkedType, 'event');
    expect(created.linkedId, 'e1');

    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        entityId: created.id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft(
      (d) => (d as CountdownDraft).copyWith(
        notes: 'new notes',
        linkedType: 'task',
        linkedId: 't2',
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    final updated = (await h.db.select(h.db.countdowns).get()).single;
    expect(updated.linkedType, 'task');
    expect(updated.linkedId, 't2');
    expect(updated.notes, 'new notes');
  });

  test(
    'habit delete soft-deletes the row and queues the undoable op',
    () async {
      final h = newFabContractHarness();
      final id = await HabitRepository(h.db).createHabit(name: 'Run');
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.habit,
          entityId: id,
          mode: QuickCreateMode.edit,
        ),
      );

      await h.ctrl.deleteLoaded();
      final row = await (h.db.select(
        h.db.habits,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(row.deletedAt, isNotNull);
      final deletes =
          await (h.db.select(h.db.outbox)
                ..where((o) => o.entityId.equals(id))
                ..where((o) => o.op.equals('delete')))
              .get();
      expect(deletes, isNotEmpty);
    },
  );

  test('note update writes title, body, folder and pinned', () async {
    final h = newFabContractHarness();
    final notes = NoteRepository(h.db);
    final folderId = await notes.createFolder('Work');
    final id = await notes.createNote(title: 'Old', body: 'old');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.note,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.setPlainTitle('New');
    h.ctrl.updateDraft(
      (d) => (d as NoteDraft).copyWith(
        body: 'new body',
        folderId: folderId,
        pinned: true,
      ),
    );

    expect(await h.ctrl.submit(), isTrue);
    final row = (await h.db.select(h.db.notes).get()).single;
    expect(row.title, 'New');
    expect(row.body, 'new body');
    expect(row.folderId, folderId);
    expect(row.pinned, isTrue);
  });

  test('note create attaches a linked event id', () async {
    final h = newFabContractHarness();
    final repo = EventRepository(h.db, OccurrenceRepository(h.db));
    final cal = await repo.createCalendar('C');
    final eventId = await repo.createEvent(
      calendarId: cal,
      title: 'E',
      startUtc: DateTime.utc(2026, 3, 3, 9),
      endUtc: DateTime.utc(2026, 3, 3, 10),
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.note,
        initialTitle: 'Linked',
        linkedType: 'event',
        linkedId: eventId,
      ),
    );
    expect(await h.ctrl.submit(), isTrue);
    final note = (await h.db.select(h.db.notes).get()).single;
    expect(note.linkedEventId, eventId);
  });

  test('parseInitialTitle applies tokens and keeps notes clean', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        initialTitle: 'Buy milk tomorrow',
        parseInitialTitle: true,
      ),
    );
    final state = h.container.read(quickAddControllerProvider);
    final draft = state.draft as TaskDraft;
    expect(draft.title, 'Buy milk');
    expect(draft.dueDate, DateTime(2026, 3, 5));
    expect(draft.notes, isEmpty);
    expect(state.tokens, isNotEmpty);
  });
}
