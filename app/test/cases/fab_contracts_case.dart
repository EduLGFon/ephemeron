import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detail mode state', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(
          () => DateTime(2026, 3, 4, 9, 20),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(quickAddControllerProvider.notifier);
    await ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: 'x',
        mode: QuickCreateMode.detail,
      ),
    );
    expect(
      container.read(quickAddControllerProvider).mode,
      QuickCreateMode.detail,
    );
  });

  test('initial request fields applied', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(
          () => DateTime(2026, 3, 4, 9, 20),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(quickAddControllerProvider.notifier);
    await ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.event,
        initialTitle: 'T',
        initialDate: DateTime(2026, 3, 5),
        initialStart: DateTime(2026, 3, 5, 10),
        initialEnd: DateTime(2026, 3, 5, 11),
        initialAllDay: true,
        containerId: 'cal1',
        initialText: 'desc',
      ),
    );
    final s = container.read(quickAddControllerProvider);
    final d = s.draft as EventDraft;
    expect(d.title, 'T');
    expect(d.isAllDay, isTrue);
    expect(d.calendarId, 'cal1');
    expect(d.description, 'desc');
  });

  test('countdown linked event preseed', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(
          () => DateTime(2026, 3, 4, 9, 20),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(quickAddControllerProvider.notifier);
    await ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        linkedType: 'event',
        linkedId: 'e1',
        initialTitle: 'CD',
        initialDate: DateTime(2026, 4, 1),
      ),
    );
    final d =
        container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(d.linkedType, 'event');
    expect(d.linkedId, 'e1');
    expect(d.title, 'CD');
  });

  test('note update preserves fields', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = NoteRepository(db);
    final id = await repo.createNote(title: 'Old', body: 'old', folderId: null);
    await repo.setPinned(id, false);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(
          () => DateTime(2026, 3, 4, 9, 20),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(quickAddControllerProvider.notifier);
    await ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.note,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    ctrl.setPlainTitle('New');
    ctrl.updateDraft(
      (d) => (d as NoteDraft).copyWith(body: 'newbody', pinned: true),
    );
    final ok = await ctrl.submit();
    expect(ok, isTrue);
    final notes = await db.select(db.notes).get();
    expect(notes.single.title, 'New');
    expect(notes.single.body, 'newbody');
    expect(notes.single.pinned, isTrue);
  });

  test('deleteLoaded all kinds', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    // task
    final taskRepo = TaskRepository(db);
    final tid = await taskRepo.createTask(title: 't');
    // event
    final eventRepo = EventRepository(db, OccurrenceRepository(db));
    // need calendar
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'c',
            name: 'Cal',
            createdAt: 0,
            updatedAt: 0,
          ),
        );
    final eid = await eventRepo.createEvent(
      calendarId: 'c',
      title: 'e',
      allDay: true,
      startDate: '2026-03-04',
      endDate: '2026-03-05',
      reminders: '',
      alarmPreset: 'notification',
    );
    // countdown
    final cdRepo = CountdownRepository(db);
    final cid = await cdRepo.createCountdown(
      title: 'cd',
      targetDate: '2026-03-04',
      yearlyRepeat: false,
      showAge: false,
      alertOffsetDays: 3,
      alertTimeMin: 540,
      alarmPreset: 'notification',
    );
    // note
    final noteRepo = NoteRepository(db);
    final nid = await noteRepo.createNote(title: 'n');

    for (final entry in [
      (QuickAddKind.task, tid),
      (QuickAddKind.event, eid),
      (QuickAddKind.countdown, cid),
      (QuickAddKind.note, nid),
    ]) {
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          quickAddClockProvider.overrideWithValue(
            () => DateTime(2026, 3, 4, 9, 20),
          ),
        ],
      );
      final ctrl = container.read(quickAddControllerProvider.notifier);
      await ctrl.open(
        QuickCreateRequest(
          kind: entry.$1,
          entityId: entry.$2,
          mode: QuickCreateMode.edit,
        ),
      );
      await ctrl.deleteLoaded();
      container.dispose();
    }
    // Task delete is queued via pending operations (undoable).
    final events = await db.select(db.events).get();
    expect(events.where((e) => e.deletedAt == null), isEmpty);
    final countdowns = await db.select(db.countdowns).get();
    expect(countdowns.where((c) => c.deletedAt == null), isEmpty);
    final notes = await db.select(db.notes).get();
    expect(notes.where((n) => n.deletedAt == null), isEmpty);
  });

  test(
    'opening a note edit over a task draft resets to a note draft',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          quickAddClockProvider.overrideWithValue(
            () => DateTime(2026, 3, 4, 9, 20),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(quickAddControllerProvider.notifier);
      // Default state carries a task draft.
      expect(
        container.read(quickAddControllerProvider).draft,
        isA<TaskDraft>(),
      );
      // Opening a note edit must not keep the stale task draft around:
      // kind-gated readers (canSubmit, editors) would crash on it.
      await ctrl.open(
        const QuickCreateRequest(kind: QuickAddKind.note, entityId: 'missing'),
      );
      final s = container.read(quickAddControllerProvider);
      expect(s.kind, QuickAddKind.note);
      expect(s.draft, isA<NoteDraft>());
      expect(ctrl.canSubmit, isFalse);
    },
  );

  test('canSubmit accepts a note body without a title', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        quickAddClockProvider.overrideWithValue(
          () => DateTime(2026, 3, 4, 9, 20),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(quickAddControllerProvider.notifier);
    await ctrl.open(const QuickCreateRequest(kind: QuickAddKind.note));
    expect(ctrl.canSubmit, isFalse);
    ctrl.updateDraft((d) => d is NoteDraft ? d.copyWith(body: 'hello') : d);
    expect(ctrl.canSubmit, isTrue);
  });
}
