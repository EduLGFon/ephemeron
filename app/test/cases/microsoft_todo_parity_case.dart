import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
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
    expect(task.reminders, '2026-01-01T10:00:00.000Z');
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
}
