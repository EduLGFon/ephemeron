import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/mappers/google_task_mapper.dart';
import 'package:ephemeron/data/remote/google_api_client.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/sync/data/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

class FakeTasksGoogle implements GoogleApiClient {
  List<Map<String, dynamic>> taskListsResult = [];
  Map<String, List<Map<String, dynamic>>> tasksByList = {};
  final List<Map<String, dynamic>> insertedTasks = [];
  final List<Map<String, dynamic>> patchedTasks = [];
  final List<Map<String, dynamic>> movedTasks = [];
  final List<String?> updatedMinSeen = [];
  final List<String> tasksListCalls = [];
  String? nextUpdatedMin;
  int taskMoveCalls = 0;
  int taskInsertCalls = 0;
  int taskPatchCalls = 0;
  bool failTasksList410Once = false;
  bool failTasksListTransientOnce = false;
  int failMoveTimes = 0;
  int failMoveStatus = 500;

  @override
  Future<List<Map<String, dynamic>>> calendarList() async => const [];

  @override
  Future<CalendarPage> eventsList(
    String calendarId, {
    String? syncToken,
    String? timeMin,
    String? timeMax,
    bool singleEvents = false,
    bool showDeleted = true,
  }) async => CalendarPage(items: const []);

  @override
  Future<Map<String, dynamic>> eventInsert(
    String calendarId,
    Map<String, dynamic> body,
  ) async => const {};

  @override
  Future<Map<String, dynamic>> eventPatch(
    String calendarId,
    String eventId,
    Map<String, dynamic> body, {
    String? etag,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> eventMove(
    String sourceCalendarId,
    String eventId,
    String destinationCalendarId,
  ) async => const {};

  @override
  Future<void> eventDelete(String calendarId, String eventId) async {}

  @override
  Future<List<Map<String, dynamic>>> taskLists() async =>
      List<Map<String, dynamic>>.from(taskListsResult);

  @override
  Future<Map<String, dynamic>> taskListCreate(String title) async => {
    'id': 'new-list',
    'title': title,
    'etag': 'el',
  };

  @override
  Future<Map<String, dynamic>> taskListPatch(
    String listId,
    String title,
  ) async => {'id': listId, 'title': title, 'etag': 'el2'};

  @override
  Future<void> taskListDelete(String listId) async {}

  @override
  Future<TasksPage> tasksList(String taskListId, {String? updatedMin}) async {
    tasksListCalls.add(taskListId);
    updatedMinSeen.add(updatedMin);
    if (failTasksList410Once) {
      failTasksList410Once = false;
      throw GoogleApiException(410, 'gone');
    }
    if (failTasksListTransientOnce) {
      failTasksListTransientOnce = false;
      throw Exception('socket closed');
    }
    final items = tasksByList[taskListId] ?? const [];
    return TasksPage(
      items: List<Map<String, dynamic>>.from(items),
      nextUpdatedMin: nextUpdatedMin,
    );
  }

  @override
  Future<Map<String, dynamic>> taskInsert(
    String taskListId,
    Map<String, dynamic> body,
  ) async {
    taskInsertCalls++;
    final id = 'rt$taskInsertCalls';
    insertedTasks.add({'listId': taskListId, 'body': body, 'id': id});
    return {'id': id, 'etag': 'e-insert-$taskInsertCalls', 'position': 'p$id'};
  }

  @override
  Future<Map<String, dynamic>> taskPatch(
    String taskListId,
    String taskId,
    Map<String, dynamic> body, {
    String? etag,
  }) async {
    taskPatchCalls++;
    patchedTasks.add({
      'listId': taskListId,
      'taskId': taskId,
      'body': body,
      'etag': etag,
    });
    return {'id': taskId, 'etag': 'e-patch-$taskPatchCalls'};
  }

  @override
  Future<Map<String, dynamic>> taskMove(
    String sourceTaskListId,
    String taskId,
    String destinationTaskListId, {
    String? previous,
  }) async {
    taskMoveCalls++;
    if (failMoveTimes > 0) {
      failMoveTimes--;
      throw GoogleApiException(failMoveStatus, 'move failed');
    }
    movedTasks.add({
      'from': sourceTaskListId,
      'taskId': taskId,
      'to': destinationTaskListId,
      'previous': previous,
    });
    return {
      'id': taskId,
      'etag': 'e-move-$taskMoveCalls',
      'position': 'moved-$taskMoveCalls',
    };
  }

  @override
  Future<void> taskDelete(String taskListId, String taskId) async {}
}

void main() {
  setUpAll(() => db = newTestDb());
  setUp(() async => resetTestDb(db));
  tearDownAll(() => db.close());

  group('Google Tasks parity', () {
    test('pull stores task position and list metadata; repeated pull is idempotent', () async {
      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {
            'id': 'l1',
            'title': 'Work',
            'updated': '2026-01-01T00:00:00.000Z',
            'color': '#ff0000',
            'hidden': true,
          },
          {'id': 'l2', 'title': 'Home', 'updated': '2026-01-02T00:00:00.000Z'},
        ]
        ..tasksByList = {
          'l1': [
            {
              'id': 't1',
              'title': 'First',
              'position': '00000000000000000001',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:00.000Z',
            },
            {
              'id': 't2',
              'title': 'Second',
              'position': '00000000000000000002',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:01.000Z',
            },
          ],
          'l2': [
            {
              'id': 't3',
              'title': 'Third',
              'position': '00000000000000000003',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:02.000Z',
            },
          ],
        }
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      final lists = await (db.select(
        db.taskLists,
      )..orderBy([(l) => OrderingTerm.asc(l.sortOrder)])).get();
      expect(lists.length, 2);
      expect(lists[0].remoteId, 'l1');
      expect(lists[0].name, 'Work');
      expect(lists[0].sortOrder, 0);
      expect(lists[0].color, '#ff0000');
      expect(lists[0].isHidden, true);
      expect(lists[1].remoteId, 'l2');
      expect(lists[1].name, 'Home');
      expect(lists[1].sortOrder, 1);
      expect(lists[1].isHidden, isNull); // not present in payload

      final tasks = await (db.select(
        db.tasks,
      )..orderBy([(t) => OrderingTerm.asc(t.orderPosition)])).get();
      expect(tasks.length, 3);
      expect(tasks[0].remoteId, 't1');
      expect(tasks[0].orderPosition, '00000000000000000001');
      expect(tasks[0].listId, lists[0].id);
      expect(tasks[1].remoteId, 't2');
      expect(tasks[1].orderPosition, '00000000000000000002');
      expect(tasks[2].remoteId, 't3');
      expect(tasks[2].orderPosition, '00000000000000000003');
      expect(tasks[2].listId, lists[1].id);

      // Repeated pull is idempotent (no duplicates, no drift).
      await engine.syncNow();
      final lists2 = await db.select(db.taskLists).get();
      final tasks2 = await db.select(db.tasks).get();
      expect(lists2.length, 2);
      expect(tasks2.length, 3);
      final t1After = tasks2.firstWhere((t) => t.remoteId == 't1');
      expect(t1After.orderPosition, '00000000000000000001');
      expect(t1After.dirty, false);
    });

    test(
      'cursor is stored and reused; bad cursor recovers once (400/410)',
      () async {
        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {
            'l1': [
              {
                'id': 't1',
                'title': 'A',
                'position': 'p1',
                'status': 'needsAction',
                'updated': '2026-01-01T00:00:00.000Z',
              },
            ],
          }
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        // First pull has no cursor.
        expect(fake.updatedMinSeen.first, isNull);

        // Second pull uses stored cursor.
        fake.updatedMinSeen.clear();
        fake.nextUpdatedMin = '2026-01-01T02:00:00.000Z';
        await engine.syncNow();
        expect(fake.updatedMinSeen, contains('2026-01-01T01:00:00.000Z'));

        // Bad cursor triggers one full fetch (cursor null) and then continues.
        fake.updatedMinSeen.clear();
        fake.failTasksList410Once = true;
        fake.nextUpdatedMin = '2026-01-01T03:00:00.000Z';
        await engine.syncNow();
        // Saw bad-cursor attempt (with cursor) then retry (null cursor).
        expect(fake.updatedMinSeen, contains('2026-01-01T02:00:00.000Z'));
        expect(fake.updatedMinSeen, contains(isNull));

        // After recovery, new cursor is used.
        fake.updatedMinSeen.clear();
        fake.nextUpdatedMin = '2026-01-01T04:00:00.000Z';
        await engine.syncNow();
        expect(fake.updatedMinSeen.first, '2026-01-01T03:00:00.000Z');
      },
    );

    test('transient tasks pull abort is retried once', () async {
      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work'},
        ]
        ..tasksByList = {
          'l1': [
            {
              'id': 't1',
              'title': 'A',
              'position': 'p1',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:00.000Z',
            },
          ],
        }
        ..failTasksListTransientOnce = true;

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      expect(engine.status, SyncStatus.synced);
      expect(engine.errorKind, SyncErrorKind.none);
      expect(fake.tasksListCalls.where((id) => id == 'l1').length, 2);
      final tasks = await db.select(db.tasks).get();
      expect(tasks.map((t) => t.remoteId), contains('t1'));
    });

    test('pull preserves local list order and metadata edits', () async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list-home',
              remoteId: const Value('l2'),
              name: 'Home',
              sortOrder: const Value(0),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list-work',
              remoteId: const Value('l1'),
              name: 'Work',
              sortOrder: const Value(7),
              color: const Value('#old'),
              createdAt: now + 1,
              updatedAt: now + 1,
              dirty: const Value(true),
            ),
          );

      // Remote catalog lists l1 first, but its order is not authoritative.
      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work', 'color': '#new', 'hidden': true},
          {'id': 'l2', 'title': 'Home', 'color': '#00ff00'},
        ]
        ..tasksByList = <String, List<Map<String, dynamic>>>{}
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      final home = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals('list-home'))).getSingle();
      expect(home.sortOrder, 0);
      expect(home.color, '#00ff00');
      expect(home.isHidden, isNull);
      final work = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals('list-work'))).getSingle();
      expect(work.sortOrder, 7);
      expect(work.color, '#old');
      expect(work.isHidden, isNull);
    });

    test(
      'repository reorder queues updates so sync applies move(previous)',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('A'),
                remoteId: const Value('ra'),
                sortOrder: const Value(0),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-b',
                listId: const Value('list-local'),
                title: const Value('B'),
                remoteId: const Value('rb'),
                sortOrder: const Value(1),
                createdAt: now + 1,
                updatedAt: now + 1,
              ),
            );

        // Reorder through the repository, as the UI does. No outbox rows are
        // fabricated here.
        final repo = TaskRepository(db);
        await repo.reorderTasks(['task-b', 'task-a']);

        final queued = await (db.select(
          db.outbox,
        )..where((o) => o.entity.equals('task'))).get();
        expect(queued, hasLength(2));
        expect(queued.map((o) => o.entityId).toSet(), {'task-a', 'task-b'});
        expect(queued.every((o) => o.op == 'update'), isTrue);
        final local = await (db.select(
          db.tasks,
        )..orderBy([(t) => OrderingTerm.asc(t.sortOrder)])).get();
        expect(local.map((t) => t.id), ['task-b', 'task-a']);
        expect(local.every((t) => t.dirty), isTrue);

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {'l1': <Map<String, dynamic>>[]}
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        expect(fake.taskPatchCalls, 2);
        expect(fake.taskMoveCalls, 2);
        final moveB = fake.movedTasks.firstWhere((m) => m['taskId'] == 'rb');
        expect(moveB['to'], 'l1');
        expect(moveB['previous'], isNull);
        final moveA = fake.movedTasks.firstWhere((m) => m['taskId'] == 'ra');
        expect(moveA['to'], 'l1');
        expect(moveA['previous'], 'rb');
        expect(await db.select(db.outbox).get(), isEmpty);
      },
    );
    test('push ordering uses tasks.move(previous=...) and round-trips', () async {
      // Seed a local list + two remote-backed tasks in order.
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list-local',
              remoteId: const Value('l1'),
              name: 'Work',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-a',
              listId: const Value('list-local'),
              title: const Value('A'),
              remoteId: const Value('ra'),
              sortOrder: const Value(0),
              orderPosition: const Value('pos-a'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-b',
              listId: const Value('list-local'),
              title: const Value('B'),
              remoteId: const Value('rb'),
              sortOrder: const Value(1),
              orderPosition: const Value('pos-b'),
              createdAt: now + 1,
              updatedAt: now + 1,
            ),
          );

      // Reorder locally: move B before A (B becomes sortOrder 0, A becomes 1),
      // mark dirty and enqueue update (simulates what a reorder+sync would need).
      await (db.update(db.tasks)..where((t) => t.id.equals('task-b'))).write(
        const TasksCompanion(sortOrder: Value(0), dirty: Value(true)),
      );
      await (db.update(db.tasks)..where((t) => t.id.equals('task-a'))).write(
        const TasksCompanion(sortOrder: Value(1), dirty: Value(true)),
      );
      await db
          .into(db.outbox)
          .insert(
            OutboxCompanion.insert(
              id: 'op-b',
              entity: 'task',
              entityId: 'task-b',
              op: 'update',
              createdAt: now,
            ),
          );
      await db
          .into(db.outbox)
          .insert(
            OutboxCompanion.insert(
              id: 'op-a',
              entity: 'task',
              entityId: 'task-a',
              op: 'update',
              createdAt: now + 1,
            ),
          );

      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work'},
        ]
        ..tasksByList = {'l1': <Map<String, dynamic>>[]}
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      // Both tasks were pushed via patch+move.
      expect(fake.taskPatchCalls, 2);
      expect(fake.taskMoveCalls, 2);

      // B was pushed first (outbox order): it became top, so no previous.
      final moveB = fake.movedTasks.firstWhere((m) => m['taskId'] == 'rb');
      expect(moveB['to'], 'l1');
      expect(moveB['previous'], isNull);

      // A was pushed second: it should come after B (previous=rb).
      final moveA = fake.movedTasks.firstWhere((m) => m['taskId'] == 'ra');
      expect(moveA['to'], 'l1');
      expect(moveA['previous'], 'rb');

      // Pushed payloads do not contain API-limited fake fields.
      for (final p in fake.patchedTasks) {
        final body = p['body'] as Map<String, dynamic>;
        expect(body.containsKey('parent'), isFalse);
        expect(body.containsKey('links'), isFalse);
        expect(body.containsKey('assignmentInfo'), isFalse);
        expect(body.containsKey('recurrence'), isFalse);
      }
      for (final ins in fake.insertedTasks) {
        final body = ins['body'] as Map<String, dynamic>;
        expect(body.containsKey('parent'), isFalse);
        expect(body.containsKey('links'), isFalse);
      }

      // Local rows reflect the move response position and are clean.
      final rows = await (db.select(
        db.tasks,
      )..orderBy([(t) => OrderingTerm.asc(t.sortOrder)])).get();
      final a = rows.firstWhere((t) => t.id == 'task-a');
      final b = rows.firstWhere((t) => t.id == 'task-b');
      expect(a.dirty, false);
      expect(b.dirty, false);
      expect(a.orderPosition, startsWith('moved-'));
      expect(b.orderPosition, startsWith('moved-'));
    });

    test('insert places new task using move(previous) for order', () async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list-local',
              remoteId: const Value('l1'),
              name: 'Work',
              createdAt: now,
              updatedAt: now,
            ),
          );
      // Existing remote task at top.
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-a',
              listId: const Value('list-local'),
              title: const Value('A'),
              remoteId: const Value('ra'),
              sortOrder: const Value(0),
              createdAt: now,
              updatedAt: now,
            ),
          );
      // New local task to be inserted after A.
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-b',
              listId: const Value('list-local'),
              title: const Value('B'),
              sortOrder: const Value(1),
              dirty: const Value(true),
              createdAt: now + 1,
              updatedAt: now + 1,
            ),
          );
      await db
          .into(db.outbox)
          .insert(
            OutboxCompanion.insert(
              id: 'op-new',
              entity: 'task',
              entityId: 'task-b',
              op: 'create',
              createdAt: now,
            ),
          );

      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work'},
        ]
        ..tasksByList = {'l1': <Map<String, dynamic>>[]}
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      expect(fake.taskInsertCalls, 1);
      // After insert, engine moves to apply local order (after A).
      final move = fake.movedTasks.lastWhere((m) => m['taskId'] == 'rt1');
      expect(move['previous'], 'ra');

      final row = await (db.select(
        db.tasks,
      )..where((t) => t.id.equals('task-b'))).getSingle();
      expect(row.remoteId, 'rt1');
      expect(row.orderPosition, startsWith('moved-'));
      expect(row.dirty, false);
    });

    test(
      'delete tombstones: remote deleted task is marked deleted locally',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('A'),
                remoteId: const Value('ra'),
                createdAt: now,
                updatedAt: now,
              ),
            );

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {
            'l1': [
              {
                'id': 'ra',
                'title': 'A',
                'status': 'needsAction',
                'deleted': true,
                'updated': '2026-01-01T00:00:00.000Z',
              },
            ],
          }
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        final row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        expect(row.deletedAt, isNotNull);
      },
    );

    test(
      'insert then failed move persists remoteId and retries move only',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('A'),
                remoteId: const Value('ra'),
                sortOrder: const Value(0),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-b',
                listId: const Value('list-local'),
                title: const Value('B'),
                sortOrder: const Value(1),
                dirty: const Value(true),
                createdAt: now + 1,
                updatedAt: now + 1,
              ),
            );
        await db
            .into(db.outbox)
            .insert(
              OutboxCompanion.insert(
                id: 'op-new',
                entity: 'task',
                entityId: 'task-b',
                op: 'create',
                createdAt: now,
              ),
            );

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {'l1': <Map<String, dynamic>>[]}
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z'
          ..failMoveTimes = 1;
        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        expect(fake.taskInsertCalls, 1);
        expect(fake.taskMoveCalls, 1);
        final interrupted = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-b'))).getSingle();
        expect(interrupted.remoteId, 'rt1');
        expect(interrupted.remoteEtag, 'e-insert-1');
        expect(interrupted.orderPosition, 'prt1');
        expect(interrupted.dirty, isTrue);
        final retryOp = await (db.select(
          db.outbox,
        )..where((o) => o.id.equals('op-new'))).getSingle();
        expect(retryOp.op, 'move');

        await engine.retryFailed('op-new');
        await engine.syncNow();

        // Only a move is retried: no second insert and no redundant patch.
        expect(fake.taskInsertCalls, 1);
        expect(fake.taskPatchCalls, 0);
        expect(fake.taskMoveCalls, 2);
        final settled = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-b'))).getSingle();
        expect(settled.remoteId, 'rt1');
        expect(settled.orderPosition, 'moved-2');
        expect(settled.dirty, isFalse);
        expect(await db.select(db.outbox).get(), isEmpty);
      },
    );

    test(
      'move conflict refetches etag once, retries once, then stays dirty',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('A'),
                remoteId: const Value('ra'),
                remoteEtag: const Value('stale'),
                sortOrder: const Value(0),
                dirty: const Value(true),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.outbox)
            .insert(
              OutboxCompanion.insert(
                id: 'op-order',
                entity: 'task',
                entityId: 'task-a',
                op: 'update',
                createdAt: now,
              ),
            );

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {
            'l1': [
              {'id': 'ra', 'etag': 'fresh-etag', 'position': 'fresh-pos'},
            ],
          }
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z'
          ..failMoveTimes = 2
          ..failMoveStatus = 412;
        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        // One 412 triggers exactly one list refetch and one extra move; the
        // second 412 propagates and keeps the row dirty for a later retry.
        expect(fake.taskPatchCalls, 1);
        expect(fake.taskMoveCalls, 2);
        expect(fake.tasksListCalls, ['l1', 'l1']);
        final conflicted = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        expect(conflicted.remoteEtag, 'fresh-etag');
        expect(conflicted.orderPosition, 'fresh-pos');
        expect(conflicted.dirty, isTrue);
        final failed = await (db.select(
          db.outbox,
        )..where((o) => o.id.equals('op-order'))).getSingle();
        expect(failed.op, 'move');
        expect(failed.nextTryAt, isNotNull);

        fake.failMoveTimes = 2;
        await engine.retryFailed('op-order');
        await engine.syncNow();
        expect(fake.taskMoveCalls, 4);
        expect(fake.taskPatchCalls, 1);
        final stillDirty = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        expect(stillDirty.dirty, isTrue);
      },
    );

    test('pull decodes -pN priority marker from Google task title', () async {
      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work'},
        ]
        ..tasksByList = {
          'l1': [
            {
              'id': 't1',
              'title': 'Buy milk -p2',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:00.000Z',
            },
            {
              'id': 't2',
              'title': 'No priority',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:01.000Z',
            },
            {
              'id': 't3',
              'title': '-p1',
              'status': 'needsAction',
              'updated': '2026-01-01T00:00:02.000Z',
            },
          ],
        }
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      final rows = await (db.select(
        db.tasks,
      )..orderBy([(t) => OrderingTerm.asc(t.remoteId)])).get();
      expect(rows.length, 3);
      final t1 = rows.firstWhere((t) => t.remoteId == 't1');
      expect(t1.title, 'Buy milk');
      expect(t1.priority, 3); // P2 visual => stored 3
      final t2 = rows.firstWhere((t) => t.remoteId == 't2');
      expect(t2.title, 'No priority');
      expect(t2.priority, 0);
      final t3 = rows.firstWhere((t) => t.remoteId == 't3');
      expect(t3.title, '');
      expect(t3.priority, 4); // P1 visual => stored 4
    });

    test('push encodes local priority as -pN marker in Google title', () async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list-local',
              remoteId: const Value('l1'),
              name: 'Work',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-a',
              listId: const Value('list-local'),
              title: const Value('Ship it'),
              priority: const Value(4),
              sortOrder: const Value(0),
              dirty: const Value(true),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-b',
              listId: const Value('list-local'),
              title: const Value('Later'),
              priority: const Value(1),
              sortOrder: const Value(1),
              dirty: const Value(true),
              createdAt: now + 1,
              updatedAt: now + 1,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task-c',
              listId: const Value('list-local'),
              title: const Value('No prio'),
              priority: const Value(0),
              sortOrder: const Value(2),
              dirty: const Value(true),
              createdAt: now + 2,
              updatedAt: now + 2,
            ),
          );
      for (final id in ['task-a', 'task-b', 'task-c']) {
        await db
            .into(db.outbox)
            .insert(
              OutboxCompanion.insert(
                id: 'op-$id',
                entity: 'task',
                entityId: id,
                op: 'create',
                createdAt: now,
              ),
            );
      }

      final fake = FakeTasksGoogle()
        ..taskListsResult = [
          {'id': 'l1', 'title': 'Work'},
        ]
        ..tasksByList = {'l1': <Map<String, dynamic>>[]}
        ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

      final engine = SyncEngine(db, clientFactory: () => fake);
      await engine.syncNow();

      expect(fake.insertedTasks, hasLength(3));
      final byId = {
        for (final row in fake.insertedTasks)
          (row['body'] as Map<String, dynamic>)['title'] as String: row,
      };
      expect(byId.containsKey('Ship it -p1'), isTrue);
      expect(byId.containsKey('Later -p4'), isTrue);
      expect(byId.containsKey('No prio'), isTrue);
      // No marker leaked into notes.
      for (final row in fake.insertedTasks) {
        final body = row['body'] as Map<String, dynamic>;
        expect((body['notes'] as String?)?.contains('-p'), isNot(true));
      }
    });

    test(
      'pull updates priority from remote marker and clears when marker removed',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('A'),
                priority: const Value(4),
                remoteId: const Value('ra'),
                createdAt: now,
                updatedAt: now,
              ),
            );

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {
            'l1': [
              {
                'id': 'ra',
                'title': 'A -p3',
                'status': 'needsAction',
                'updated': '2026-01-01T00:00:00.000Z',
              },
            ],
          }
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        var row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        expect(row.title, 'A');
        expect(row.priority, 2); // P3 visual => stored 2
        expect(row.dirty, isFalse);

        // Remote removes marker -> local priority cleared (not dirty locally).
        fake
          ..tasksByList = {
            'l1': [
              {
                'id': 'ra',
                'title': 'A renamed',
                'status': 'needsAction',
                'updated': '2026-01-01T00:00:01.000Z',
              },
            ],
          }
          ..nextUpdatedMin = '2026-01-01T02:00:00.000Z';
        await engine.syncNow();

        row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        expect(row.title, 'A renamed');
        expect(row.priority, 0);
        expect(row.dirty, isFalse);
      },
    );

    test(
      'dirty local priority is preserved when pull sees remote change',
      () async {
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        await db
            .into(db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: 'list-local',
                remoteId: const Value('l1'),
                name: 'Work',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 'task-a',
                listId: const Value('list-local'),
                title: const Value('Local title'),
                priority: const Value(4),
                remoteId: const Value('ra'),
                dirty: const Value(true),
                createdAt: now,
                updatedAt: now,
              ),
            );

        final fake = FakeTasksGoogle()
          ..taskListsResult = [
            {'id': 'l1', 'title': 'Work'},
          ]
          ..tasksByList = {
            'l1': [
              {
                'id': 'ra',
                'title': 'Remote title -p4',
                'status': 'needsAction',
                'updated': '2026-01-01T00:00:00.000Z',
              },
            ],
          }
          ..nextUpdatedMin = '2026-01-01T01:00:00.000Z';

        final engine = SyncEngine(db, clientFactory: () => fake);
        await engine.syncNow();

        final row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals('task-a'))).getSingle();
        // Local dirty wins: title and priority preserved, marker not leaked.
        expect(row.title, 'Local title');
        expect(row.priority, 4);
        expect(row.dirty, isTrue);
      },
    );

    test(
      'mapper encode/decode round-trips priority without leaking marker',
      () {
        expect(encodeGoogleTaskTitle('Buy milk', 3), 'Buy milk -p2');
        expect(encodeGoogleTaskTitle('Buy milk', 0), 'Buy milk');
        expect(
          encodeGoogleTaskTitle('  Buy milk -p2  '.trim(), 4),
          'Buy milk -p1',
        );
        expect(decodeGoogleTaskTitle('Buy milk -p2'), (
          title: 'Buy milk',
          priority: 3,
        ));
        expect(decodeGoogleTaskTitle('Buy milk'), (
          title: 'Buy milk',
          priority: 0,
        ));
        expect(decodeGoogleTaskTitle('Buy milk -P1'), (
          title: 'Buy milk',
          priority: 4,
        ));
        expect(decodeGoogleTaskTitle(null), (title: '', priority: 0));

        final encoded = encodeGoogleTaskTitle('Task', 2);
        final decoded = decodeGoogleTaskTitle(encoded);
        expect(decoded.title, 'Task');
        expect(decoded.priority, 2);
        expect(decoded.title.contains('-p'), isFalse);
      },
    );
  });
}
