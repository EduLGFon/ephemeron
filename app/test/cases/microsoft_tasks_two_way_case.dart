import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeMsGraph implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  List<MsCalendar> calendars = [];
  List<MsTodoList> lists = [];
  Map<String, List<MsTodoTask>> tasksByList = {};
  final List<Map<String, dynamic>> requests = [];
  Future<Map<String, dynamic>> Function(
    String method,
    String path,
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  )?
  responder;

  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');

  @override
  Future<List<MsCalendar>> listCalendars() async => calendars;

  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => const [];

  @override
  Future<List<MsTodoList>> listTodoLists() async => lists;

  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async =>
      tasksByList[listId] ?? const [];

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    requests.add({
      'method': method,
      'path': path,
      'body': body,
      'headers': headers,
    });
    if (responder != null) {
      return responder!(method, path, body, headers);
    }
    if (method == 'DELETE') return <String, dynamic>{};
    return <String, dynamic>{};
  }

  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async => '';
}

int _now() => DateTime.now().millisecondsSinceEpoch;

void main() {
  group('microsoft tasks two-way', () {
    test('stamps microsoftAccount from owning list on create', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'MS List',
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final repo = TaskRepository(db);
      final id = await repo.createTask(title: 'T', listId: 'l1');
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals(id))).getSingle();
      expect(t.microsoftAccount, 'acct@example.com');
    });

    test('pushes a new local list to Graph', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'Pushed list')]
        ..responder = (m, p, b, h) async {
          if (m == 'POST' && p == '/me/todo/lists') {
            return {'id': 'rl1', 'eTag': 'letag'};
          }
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      final listId = await repo.createList('My List');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final list = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals(listId))).getSingle();
      expect(list.remoteId, 'rl1');
      expect(list.dirty, false);
      expect(
        client.requests.any(
          (r) => r['method'] == 'POST' && r['path'] == '/me/todo/lists',
        ),
        isTrue,
      );
    });

    test('pushes a new task to Graph', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Local task')],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'POST' && p == '/me/todo/lists') {
            return {'id': 'rl1', 'eTag': 'letag'};
          }
          if (m == 'POST' && p == '/me/todo/lists/rl1/tasks') {
            return {'id': 'rt1', 'eTag': 'etag1'};
          }
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      final taskId = await repo.createTask(
        title: 'Local task',
        listId: 'l1',
        priority: 4,
      );
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals(taskId))).getSingle();
      expect(t.remoteId, 'rt1');
      expect(t.dirty, false);
      expect(t.remoteEtag, 'etag1');
    });

    test('pushes a task update', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Old'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              remoteEtag: const Value('old'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Updated')],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'PATCH') return {'eTag': 'newetag'};
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      await repo.updateTask('t1', title: 'Updated');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals('t1'))).getSingle();
      expect(t.title, 'Updated');
      expect(t.dirty, false);
      expect(t.remoteEtag, 'newetag');
    });

    test('pushes task completion', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Do thing'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [
            const MsTodoTask(
              id: 'rt1',
              title: 'Do thing',
              status: 'completed',
              completedDateTime: MsDateTimeTimeZone(
                dateTime: '2026-01-01T00:00:00',
                timeZone: 'UTC',
              ),
            ),
          ],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'PATCH') return {'eTag': 'etag2'};
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      await repo.completeTask('t1');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final req = client.requests.firstWhere((r) => r['method'] == 'PATCH');
      final body = req['body'] as Map<String, dynamic>;
      expect(body['status'], 'completed');
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals('t1'))).getSingle();
      expect(t.completedAt, isNotNull);
      expect(t.dirty, false);
    });

    test('pushes task deletion', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Trash me'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {'rl1': <MsTodoTask>[]}
        ..responder = (m, p, b, h) async {
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      await repo.softDeleteTasks(['t1']);
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      expect(
        client.requests.any(
          (r) =>
              r['method'] == 'DELETE' &&
              (r['path'] as String).contains('/tasks/rt1'),
        ),
        isTrue,
      );
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals('t1'))).getSingle();
      expect(t.remoteId, isNull);
      expect(t.dirty, false);
      expect(t.deletedAt, isNotNull);
    });

    test('pull skips dirty rows', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Local dirty'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              dirty: const Value(true),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Remote changed')],
        };
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals('t1'))).getSingle();
      expect(t.title, 'Local dirty');
    });

    test('auth failure sets authFailure', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Needs push'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Needs push')],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'PATCH') {
            throw MicrosoftGraphException(401, 'unauth');
          }
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      await repo.updateTask('t1', title: 'Changed');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      final result = await engine.syncNow();
      expect(result.authFailure, isTrue);
      expect((await db.select(db.outbox).get()), isNotEmpty);
    });

    test('retries on 412 conflict', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'L',
              remoteId: const Value('rl1'),
              microsoftAccount: const Value('acct@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't1',
              listId: const Value('l1'),
              title: const Value('Conflict'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              remoteEtag: const Value('old'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      var patchCalls = 0;
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'L')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Conflict')],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'PATCH') {
            patchCalls++;
            if (patchCalls == 1) {
              throw MicrosoftGraphException(412, 'conflict');
            }
            return {'eTag': 'final'};
          }
          if (m == 'GET') {
            return {'eTag': 'fresh'};
          }
          return <String, dynamic>{};
        };
      final repo = TaskRepository(db);
      await repo.updateTask('t1', title: 'Conflict edited');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals('t1'))).getSingle();
      expect(t.dirty, false);
      expect(t.remoteEtag, 'final');
    });
    test('does not push google-backed rows to Graph', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'l1',
              name: 'Google List',
              googleAccount: const Value('google@example.com'),
              createdAt: _now(),
              updatedAt: _now(),
            ),
          );
      final client = FakeMsGraph()..lists = const [];
      final repo = TaskRepository(db);
      await repo.createTask(title: 'Google task', listId: 'l1');
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      expect(
        client.requests.any((r) => (r['path'] as String).contains('/tasks')),
        isFalse,
      );
      expect(await db.select(db.outbox).get(), isNotEmpty);
    });

    test('pushes local-only rows to Graph', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = TaskRepository(db);
      final listId = await repo.createList('Local List');
      final client = FakeMsGraph()
        ..lists = [const MsTodoList(id: 'rl1', displayName: 'Local List')]
        ..tasksByList = {
          'rl1': [const MsTodoTask(id: 'rt1', title: 'Local task')],
        }
        ..responder = (m, p, b, h) async {
          if (m == 'POST' && p == '/me/todo/lists') {
            return {'id': 'rl1', 'eTag': 'letag'};
          }
          if (m == 'POST' && p == '/me/todo/lists/rl1/tasks') {
            return {'id': 'rt1', 'eTag': 'etag1'};
          }
          return <String, dynamic>{};
        };
      final taskId = await repo.createTask(title: 'Local task', listId: listId);
      final engine = MicrosoftSyncEngine(db, client, 'acct@example.com');
      await engine.syncNow();
      final t = await (db.select(
        db.tasks,
      )..where((x) => x.id.equals(taskId))).getSingle();
      expect(t.remoteId, 'rt1');
    });
  });
}
