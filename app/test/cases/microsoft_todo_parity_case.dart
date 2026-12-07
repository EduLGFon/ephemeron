import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';

import '../support/fake_graph_server.dart';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late FakeGraphServer server;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = FakeGraphServer(withOneNoteFixtures: false);
  });

  tearDown(() async {
    await db.close();
  });

  test('checklist round-trip and order', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'checklistItems': [
          {
            'id': 'c2',
            'displayName': 'Second',
            'isChecked': false,
            'sortOrder': 2,
          },
          {
            'id': 'c1',
            'displayName': 'First',
            'isChecked': true,
            'sortOrder': 1,
          },
        ],
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final items = await (db.select(db.taskChecklistItems)).get();
    expect(items.length, 2);
    final first = items.firstWhere((e) => e.remoteId == 'c1');
    expect(first.displayName, 'First');
    expect(first.isChecked, isTrue);
    expect(first.sortOrder, 1);
    // idempotent
    await engine.syncNow();
    final items2 = await (db.select(db.taskChecklistItems)).get();
    expect(items2.length, 2);
  });

  test('attachment reference round-trip', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'attachments': [
          {
            'id': 'a1',
            'name': 'spec.txt',
            'contentType': 'text/plain',
            'size': 42,
            'url': 'https://x/spec.txt',
          },
        ],
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final atts = await (db.select(db.taskAttachments)).get();
    expect(atts.length, 1);
    expect(atts.first.name, 'spec.txt');
    expect(atts.first.contentType, 'text/plain');
    expect(atts.first.size, 42);
    expect(atts.first.url, 'https://x/spec.txt');
    expect(atts.first.provider, 'microsoft');
  });

  test('category tag upsert without duplicating local tags', () async {
    // local tag named work (source null)
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(
            id: 'localwork',
            name: 'work',
            createdAt: now,
            updatedAt: now,
          ),
        );
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'categories': ['Work'],
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final tags = await (db.select(db.tags)).get();
    // local tag still there
    expect(tags.where((t) => t.id == 'localwork').length, 1);
    // microsoft tag created
    final msTags = tags.where((t) => t.source == 'microsoft').toList();
    expect(msTags.length, 1);
    expect(msTags.first.remoteId, 'Work');
    // task linked to microsoft tag
    final task = await (db.select(db.tasks)).getSingle();
    final links = await (db.select(
      db.taskTags,
    )..where((tt) => tt.taskId.equals(task.id))).get();
    expect(links.length, 1);
    expect(links.first.tagId, msTags.first.id);
  });

  test('recurrence round-trip preserving unknown fields', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'recurrence': {
          'pattern': {'type': 'daily', 'interval': 1},
          'range': {'type': 'noEnd'},
          'unknownField': 42,
        },
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final task = await (db.select(db.tasks)).getSingle();
    expect(task.remoteRecurrenceJson, contains('unknownField'));
    expect(task.rrule, 'FREQ=DAILY');
  });

  test('reminder start bodyContentType', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'body': {'content': 'hello', 'contentType': 'html'},
        'isReminderOn': true,
        'reminderDateTime': {
          'dateTime': '2026-01-01T10:00:00',
          'timeZone': 'UTC',
        },
        'startDateTime': {'dateTime': '2026-01-02T09:00:00', 'timeZone': 'UTC'},
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final task = await (db.select(db.tasks)).getSingle();
    expect(task.bodyContentType, 'html');
    expect(task.notes, 'hello');
    expect(task.reminders, '[1380]');
    expect(task.startDate, '2026-01-02');
    expect(task.plannedDate, '2026-01-02');
    expect(task.plannedStart, '2026-01-02T09:00');
  });

  test('ordering and shared-list detection', () async {
    server.todoLists = [
      const MsTodoList(id: 'l1', displayName: 'First', isShared: false),
      const MsTodoList(id: 'l2', displayName: 'Shared', isShared: true),
    ];
    server.todoTasks['l1'] = [];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    final lists = await (db.select(db.taskLists)).get();
    expect(lists.length, 1);
    expect(lists.first.name, 'First');
    expect(lists.first.sortOrder, 0);
  });

  test('repeated pull idempotent', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task'}),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    await engine.syncNow();
    final tasks = await (db.select(db.tasks)).get();
    expect(tasks.length, 1);
  });

  test('stale checklist items removed when absent from response', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'checklistItems': [
          {'id': 'c1', 'displayName': 'One'},
        ],
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    // second pull without checklistItems key -> leave existing (presence-aware)
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task'}),
    ];
    await engine.syncNow();
    final items = await (db.select(db.taskChecklistItems)).get();
    expect(items.length, 1);
    // with empty list present -> remove
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task', 'checklistItems': []}),
    ];
    await engine.syncNow();
    final items2 = await (db.select(db.taskChecklistItems)).get();
    expect(items2.length, 0);
  });

  test('absent reminder/start pull keeps local values and presence', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'startDateTime': {'dateTime': '2026-01-02T09:00:00', 'timeZone': 'UTC'},
        'isReminderOn': true,
        'reminderDateTime': {
          'dateTime': '2026-01-02T08:45:00',
          'timeZone': 'UTC',
        },
        'recurrence': {
          'pattern': {'type': 'daily', 'interval': 1},
          'range': {'type': 'noEnd'},
        },
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    var task = await (db.select(db.tasks)).getSingle();
    expect(task.reminders, '[15]');
    expect(task.startDate, '2026-01-02');
    expect(task.rrule, 'FREQ=DAILY');

    // A partial response omits reminder, start and recurrence entirely.
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task'}),
    ];
    await engine.syncNow();
    task = await (db.select(db.tasks)).getSingle();
    expect(task.reminders, '[15]');
    expect(task.startDate, '2026-01-02');
    expect(task.rrule, 'FREQ=DAILY');
    expect(task.remoteRecurrenceJson, contains('"startDateTime":true'));
    expect(task.remoteRecurrenceJson, contains('"reminder":true'));
    expect(task.remoteRecurrenceJson, contains('"recurrence":true'));
    expect(task.remoteRecurrenceJson, contains('daily'));
  });

  test('isReminderOn false does not wipe local reminder offsets', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'startDateTime': {'dateTime': '2026-01-02T09:00:00', 'timeZone': 'UTC'},
        'isReminderOn': true,
        'reminderDateTime': {
          'dateTime': '2026-01-02T08:45:00',
          'timeZone': 'UTC',
        },
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    var task = await (db.select(db.tasks)).getSingle();
    expect(task.reminders, '[15]');

    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task', 'isReminderOn': false}),
    ];
    await engine.syncNow();
    task = await (db.select(db.tasks)).getSingle();
    expect(task.reminders, '[15]');
    expect(task.remoteRecurrenceJson, contains('"reminder":false'));
  });

  test('category/checklist presence survives absent pull and clear', () async {
    server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({
        'id': 't1',
        'title': 'Task',
        'categories': ['Work'],
        'checklistItems': [
          {
            'id': 'c1',
            'displayName': 'One',
            'isChecked': false,
            'sortOrder': 1,
          },
        ],
      }),
    ];
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    var task = await (db.select(db.tasks)).getSingle();
    expect(task.remoteRecurrenceJson, contains('"categories":true'));
    expect(task.remoteRecurrenceJson, contains('"checklistItems":true'));

    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task'}),
    ];
    await engine.syncNow();
    task = await (db.select(db.tasks)).getSingle();
    expect(task.remoteRecurrenceJson, contains('"categories":true'));
    expect(task.remoteRecurrenceJson, contains('"checklistItems":true'));
    expect((await (db.select(db.taskChecklistItems)).get()).length, 1);

    Map<String, dynamic>? patchBody;
    server.on('PATCH', '/me/todo/lists/l1/tasks/t1', (req) {
      patchBody = req.body;
      return <String, dynamic>{'eTag': 'etag'};
    });
    await (db.delete(db.taskChecklistItems)).go();
    await (db.delete(db.taskTags)).go();
    await TaskRepository(db).updateTask(task.id, title: 'Edited');
    await engine.syncNow();
    expect(patchBody, isNotNull);
    expect(patchBody!['categories'], isEmpty);
    expect(patchBody!['checklistItems'], isEmpty);
  });

  test('push omits body start and reminders when never imported', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.taskLists)
        .insert(
          TaskListsCompanion.insert(
            id: 'l1',
            name: 'L',
            remoteId: const Value('rl1'),
            microsoftAccount: const Value('acct@example.com'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.tasks)
        .insert(
          TasksCompanion.insert(
            id: 't1',
            listId: const Value('l1'),
            title: const Value('Task'),
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('rt1'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    server.todoLists = [const MsTodoList(id: 'rl1', displayName: 'L')];
    server.todoTasks['rl1'] = [
      MsTodoTask.fromMap({'id': 'rt1', 'title': 'Edited'}),
    ];
    Map<String, dynamic>? patchBody;
    server.on('PATCH', '/me/todo/lists/rl1/tasks/rt1', (req) {
      patchBody = req.body;
      return <String, dynamic>{'eTag': 'etag'};
    });
    await TaskRepository(db).updateTask('t1', title: 'Edited');
    final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
    await engine.syncNow();
    expect(patchBody, isNotNull);
    final pushed = patchBody!;
    expect(pushed.containsKey('body'), isFalse);
    expect(pushed.containsKey('startDateTime'), isFalse);
    expect(pushed.containsKey('isReminderOn'), isFalse);
    expect(pushed.containsKey('reminderDateTime'), isFalse);
  });
}
