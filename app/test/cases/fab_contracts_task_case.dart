import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/pill_shell.dart';
import 'package:ephemeron/features/sync/application/pending_operations.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../support/fab_contracts_support.dart';

AppLocalizations _l10n() => lookupAppLocalizations(const Locale('en'));

Future<String> _list(
  AppDatabase db,
  String id, {
  String? microsoftAccount,
}) async {
  await db
      .into(db.taskLists)
      .insert(
        TaskListsCompanion.insert(
          id: id,
          name: id,
          createdAt: 0,
          updatedAt: 0,
          microsoftAccount: Value(microsoftAccount),
        ),
      );
  return id;
}

void main() {
  test(
    'create rejects an inverted planned interval without inserting',
    () async {
      final h = newFabContractHarness();
      h.ctrl.setPlainTitle('Planned');
      h.ctrl.updateDraft(
        (d) => (d as TaskDraft).copyWith(
          plannedDate: DateTime(2026, 3, 5),
          plannedStartMinute: 10 * 60,
          plannedEndMinute: 9 * 60,
        ),
      );

      expect(await h.ctrl.submit(), isFalse);
      final l10n = _l10n();
      final state = h.container.read(quickAddControllerProvider);
      expect(state.error, 'invalid_planned_end');
      expect(fabErrorMessage(l10n, state.error), l10n.fabInvalidPlannedEnd);
      expect(await h.db.select(h.db.tasks).get(), isEmpty);
    },
  );

  test(
    'update rejects an inverted planned interval and keeps the row',
    () async {
      final h = newFabContractHarness();
      final id = await TaskRepository(h.db).createTask(title: 'Original');
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.task,
          entityId: id,
          mode: QuickCreateMode.edit,
        ),
      );
      h.ctrl.updateDraft(
        (d) => (d as TaskDraft).copyWith(
          plannedDate: DateTime(2026, 3, 5),
          plannedStartMinute: 11 * 60,
          plannedEndMinute: 10 * 60,
        ),
      );

      expect(await h.ctrl.submit(), isFalse);
      final l10n = _l10n();
      final state = h.container.read(quickAddControllerProvider);
      expect(state.error, 'invalid_planned_end');
      expect(fabErrorMessage(l10n, state.error), l10n.fabInvalidPlannedEnd);
      final row = await (h.db.select(
        h.db.tasks,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(row.plannedStart, isNull);
    },
  );

  test('invalid rrule is rejected on create', () async {
    final h = newFabContractHarness();
    h.ctrl.setPlainTitle('Bad rule');
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(rrule: 'NOT AN RRULE'));

    expect(await h.ctrl.submit(), isFalse);
    final l10n = _l10n();
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'invalid_rrule');
    expect(fabErrorMessage(l10n, state.error), l10n.fabInvalidRrule);
    expect(await h.db.select(h.db.tasks).get(), isEmpty);
  });

  test('invalid rrule is rejected on update', () async {
    final h = newFabContractHarness();
    final repo = TaskRepository(h.db);
    final id = await repo.createTask(title: 'Keep');
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(rrule: 'FREQ=NOPE'));

    expect(await h.ctrl.submit(), isFalse);
    final l10n = _l10n();
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'invalid_rrule');
    expect(fabErrorMessage(l10n, state.error), l10n.fabInvalidRrule);
    final row = await (h.db.select(
      h.db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.rrule, isNull);
  });

  test('valid planned interval and rrule are saved on create', () async {
    final h = newFabContractHarness();
    h.ctrl.setPlainTitle('Good');
    h.ctrl.updateDraft(
      (d) => (d as TaskDraft).copyWith(
        plannedDate: DateTime(2026, 3, 5),
        plannedStartMinute: 9 * 60,
        plannedEndMinute: 10 * 60,
        rrule: 'FREQ=DAILY;INTERVAL=2',
      ),
    );

    expect(await h.ctrl.submit(), isTrue);
    final row = (await h.db.select(h.db.tasks).get()).single;
    expect(row.plannedStart, '2026-03-05T09:00');
    expect(row.plannedEnd, '2026-03-05T10:00');
    expect(row.rrule, 'FREQ=DAILY;INTERVAL=2');
  });

  test('list change moves the task to the target list', () async {
    final h = newFabContractHarness();
    final from = await _list(h.db, 'from');
    final to = await _list(h.db, 'to');
    final id = await TaskRepository(h.db)
        .createTask(title: 'Move', listId: from);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(listId: to));

    expect(await h.ctrl.submit(), isTrue);
    final row = await (h.db.select(
      h.db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.listId, to);
  });

  test('SourceMoveException aborts with a visible move_failed error', () async {
    final h = newFabContractHarness();
    final msList = await _list(h.db, 'ms', microsoftAccount: 'ms@example.com');
    final local = await _list(h.db, 'local');
    final id = await TaskRepository(h.db)
        .createTask(title: 'Stuck', listId: msList);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(listId: local));

    expect(await h.ctrl.submit(), isFalse);
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'move_failed');
    expect(state.busy, isFalse);
    expect(state.entityId, id);
    final row = await (h.db.select(
      h.db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.listId, msList);
  });

  test('tag writes keep the old non-empty behavior', () async {
    final h = newFabContractHarness();
    final repo = TaskRepository(h.db);
    final id = await repo.createTask(title: 'Tagged', tags: const ['old']);
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(tags: const ['new']));
    expect(await h.ctrl.submit(), isTrue);
    expect(await repo.taskTagNames(id), ['new']);

    // Clearing the field stays a no-op, as in the old task editor.
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.task,
        entityId: id,
        mode: QuickCreateMode.edit,
      ),
    );
    h.ctrl.updateDraft((d) => (d as TaskDraft).copyWith(tags: const []));
    expect(await h.ctrl.submit(), isTrue);
    expect(await repo.taskTagNames(id), ['new']);
  });

  test(
    'task delete is queued for undo and the row stays until applied',
    () async {
      final h = newFabContractHarness();
      final id = await TaskRepository(h.db).createTask(title: 'Delete me');
      await h.ctrl.open(
        QuickCreateRequest(
          kind: QuickAddKind.task,
          entityId: id,
          mode: QuickCreateMode.edit,
        ),
      );

      await h.ctrl.deleteLoaded();
      final pending = await h.db.select(h.db.pendingOperations).get();
      expect(pending, hasLength(1));
      expect(pending.single.entity, 'task');
      expect(pending.single.op, 'delete');
      expect(pending.single.entityId, id);
      final row = await (h.db.select(
        h.db.tasks,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(row.deletedAt, isNull);

      // Cancel the buffer so its timer cannot fire against a closed database.
      await h.container
          .read(pendingOperationsProvider)
          .cancel(pending.single.id);
    },
  );
}
