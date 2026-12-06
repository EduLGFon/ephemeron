import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart';

import '../support/test_fixtures.dart';

// v19 -> v20 is the single cloud-parity migration. It is additive only: new
// nullable/defaulted columns and new tables. These tests build a real v19
// sqlite file, upgrade it, and check that seeded rows and old columns survive.

Future<Set<String>> _columns(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA table_info($table)').get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

Future<Set<String>> _tableNames(AppDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
      .get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

Future<void> _seedCloudParityRows(AppDatabase db) async {
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal-cloud',
          name: 'Cloud calendar',
          createdAt: 1000,
          updatedAt: 2000,
          defaultRemindersJson: const Value(
            '[{"method":"popup","minutes":10}]',
          ),
          timeZone: const Value('Europe/Lisbon'),
          workingHoursJson: const Value('{"days":[]}'),
          calendarGroup: const Value('group-1'),
        ),
      );

  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: 'ev-cloud',
          calendarId: 'cal-cloud',
          createdAt: 3000,
          updatedAt: 4000,
          title: const Value('Cloud event'),
          showAs: const Value('oof'),
          eventType: const Value('outOfOffice'),
          conferenceJson: const Value('{"entryPoints":[]}'),
          guestPermissionsJson: const Value('{"guestsCanModify":true}'),
          extendedPropertiesJson: const Value('{"private":{"k":"v"}}'),
          organizerJson: const Value('{"email":"owner@example.com"}'),
          sourceJson: const Value('{"title":"web"}'),
          createdUtc: const Value(100),
          updatedUtc: const Value(200),
        ),
      );

  await db
      .into(db.eventAttachments)
      .insert(
        EventAttachmentsCompanion.insert(
          id: 'ea-cloud',
          eventId: 'ev-cloud',
          createdAt: 5000,
          remoteId: const Value('drive-1'),
          name: const Value('agenda.pdf'),
          mime: const Value('application/pdf'),
          size: const Value(1234),
          url: const Value('https://drive.example/agenda.pdf'),
          provider: const Value('google'),
          etag: const Value('"etag-ea"'),
        ),
      );

  await db
      .into(db.taskLists)
      .insert(
        TaskListsCompanion.insert(
          id: 'tl-cloud',
          name: 'Cloud list',
          createdAt: 1,
          updatedAt: 2,
          color: const Value('#00ff00'),
          sortOrder: const Value(7),
          isHidden: const Value(true),
        ),
      );

  await db
      .into(db.tasks)
      .insert(
        TasksCompanion.insert(
          id: 'tk-cloud',
          listId: const Value('tl-cloud'),
          createdAt: 1,
          updatedAt: 2,
          title: const Value('Cloud task'),
          startDate: const Value('2026-01-02'),
          orderPosition: const Value('base64-position'),
          bodyContentType: const Value('html'),
          remoteRecurrenceJson: const Value('{"pattern":{}}'),
        ),
      );

  await db
      .into(db.taskChecklistItems)
      .insert(
        TaskChecklistItemsCompanion.insert(
          id: 'ci-cloud',
          taskId: 'tk-cloud',
          updatedAt: 10,
          remoteId: const Value('ci-r'),
          displayName: const Value('Subtask'),
          isChecked: const Value(true),
          sortOrder: const Value(2),
        ),
      );

  await db
      .into(db.taskAttachments)
      .insert(
        TaskAttachmentsCompanion.insert(
          id: 'ta-cloud',
          taskId: 'tk-cloud',
          remoteId: const Value('res-1'),
          name: const Value('spec.txt'),
          contentType: const Value('text/plain'),
          size: const Value(42),
          url: const Value('https://example/spec.txt'),
          provider: const Value('microsoft'),
          etag: const Value('"etag-ta"'),
        ),
      );

  await db
      .into(db.tags)
      .insert(
        TagsCompanion.insert(
          id: 'tag-remote',
          name: 'Remote category',
          createdAt: 1,
          updatedAt: 2,
          source: const Value('microsoft'),
          remoteId: const Value('cat-1'),
        ),
      );

  await db
      .into(db.attachments)
      .insert(
        AttachmentsCompanion.insert(
          id: 'att-cloud',
          ownerType: 'note',
          ownerId: 'note-cloud',
          path: '/tmp/att-cloud',
          createdAt: 1,
          mime: const Value('image/png'),
          size: const Value(9),
          hash: const Value('abc'),
        ),
      );

  await db
      .into(db.oneNoteNotebooks)
      .insert(
        OneNoteNotebooksCompanion.insert(
          id: 'nb-cloud',
          account: 'user@example.com',
          remoteId: 'nb-r',
          displayName: const Value('Ephemeron'),
          isSelected: const Value(true),
          isDefault: const Value(true),
          createdUtc: const Value(1),
          modifiedUtc: const Value(2),
          etag: const Value('"nb-etag"'),
          lastSyncedUtc: const Value(3),
        ),
      );

  await db
      .into(db.oneNoteSections)
      .insert(
        OneNoteSectionsCompanion.insert(
          id: 'sec-cloud',
          account: 'user@example.com',
          notebookId: 'nb-cloud',
          remoteId: 'sec-r',
          displayName: const Value('Projects'),
          parentGroupId: const Value('grp-1'),
          isSectionGroup: const Value(false),
          localFolderId: const Value('folder-1'),
          etag: const Value('"sec-etag"'),
          lastSyncedUtc: const Value(4),
        ),
      );

  await db
      .into(db.oneNotePages)
      .insert(
        OneNotePagesCompanion.insert(
          id: 'pg-cloud',
          account: 'user@example.com',
          notebookId: 'nb-cloud',
          sectionId: 'sec-cloud',
          remoteId: 'pg-r',
          level: const Value(2),
          sortOrder: const Value(5),
          remoteCreatedUtc: const Value(6),
          remoteModifiedUtc: const Value(7),
          etag: const Value('"pg-etag"'),
          baseTitle: const Value('Base title'),
          baseBody: const Value('Base body'),
          remoteHtml: const Value('<p>Base body</p>'),
          lastSyncedUtc: const Value(8),
        ),
      );

  await db
      .into(db.oneNotePageTags)
      .insert(
        OneNotePageTagsCompanion.insert(
          id: 'pt-cloud',
          pageId: 'pg-cloud',
          tag: 'to-do',
          status: const Value('completed'),
          label: const Value('Done'),
          rawJson: const Value('{"tag":"to-do"}'),
        ),
      );

  await db
      .into(db.oneNoteResources)
      .insert(
        OneNoteResourcesCompanion.insert(
          id: 'res-cloud',
          pageId: 'pg-cloud',
          attachmentId: const Value('att-cloud'),
          remoteId: const Value('res-r'),
          contentType: const Value('image/png'),
          size: const Value(9),
          remoteUrl: const Value('https://graph.example/res'),
          etag: const Value('"res-etag"'),
        ),
      );

  await db
      .into(db.oneNoteSyncCursors)
      .insert(
        OneNoteSyncCursorsCompanion.insert(
          key: 'onenote:user@example.com:delta',
          value: const Value('2026-12-06T00:00:00Z'),
        ),
      );

  await db
      .into(db.contacts)
      .insert(
        ContactsCompanion.insert(
          id: 'ct-cloud',
          account: 'user@example.com',
          source: 'google',
          remoteId: 'people/1',
          email: const Value('friend@example.com'),
          name: const Value('Friend'),
          photoUrl: const Value('https://example/photo.png'),
          phonesJson: const Value('["+123"]'),
          company: const Value('ACME'),
          updatedAt: const Value(9),
        ),
      );

  await db
      .into(db.cloudBackups)
      .insert(
        CloudBackupsCompanion.insert(
          provider: 'google',
          remoteId: 'backup-1',
          name: const Value('ephemeron-backup.json'),
          modifiedUtc: const Value(11),
          size: const Value(2048),
          etag: const Value('"bk-etag"'),
          lastSyncedUtc: const Value(12),
        ),
      );

  await db
      .into(db.cloudAttachments)
      .insert(
        CloudAttachmentsCompanion.insert(
          attachmentId: 'att-cloud',
          provider: 'google',
          remoteId: const Value('drive-att-1'),
          name: const Value('att.png'),
          mime: const Value('image/png'),
          size: const Value(9),
          remoteUrl: const Value('https://drive.example/att'),
          etag: const Value('"ca-etag"'),
        ),
      );
}

Future<void> _expectCloudParityRows(AppDatabase db) async {
  final cal = await (db.select(
    db.calendars,
  )..where((t) => t.id.equals('cal-cloud'))).getSingle();
  expect(cal.defaultRemindersJson, contains('"minutes":10'));
  expect(cal.timeZone, 'Europe/Lisbon');
  expect(cal.workingHoursJson, contains('"days"'));
  expect(cal.calendarGroup, 'group-1');

  final event = await (db.select(
    db.events,
  )..where((t) => t.id.equals('ev-cloud'))).getSingle();
  expect(event.showAs, 'oof');
  expect(event.eventType, 'outOfOffice');
  expect(event.conferenceJson, contains('entryPoints'));
  expect(event.guestPermissionsJson, contains('guestsCanModify'));
  expect(event.extendedPropertiesJson, contains('"k":"v"'));
  expect(event.organizerJson, contains('owner@example.com'));
  expect(event.sourceJson, contains('"title":"web"'));
  expect(event.createdUtc, 100);
  expect(event.updatedUtc, 200);

  final eventAttachment = await (db.select(
    db.eventAttachments,
  )..where((t) => t.id.equals('ea-cloud'))).getSingle();
  expect(eventAttachment.eventId, 'ev-cloud');
  expect(eventAttachment.remoteId, 'drive-1');
  expect(eventAttachment.name, 'agenda.pdf');
  expect(eventAttachment.mime, 'application/pdf');
  expect(eventAttachment.size, 1234);
  expect(eventAttachment.url, 'https://drive.example/agenda.pdf');
  expect(eventAttachment.provider, 'google');
  expect(eventAttachment.etag, '"etag-ea"');

  final list = await (db.select(
    db.taskLists,
  )..where((t) => t.id.equals('tl-cloud'))).getSingle();
  expect(list.isHidden, isTrue);
  expect(list.color, '#00ff00');
  expect(list.sortOrder, 7);

  final task = await (db.select(
    db.tasks,
  )..where((t) => t.id.equals('tk-cloud'))).getSingle();
  expect(task.startDate, '2026-01-02');
  expect(task.orderPosition, 'base64-position');
  expect(task.bodyContentType, 'html');
  expect(task.remoteRecurrenceJson, contains('"pattern"'));

  final checklist = await (db.select(
    db.taskChecklistItems,
  )..where((t) => t.id.equals('ci-cloud'))).getSingle();
  expect(checklist.taskId, 'tk-cloud');
  expect(checklist.remoteId, 'ci-r');
  expect(checklist.displayName, 'Subtask');
  expect(checklist.isChecked, isTrue);
  expect(checklist.sortOrder, 2);

  final taskAttachment = await (db.select(
    db.taskAttachments,
  )..where((t) => t.id.equals('ta-cloud'))).getSingle();
  expect(taskAttachment.taskId, 'tk-cloud');
  expect(taskAttachment.remoteId, 'res-1');
  expect(taskAttachment.contentType, 'text/plain');
  expect(taskAttachment.size, 42);
  expect(taskAttachment.provider, 'microsoft');

  final tag = await (db.select(
    db.tags,
  )..where((t) => t.id.equals('tag-remote'))).getSingle();
  expect(tag.source, 'microsoft');
  expect(tag.remoteId, 'cat-1');

  final notebook = await (db.select(
    db.oneNoteNotebooks,
  )..where((t) => t.id.equals('nb-cloud'))).getSingle();
  expect(notebook.account, 'user@example.com');
  expect(notebook.remoteId, 'nb-r');
  expect(notebook.displayName, 'Ephemeron');
  expect(notebook.isSelected, isTrue);
  expect(notebook.isDefault, isTrue);
  expect(notebook.etag, '"nb-etag"');
  expect(notebook.lastSyncedUtc, 3);

  final section = await (db.select(
    db.oneNoteSections,
  )..where((t) => t.id.equals('sec-cloud'))).getSingle();
  expect(section.notebookId, 'nb-cloud');
  expect(section.parentGroupId, 'grp-1');
  expect(section.isSectionGroup, isFalse);
  expect(section.localFolderId, 'folder-1');

  final page = await (db.select(
    db.oneNotePages,
  )..where((t) => t.id.equals('pg-cloud'))).getSingle();
  expect(page.noteId, isNull);
  expect(page.level, 2);
  expect(page.sortOrder, 5);
  expect(page.remoteCreatedUtc, 6);
  expect(page.remoteModifiedUtc, 7);
  expect(page.baseTitle, 'Base title');
  expect(page.baseBody, 'Base body');
  expect(page.remoteHtml, '<p>Base body</p>');

  final pageTag = await (db.select(
    db.oneNotePageTags,
  )..where((t) => t.id.equals('pt-cloud'))).getSingle();
  expect(pageTag.pageId, 'pg-cloud');
  expect(pageTag.tag, 'to-do');
  expect(pageTag.status, 'completed');
  expect(pageTag.label, 'Done');
  expect(pageTag.rawJson, contains('"to-do"'));

  final resource = await (db.select(
    db.oneNoteResources,
  )..where((t) => t.id.equals('res-cloud'))).getSingle();
  expect(resource.attachmentId, 'att-cloud');
  expect(resource.pageId, 'pg-cloud');
  expect(resource.remoteId, 'res-r');
  expect(resource.contentType, 'image/png');
  expect(resource.size, 9);
  expect(resource.remoteUrl, 'https://graph.example/res');

  final cursor = await (db.select(
    db.oneNoteSyncCursors,
  )..where((t) => t.key.equals('onenote:user@example.com:delta'))).getSingle();
  expect(cursor.value, '2026-12-06T00:00:00Z');

  final contact = await (db.select(
    db.contacts,
  )..where((t) => t.id.equals('ct-cloud'))).getSingle();
  expect(contact.account, 'user@example.com');
  expect(contact.source, 'google');
  expect(contact.remoteId, 'people/1');
  expect(contact.email, 'friend@example.com');
  expect(contact.name, 'Friend');
  expect(contact.photoUrl, 'https://example/photo.png');
  expect(contact.phonesJson, contains('+123'));
  expect(contact.company, 'ACME');
  expect(contact.updatedAt, 9);
  expect(contact.deletedAt, isNull);

  final backup = await (db.select(
    db.cloudBackups,
  )..where((t) => t.provider.equals('google'))).getSingle();
  expect(backup.remoteId, 'backup-1');
  expect(backup.name, 'ephemeron-backup.json');
  expect(backup.modifiedUtc, 11);
  expect(backup.size, 2048);
  expect(backup.etag, '"bk-etag"');
  expect(backup.lastSyncedUtc, 12);

  final cloudAttachment = await (db.select(
    db.cloudAttachments,
  )..where((t) => t.provider.equals('google'))).getSingle();
  expect(cloudAttachment.attachmentId, 'att-cloud');
  expect(cloudAttachment.remoteId, 'drive-att-1');
  expect(cloudAttachment.name, 'att.png');
  expect(cloudAttachment.mime, 'image/png');
  expect(cloudAttachment.size, 9);
  expect(cloudAttachment.remoteUrl, 'https://drive.example/att');
  expect(cloudAttachment.etag, '"ca-etag"');
}

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());

  test(
    'fresh database is v20 with every cloud-parity table and column',
    () async {
      expect(db.schemaVersion, 20);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 20);

      expect(
        await _columns(db, 'calendars'),
        containsAll([
          'default_reminders_json',
          'time_zone',
          'working_hours_json',
          'calendar_group',
        ]),
      );
      expect(
        await _columns(db, 'events'),
        containsAll([
          'show_as',
          'event_type',
          'conference_json',
          'guest_permissions_json',
          'extended_properties_json',
          'organizer_json',
          'source_json',
          'created_utc',
          'updated_utc',
        ]),
      );
      expect(await _columns(db, 'task_lists'), contains('is_hidden'));
      expect(
        await _columns(db, 'tasks'),
        containsAll([
          'start_date',
          'order_position',
          'body_content_type',
          'remote_recurrence_json',
        ]),
      );
      expect(await _columns(db, 'tags'), containsAll(['source', 'remote_id']));
      expect(
        await _tableNames(db),
        containsAll([
          'event_attachments',
          'task_checklist_items',
          'task_attachments',
          'one_note_notebooks',
          'one_note_sections',
          'one_note_pages',
          'one_note_page_tags',
          'one_note_resources',
          'one_note_sync_cursors',
          'contacts',
          'cloud_backups',
          'cloud_attachments',
        ]),
      );

      await _seedCloudParityRows(db);
      await _expectCloudParityRows(db);
    },
  );

  test('new tables round-trip a row each', () async {
    await _seedCloudParityRows(db);
    await _expectCloudParityRows(db);
  });

  test('local tag and remote category rows coexist', () async {
    await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(
            id: 'tag-local',
            name: 'local',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(
            id: 'tag-remote-2',
            name: 'remote',
            createdAt: 1,
            updatedAt: 1,
            source: const Value('google'),
            remoteId: const Value('r2'),
          ),
        );
    final local = await (db.select(
      db.tags,
    )..where((t) => t.id.equals('tag-local'))).getSingle();
    expect(local.source, isNull);
    expect(local.remoteId, isNull);
    final remote = await (db.select(
      db.tags,
    )..where((t) => t.id.equals('tag-remote-2'))).getSingle();
    expect(remote.source, 'google');
    expect(remote.remoteId, 'r2');
  });

  test('v19 -> v20 migration preserves rows and creates new schema', () async {
    final dir = Directory.systemTemp.createTempSync('ephemeron_v19mig_');
    final path = '${dir.path}/v19.db';
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    final raw = sqlite3.open(path);
    try {
      raw.execute('''
CREATE TABLE calendars (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT,
  name TEXT NOT NULL,
  color TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  read_only INTEGER NOT NULL DEFAULT 0,
  source TEXT NOT NULL DEFAULT 'device',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  dirty INTEGER NOT NULL DEFAULT 0,
  remote_etag TEXT,
  google_account TEXT,
  microsoft_account TEXT,
  shared INTEGER NOT NULL DEFAULT 0
);
''');
      raw.execute('''
CREATE TABLE events (
  id TEXT NOT NULL PRIMARY KEY,
  calendar_id TEXT NOT NULL,
  title TEXT NOT NULL DEFAULT '',
  notes TEXT,
  notes_overflow_note_id TEXT,
  location TEXT,
  start_utc INTEGER,
  end_utc INTEGER,
  start_date TEXT,
  end_date TEXT,
  is_all_day INTEGER NOT NULL DEFAULT 0,
  tz_id TEXT,
  end_tz_id TEXT,
  rrule TEXT,
  recurring_master_id TEXT,
  original_start INTEGER,
  status TEXT NOT NULL DEFAULT 'confirmed',
  color_id TEXT,
  meet_url TEXT,
  create_meet INTEGER NOT NULL DEFAULT 0,
  reminders TEXT,
  alarm_preset TEXT,
  visibility TEXT,
  transparency TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  dirty INTEGER NOT NULL DEFAULT 0,
  remote_id TEXT,
  remote_etag TEXT,
  google_account TEXT,
  microsoft_account TEXT
);
''');
      raw.execute('''
CREATE TABLE task_lists (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT,
  name TEXT NOT NULL,
  color TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  dirty INTEGER NOT NULL DEFAULT 0,
  remote_etag TEXT,
  google_account TEXT,
  microsoft_account TEXT
);
''');
      raw.execute('''
CREATE TABLE tasks (
  id TEXT NOT NULL PRIMARY KEY,
  list_id TEXT,
  title TEXT NOT NULL DEFAULT '',
  notes TEXT,
  priority INTEGER NOT NULL DEFAULT 0,
  due_date TEXT,
  planned_date TEXT,
  planned_start TEXT,
  planned_end TEXT,
  series_id TEXT,
  recurrence_key TEXT,
  due_time INTEGER,
  duration_min INTEGER,
  rrule TEXT,
  repeat_mode TEXT,
  parent_id TEXT,
  pinned INTEGER NOT NULL DEFAULT 0,
  wont_do INTEGER NOT NULL DEFAULT 0,
  completed_at INTEGER,
  sort_order INTEGER NOT NULL DEFAULT 0,
  alarm_preset TEXT,
  reminders TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  dirty INTEGER NOT NULL DEFAULT 0,
  remote_id TEXT,
  remote_etag TEXT,
  google_account TEXT,
  microsoft_account TEXT
);
''');
      raw.execute('''
CREATE TABLE tags (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  color TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      raw.execute('''
CREATE TABLE folders (
  id TEXT NOT NULL PRIMARY KEY,
  parent_id TEXT,
  name TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  microsoft_account TEXT,
  remote_id TEXT,
  remote_etag TEXT,
  onenote_notebook_id TEXT,
  onenote_section_id TEXT
);
''');
      raw.execute('''
CREATE TABLE notes (
  id TEXT NOT NULL PRIMARY KEY,
  folder_id TEXT,
  title TEXT NOT NULL DEFAULT '',
  body TEXT,
  pinned INTEGER NOT NULL DEFAULT 0,
  linked_event_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  dirty INTEGER NOT NULL DEFAULT 0,
  remote_id TEXT,
  remote_etag TEXT,
  microsoft_account TEXT,
  onenote_notebook_id TEXT,
  onenote_section_id TEXT
);
''');
      raw.execute('''
CREATE TABLE attachments (
  id TEXT NOT NULL PRIMARY KEY,
  owner_type TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  path TEXT NOT NULL,
  mime TEXT,
  size INTEGER,
  hash TEXT,
  created_at INTEGER NOT NULL
);
''');

      raw.execute(
        "INSERT INTO calendars (id, name, color, created_at, updated_at, google_account, shared) "
        "VALUES ('cal1', 'Work', '#ff0000', 1000, 2000, 'a@example.com', 1);",
      );
      raw.execute(
        "INSERT INTO events (id, calendar_id, title, notes, start_utc, end_utc, "
        "status, transparency, created_at, updated_at, remote_id, google_account) "
        "VALUES ('ev1', 'cal1', 'Standup', 'old notes', 1000, 2000, "
        "'confirmed', 'opaque', 1000, 2000, 'r-ev1', 'a@example.com');",
      );
      raw.execute(
        "INSERT INTO task_lists (id, name, sort_order, created_at, updated_at) "
        "VALUES ('tl1', 'Inbox', 3, 1, 2);",
      );
      raw.execute(
        "INSERT INTO tasks (id, list_id, title, due_date, completed_at, created_at, updated_at, remote_id) "
        "VALUES ('tk1', 'tl1', 'Old task', '2026-01-02', 500, 1, 2, 'r-tk1');",
      );
      raw.execute(
        "INSERT INTO tags (id, name, color, created_at, updated_at) "
        "VALUES ('tag1', 'work', '#abcdef', 1, 2);",
      );
      raw.execute(
        "INSERT INTO folders (id, name, created_at, updated_at) "
        "VALUES ('f1', 'Notes', 1, 2);",
      );
      raw.execute(
        "INSERT INTO notes (id, folder_id, title, body, created_at, updated_at) "
        "VALUES ('n1', 'f1', 'Old note', 'old body', 1, 2);",
      );
      raw.execute('PRAGMA user_version = 19;');
    } finally {
      raw.close();
    }

    final migrated = AppDatabase.forTesting(NativeDatabase(File(path)));
    try {
      expect(migrated.schemaVersion, 20);
      final version = await migrated
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(version.read<int>('user_version'), 20);

      final cal = await migrated
          .customSelect(
            "SELECT name, color, google_account, shared FROM calendars WHERE id = 'cal1'",
          )
          .getSingle();
      expect(cal.read<String>('name'), 'Work');
      expect(cal.read<String>('color'), '#ff0000');
      expect(cal.read<String>('google_account'), 'a@example.com');
      expect(cal.read<int>('shared'), 1);
      expect(cal.read<String?>('time_zone'), isNull);
      expect(cal.read<String?>('default_reminders_json'), isNull);
      expect(cal.read<String?>('working_hours_json'), isNull);
      expect(cal.read<String?>('calendar_group'), isNull);

      final event = await migrated
          .customSelect(
            "SELECT title, notes, start_utc, end_utc, transparency, remote_id, "
            "show_as, event_type, conference_json, created_utc, updated_utc "
            "FROM events WHERE id = 'ev1'",
          )
          .getSingle();
      expect(event.read<String>('title'), 'Standup');
      expect(event.read<String>('notes'), 'old notes');
      expect(event.read<int>('start_utc'), 1000);
      expect(event.read<int>('end_utc'), 2000);
      expect(event.read<String>('transparency'), 'opaque');
      expect(event.read<String>('remote_id'), 'r-ev1');
      expect(event.read<String?>('show_as'), isNull);
      expect(event.read<String?>('event_type'), isNull);
      expect(event.read<String?>('conference_json'), isNull);
      expect(event.read<int?>('created_utc'), isNull);
      expect(event.read<int?>('updated_utc'), isNull);

      final list = await migrated
          .customSelect(
            "SELECT name, sort_order, is_hidden FROM task_lists WHERE id = 'tl1'",
          )
          .getSingle();
      expect(list.read<String>('name'), 'Inbox');
      expect(list.read<int>('sort_order'), 3);
      expect(list.read<int?>('is_hidden'), isNull);

      final task = await migrated
          .customSelect(
            "SELECT title, due_date, completed_at, remote_id, start_date, "
            "order_position, body_content_type, remote_recurrence_json "
            "FROM tasks WHERE id = 'tk1'",
          )
          .getSingle();
      expect(task.read<String>('title'), 'Old task');
      expect(task.read<String>('due_date'), '2026-01-02');
      expect(task.read<int>('completed_at'), 500);
      expect(task.read<String>('remote_id'), 'r-tk1');
      expect(task.read<String?>('start_date'), isNull);
      expect(task.read<String?>('order_position'), isNull);
      expect(task.read<String?>('body_content_type'), isNull);
      expect(task.read<String?>('remote_recurrence_json'), isNull);

      final tag = await migrated
          .customSelect(
            "SELECT name, color, source, remote_id FROM tags WHERE id = 'tag1'",
          )
          .getSingle();
      expect(tag.read<String>('name'), 'work');
      expect(tag.read<String>('color'), '#abcdef');
      expect(tag.read<String?>('source'), isNull);
      expect(tag.read<String?>('remote_id'), isNull);

      final note = await migrated
          .customSelect(
            "SELECT title, body, folder_id FROM notes WHERE id = 'n1'",
          )
          .getSingle();
      expect(note.read<String>('title'), 'Old note');
      expect(note.read<String>('body'), 'old body');
      expect(note.read<String>('folder_id'), 'f1');

      // Old columns stay intact on tables touched by the migration.
      expect(
        await _columns(migrated, 'events'),
        containsAll([
          'alarm_preset',
          'meet_url',
          'google_account',
          'microsoft_account',
        ]),
      );
      expect(
        await _columns(migrated, 'tasks'),
        containsAll(['planned_date', 'series_id', 'recurrence_key']),
      );
      expect(
        await _columns(migrated, 'folders'),
        containsAll(['onenote_notebook_id', 'onenote_section_id']),
      );
      expect(
        await _columns(migrated, 'notes'),
        containsAll(['onenote_notebook_id', 'onenote_section_id']),
      );

      // The new tables are not just present, they are usable.
      await _seedCloudParityRows(migrated);
      await _expectCloudParityRows(migrated);

      final indexes = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name IN "
            "('idx_one_note_pages_note', 'idx_one_note_resources_page', "
            "'idx_contacts_account_remote', 'idx_cloud_backups_provider_modified')",
          )
          .get();
      expect(indexes.length, 4);
    } finally {
      await migrated.close();
    }
  });
}
