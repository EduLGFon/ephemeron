import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_mappers.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('taskToDraft maps fields', () {
    final task = Task(
      id: 't1',
      title: 'Hello',
      priority: 4,
      pinned: true,
      wontDo: false,
      sortOrder: 0,
      dirty: false,
      createdAt: 0,
      updatedAt: 0,
    );
    final draft = taskToDraft(task, tags: const <String>['tag1']);
    expect(draft.title, 'Hello');
    expect(draft.priority, 4);
    expect(draft.pinned, isTrue);
    expect(draft.tags, contains('tag1'));
  });

  test('legacy int shim opens create and submits new task', () async {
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
    container.read(quickCreatePillRequestProvider.notifier).state++;
    final ctrl = container.read(quickAddControllerProvider.notifier);
    ctrl.setPlainTitle('New task');
    final ok = await ctrl.submit();
    expect(ok, isTrue);
    final rows = await db.select(db.tasks).get();
    expect(rows, hasLength(1));
  });

  test('edit mode updates existing task row', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = TaskRepository(db);
    final id = await repo.createTask(title: 'Old', notes: 'old notes');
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
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    ctrl.setPlainTitle('New title');
    ctrl.updateDraft((d) => (d as TaskDraft).copyWith(notes: 'new notes'));
    final ok = await ctrl.submit();
    expect(ok, isTrue);
    final rows = await db.select(db.tasks).get();
    expect(rows, hasLength(1));
    expect(rows.single.title, 'New title');
    expect(rows.single.notes, 'new notes');
  });

  test('eventToDraft maps fields', () {
    final ev = Event(
      id: 'e1',
      calendarId: 'cal1',
      title: 'Meeting',
      isAllDay: false,
      startUtc: DateTime(2026, 3, 4, 10).toUtc().millisecondsSinceEpoch,
      endUtc: DateTime(2026, 3, 4, 11).toUtc().millisecondsSinceEpoch,
      status: 'confirmed',
      createMeet: false,
      dirty: false,
      createdAt: 0,
      updatedAt: 0,
    );
    final draft = eventToDraft(ev);
    expect(draft.title, 'Meeting');
    expect(draft.calendarId, 'cal1');
    expect(draft.durationMin, 60);
  });

  test('habitToDraft maps fields', () {
    final h = Habit(
      id: 'h1',
      name: 'Run',
      frequency: 'weekly',
      weekdaysMask: 0,
      weeklyTarget: 3,
      goalType: 'count',
      goalAmount: 5,
      unit: 'km',
      archived: false,
      startDate: '2026-03-04',
      dirty: false,
      createdAt: 0,
      updatedAt: 0,
    );
    final draft = habitToDraft(h);
    expect(draft.name, 'Run');
    expect(draft.frequency, 'weekly');
    expect(draft.weeklyTarget, 3);
    expect(draft.goalAmount, 5);
    expect(draft.unit, 'km');
  });

  test('countdownToDraft maps fields', () {
    final c = Countdown(
      id: 'c1',
      title: 'Birthday',
      yearlyRepeat: true,
      showAge: true,
      targetDate: '2026-05-01',
      alertOffsetDays: 7,
      alertTimeMin: 8 * 60,
      createdAt: 0,
      updatedAt: 0,
    );
    final draft = countdownToDraft(c);
    expect(draft.title, 'Birthday');
    expect(draft.yearlyRepeat, isTrue);
    expect(draft.showAge, isTrue);
    expect(draft.alertOffsetDays, 7);
  });

  test('noteToDraft maps fields', () {
    final n = Note(
      id: 'n1',
      title: 'Note',
      body: 'body',
      pinned: true,
      folderId: 'f1',
      dirty: false,
      createdAt: 0,
      updatedAt: 0,
    );
    final draft = noteToDraft(n);
    expect(draft.title, 'Note');
    expect(draft.body, 'body');
    expect(draft.pinned, isTrue);
    expect(draft.folderId, 'f1');
  });

  test('edit mode updates existing habit row', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = HabitRepository(db);
    final id = await repo.createHabit(name: 'Old habit');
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
        kind: QuickAddKind.habit,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    ctrl.setPlainTitle('New habit');
    final ok = await ctrl.submit();
    expect(ok, isTrue);
    final rows = await db.select(db.habits).get();
    expect(rows, hasLength(1));
    expect(rows.single.name, 'New habit');
  });
}
