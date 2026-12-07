import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_sync_engine.dart';

import '../support/fake_graph_server.dart';

import 'package:flutter_test/flutter_test.dart';

// plannedStart/plannedDate are local wall time. Derive expectations from a
// known UTC instant so the assertions hold in any device timezone.
String _localDateIso(DateTime utc) {
  final l = utc.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year.toString().padLeft(4, '0')}-${two(l.month)}-${two(l.day)}';
}

String _localMinuteIso(DateTime utc) {
  final l = utc.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${_localDateIso(utc)}T${two(l.hour)}:${two(l.minute)}';
}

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

    // Explicit remote removal clears both the raw payload and local rule.
    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task', 'recurrence': null}),
    ];
    await engine.syncNow();
    final updated = await (db.select(db.tasks)).getSingle();
    expect(updated.rrule, isNull);
    expect(updated.remoteRecurrenceJson, contains('"recurrence":false'));
  });

  test('reminder start bodyContentType', () async {
    final startUtc = DateTime.utc(2026, 1, 2, 9, 0);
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
    expect(task.plannedDate, _localDateIso(startUtc));
    expect(task.plannedStart, _localMinuteIso(startUtc));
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

  test(
    'start pull and push round-trip the same UTC instant in any timezone',
    () async {
      final startUtc = DateTime.utc(2026, 1, 11, 9, 0);
      server.todoLists = [const MsTodoList(id: 'l1', displayName: 'List')];
      server.todoTasks['l1'] = [
        MsTodoTask.fromMap({
          'id': 't1',
          'title': 'Task',
          'startDateTime': {
            'dateTime': '2026-01-11T09:00:00',
            'timeZone': 'UTC',
          },
        }),
      ];
      final engine = MicrosoftSyncEngine(db, server, 'acct@example.com');
      await engine.syncNow();
      final task = await (db.select(db.tasks)).getSingle();
      expect(task.plannedDate, _localDateIso(startUtc));
      expect(task.plannedStart, _localMinuteIso(startUtc));

      Map<String, dynamic>? patchBody;
      server.on('PATCH', '/me/todo/lists/l1/tasks/t1', (req) {
        patchBody = req.body;
        return <String, dynamic>{'eTag': 'etag'};
      });
      await TaskRepository(db).updateTask(task.id, title: 'Edited');
      final push = await MicrosoftTaskPushEngine.pushPending(
        db,
        server,
        'acct@example.com',
      );
      expect(push.pushed, 1);
      expect(patchBody, isNotNull);
      expect(patchBody!['startDateTime'], {
        'dateTime': '2026-01-11T09:00:00',
        'timeZone': 'UTC',
      });
    },
  );

  test(
    'push payload maps fields and gates category/checklist clears',
    () async {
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
              notes: const Value('hello'),
              priority: const Value(4),
              dueDate: const Value('2026-01-05'),
              dueTime: const Value(540),
              plannedStart: Value(
                _localMinuteIso(DateTime.utc(2026, 1, 2, 9, 0)),
              ),
              bodyContentType: const Value('html'),
              microsoftAccount: const Value('acct@example.com'),
              remoteId: const Value('rt1'),
              remoteEtag: const Value('old'),
              remoteRecurrenceJson: const Value(
                '{"recurrence":null,"presence":{"categories":true,"checklistItems":true,"startDateTime":true,"bodyContentType":true,"reminder":false}}',
              ),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(
              id: 'mstag',
              name: 'work',
              source: const Value('microsoft'),
              remoteId: const Value('Work'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.taskTags)
          .insert(TaskTagsCompanion.insert(taskId: 't1', tagId: 'mstag'));
      await db
          .into(db.taskChecklistItems)
          .insert(
            TaskChecklistItemsCompanion.insert(
              id: 'c1',
              taskId: 't1',
              remoteId: const Value('rc1'),
              displayName: const Value('One'),
              isChecked: const Value(false),
              sortOrder: const Value(1),
              updatedAt: now,
            ),
          );
      final bodies = <Map<String, dynamic>>[];
      final matchHeaders = <String?>[];
      server.on('PATCH', '/me/todo/lists/rl1/tasks/rt1', (req) {
        bodies.add(req.body ?? <String, dynamic>{});
        matchHeaders.add(req.headers?['If-Match']);
        return <String, dynamic>{'eTag': 'etag1'};
      });
      await TaskRepository(db).updateTask('t1', title: 'Edited');
      var push = await MicrosoftTaskPushEngine.pushPending(
        db,
        server,
        'acct@example.com',
      );
      expect(push.pushed, 1);
      expect(bodies, hasLength(1));
      expect(matchHeaders.first, 'old');
      final first = bodies.single;
      expect(first['title'], 'Edited');
      expect(first['importance'], 'high');
      expect(first['dueDateTime'], {
        'dateTime': '2026-01-05T09:00:00',
        'timeZone': 'UTC',
      });
      expect(first['startDateTime'], {
        'dateTime': '2026-01-02T09:00:00',
        'timeZone': 'UTC',
      });
      expect(first['body'], {'contentType': 'html', 'content': 'hello'});
      expect(first['categories'], ['Work']);
      expect(first['checklistItems'], [
        {'displayName': 'One', 'isChecked': false},
      ]);

      // Presence false means Graph never had these fields: no phantom clears.
      await (db.delete(db.taskTags)).go();
      await (db.delete(db.taskChecklistItems)).go();
      await (db.update(db.tasks)..where((t) => t.id.equals('t1'))).write(
        const TasksCompanion(
          remoteRecurrenceJson: Value(
            '{"recurrence":null,"presence":{"categories":false,"checklistItems":false,"startDateTime":true,"bodyContentType":true,"reminder":false}}',
          ),
        ),
      );
      await TaskRepository(db).updateTask('t1', title: 'Edited again');
      push = await MicrosoftTaskPushEngine.pushPending(
        db,
        server,
        'acct@example.com',
      );
      expect(push.pushed, 1);
      expect(bodies, hasLength(2));
      expect(bodies.last.containsKey('categories'), isFalse);
      expect(bodies.last.containsKey('checklistItems'), isFalse);

      // Presence true with no local rows means the remote fields were cleared.
      await (db.update(db.tasks)..where((t) => t.id.equals('t1'))).write(
        const TasksCompanion(
          remoteRecurrenceJson: Value(
            '{"recurrence":null,"presence":{"categories":true,"checklistItems":true,"startDateTime":true,"bodyContentType":true,"reminder":false}}',
          ),
        ),
      );
      await TaskRepository(db).updateTask('t1', title: 'Cleared');
      await MicrosoftTaskPushEngine.pushPending(db, server, 'acct@example.com');
      expect(bodies, hasLength(3));
      expect(bodies.last['categories'], isEmpty);
      expect(bodies.last['checklistItems'], isEmpty);
    },
  );

  test('task push retries once after 412 with refetched etag', () async {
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
            title: const Value('Conflict'),
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('rt1'),
            remoteEtag: const Value('old'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    const path = '/me/todo/lists/rl1/tasks/rt1';
    final matchHeaders = <String?>[];
    server.scriptStatus('PATCH', path, 412);
    server.on('GET', path, (req) => <String, dynamic>{'eTag': 'fresh'});
    server.on('PATCH', path, (req) {
      matchHeaders.add(req.headers?['If-Match']);
      return <String, dynamic>{'eTag': 'final'};
    });
    await TaskRepository(db).updateTask('t1', title: 'Conflict edited');
    final push = await MicrosoftTaskPushEngine.pushPending(
      db,
      server,
      'acct@example.com',
    );
    expect(push.pushed, 1);
    expect(push.retriedConflicts, 1);
    expect(matchHeaders, ['fresh']);
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals('t1'))).getSingle();
    expect(task.remoteEtag, 'final');
    expect(task.dirty, isFalse);
    expect(await (db.select(db.outbox)).get(), isEmpty);
  });

  test('task update push converges on 404 gone', () async {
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
            title: const Value('Gone'),
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('rt1'),
            remoteEtag: const Value('old'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    server.scriptStatus('PATCH', '/me/todo/lists/rl1/tasks/rt1', 404);
    await TaskRepository(db).updateTask('t1', title: 'Gone edited');
    final push = await MicrosoftTaskPushEngine.pushPending(
      db,
      server,
      'acct@example.com',
    );
    expect(push.pushed, 1);
    expect(await (db.select(db.outbox)).get(), isEmpty);
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals('t1'))).getSingle();
    expect(task.dirty, isFalse);
    expect(task.deletedAt, isNull);
  });

  test('task delete push converges on 404 gone', () async {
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
            title: const Value('Gone'),
            microsoftAccount: const Value('acct@example.com'),
            remoteId: const Value('rt1'),
            remoteEtag: const Value('old'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    server.scriptStatus('DELETE', '/me/todo/lists/rl1/tasks/rt1', 404);
    await TaskRepository(db).softDeleteTasks(['t1']);
    final push = await MicrosoftTaskPushEngine.pushPending(
      db,
      server,
      'acct@example.com',
    );
    expect(push.pushed, 1);
    expect(await (db.select(db.outbox)).get(), isEmpty);
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals('t1'))).getSingle();
    expect(task.deletedAt, isNotNull);
    expect(task.remoteId, isNull);
    expect(task.remoteEtag, isNull);
    expect(task.dirty, isFalse);
  });

  test('explicit empty categories clear imported task tags', () async {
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
    final task = await (db.select(db.tasks)).getSingle();
    expect(
      await (db.select(
        db.taskTags,
      )..where((tt) => tt.taskId.equals(task.id))).get(),
      hasLength(1),
    );

    server.todoTasks['l1'] = [
      MsTodoTask.fromMap({'id': 't1', 'title': 'Task', 'categories': []}),
    ];
    await engine.syncNow();
    expect(
      await (db.select(
        db.taskTags,
      )..where((tt) => tt.taskId.equals(task.id))).get(),
      isEmpty,
    );
    final updated = await (db.select(db.tasks)).getSingle();
    expect(updated.remoteRecurrenceJson, contains('"categories":false'));
  });
}
