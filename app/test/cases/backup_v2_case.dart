import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await resetTestDb(db);
  });
  tearDownAll(() => db.close());

  test(
    'B01 v2 exports complete schema metadata and restores FK-safely',
    () async {
      const now = 1700000000000;
      await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              id: 'cal',
              name: 'Shared',
              microsoftAccount: const Value('ms@example.com'),
              shared: const Value(true),
              timeZone: const Value('America/New_York'),
              defaultRemindersJson: const Value('[10]'),
              workingHoursJson: const Value('{"start":"09:00"}'),
              calendarGroup: const Value('grp'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              id: 'ev',
              calendarId: 'cal',
              title: const Value('Meeting'),
              microsoftAccount: const Value('ms@example.com'),
              createMeet: const Value(true),
              showAs: const Value('busy'),
              eventType: const Value('default'),
              conferenceJson: const Value('{"joinUrl":"x"}'),
              organizerJson: const Value('{"email":"o@x"}'),
              createdUtc: const Value(11),
              updatedUtc: const Value(22),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.eventAttachments)
          .insert(
            EventAttachmentsCompanion.insert(
              id: 'ea1',
              eventId: 'ev',
              name: const Value('a.pdf'),
              provider: const Value('microsoft'),
              createdAt: now,
            ),
          );
      await db
          .into(db.taskLists)
          .insert(
            TaskListsCompanion.insert(
              id: 'list',
              name: 'To Do',
              microsoftAccount: const Value('ms@example.com'),
              isHidden: const Value(true),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'task',
              listId: const Value('list'),
              title: const Value('Todo'),
              microsoftAccount: const Value('ms@example.com'),
              startDate: const Value('2026-03-01'),
              orderPosition: const Value('abc'),
              bodyContentType: const Value('text'),
              remoteRecurrenceJson: const Value('{"pattern":{}}'),
              seriesOrigin: const Value('2026-03-01'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.taskChecklistItems)
          .insert(
            TaskChecklistItemsCompanion.insert(
              id: 'check',
              taskId: 'task',
              displayName: const Value('Step'),
              updatedAt: now,
            ),
          );
      await db
          .into(db.taskAttachments)
          .insert(
            TaskAttachmentsCompanion.insert(
              id: 'ta1',
              taskId: 'task',
              name: const Value('t.txt'),
            ),
          );
      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              id: 'att',
              ownerType: 'note',
              ownerId: 'n1',
              path: '/tmp/a',
              createdAt: now,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'f1',
              name: 'Parent',
              microsoftAccount: const Value('ms@example.com'),
              remoteId: const Value('r1'),
              onenoteSectionId: const Value('s1'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: 'f2',
              parentId: const Value('f1'),
              name: 'Child',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n1',
              folderId: const Value('f2'),
              title: const Value('Note'),
              body: const Value('body #health'),
              microsoftAccount: const Value('ms@example.com'),
              remoteId: const Value('page1'),
              onenoteNotebookId: const Value('nb1'),
              onenoteSectionId: const Value('sec1'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(
              id: 'tag-temp',
              name: 'temp',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: 'nb1',
              account: 'ms@example.com',
              remoteId: 'remote-nb',
            ),
          );
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: 'sec1',
              account: 'ms@example.com',
              notebookId: 'nb1',
              remoteId: 'remote-sec',
            ),
          );
      await db
          .into(db.oneNotePages)
          .insert(
            OneNotePagesCompanion.insert(
              id: 'page1',
              noteId: const Value('n1'),
              account: 'ms@example.com',
              notebookId: 'nb1',
              sectionId: 'sec1',
              remoteId: 'remote-page',
            ),
          );
      await db
          .into(db.oneNotePageTags)
          .insert(
            OneNotePageTagsCompanion.insert(
              id: 'pt1',
              pageId: 'page1',
              tag: 'to-do',
            ),
          );
      await db
          .into(db.oneNoteResources)
          .insert(
            OneNoteResourcesCompanion.insert(
              id: 'res1',
              attachmentId: const Value('att'),
              pageId: 'page1',
              remoteId: const Value('remote-res'),
            ),
          );
      await db
          .into(db.contacts)
          .insert(
            ContactsCompanion.insert(
              id: 'c1',
              account: 'g@example.com',
              source: 'google',
              remoteId: 'r1',
              name: const Value('Contact'),
            ),
          );
      await db
          .into(db.cloudBackups)
          .insert(
            CloudBackupsCompanion.insert(
              provider: 'google',
              remoteId: 'cb1',
              name: const Value('backup.json'),
            ),
          );
      await db
          .into(db.cloudAttachments)
          .insert(
            CloudAttachmentsCompanion.insert(
              attachmentId: 'att',
              provider: 'google',
              remoteId: const Value('ra1'),
            ),
          );
      await db
          .into(db.pendingOperations)
          .insert(
            PendingOperationsCompanion.insert(
              id: 'p1',
              entity: 'task',
              entityId: 'task',
              op: 'delete',
              scheduledAt: now + 5000,
              createdAt: now,
            ),
          );
      await db
          .into(db.occurrenceCache)
          .insert(
            OccurrenceCacheCompanion.insert(
              id: 'occ',
              eventId: 'ev',
              startUtc: 1,
              endUtc: 2,
              dayKey: '2026-03-01',
            ),
          );

      final service = BackupService(db);
      final exported = await service.exportJson();
      expect(exported['version'], 2);
      final tables = exported['tables'] as Map<String, dynamic>;
      for (final key in [
        'event_attachments',
        'task_checklist_items',
        'task_attachments',
        'one_note_sections',
        'one_note_resources',
        'contacts',
        'pending_operations',
        'cloud_attachments',
      ]) {
        expect(tables.containsKey(key), isTrue, reason: key);
      }
      expect(tables.containsKey('occurrence_cache'), isFalse);
      expect(tables.containsKey('note_tags'), isFalse);

      // Restoring into a non-empty DB with FK children must not fail.
      final target = newTestDb();
      addTearDown(target.close);
      await target
          .into(target.calendars)
          .insert(
            CalendarsCompanion.insert(
              id: 'old',
              name: 'Old',
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await target
          .into(target.notes)
          .insert(
            NotesCompanion.insert(
              id: 'oldnote',
              title: const Value('old'),
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await target
          .into(target.tags)
          .insert(
            TagsCompanion.insert(
              id: 'tag-temp',
              name: 'temp',
              createdAt: 1,
              updatedAt: 1,
            ),
          );
      await target
          .into(target.noteTags)
          .insert(
            NoteTagsCompanion.insert(noteId: 'oldnote', tagId: 'tag-temp'),
          );
      final targetService = BackupService(target);
      await targetService.restoreJson(exported);

      final cal = await (target.select(
        target.calendars,
      )..where((c) => c.id.equals('cal'))).getSingle();
      expect(cal.shared, isTrue);
      expect(cal.microsoftAccount, 'ms@example.com');
      expect(cal.calendarGroup, 'grp');
      final ev = await (target.select(
        target.events,
      )..where((e) => e.id.equals('ev'))).getSingle();
      expect(ev.conferenceJson, '{"joinUrl":"x"}');
      expect(ev.microsoftAccount, 'ms@example.com');
      expect(ev.showAs, 'busy');
      expect(ev.createdUtc, 11);
      final task = await (target.select(
        target.tasks,
      )..where((t) => t.id.equals('task'))).getSingle();
      expect(task.microsoftAccount, 'ms@example.com');
      expect(task.orderPosition, 'abc');
      expect(task.seriesOrigin, '2026-03-01');
      expect(
        await target.select(target.taskChecklistItems).get(),
        hasLength(1),
      );
      expect(await target.select(target.taskAttachments).get(), hasLength(1));
      expect(await target.select(target.eventAttachments).get(), hasLength(1));
      final note = await (target.select(
        target.notes,
      )..where((n) => n.id.equals('n1'))).getSingle();
      expect(note.onenoteNotebookId, 'nb1');
      expect(note.microsoftAccount, 'ms@example.com');
      final noteTags = await target.select(target.noteTags).get();
      expect(noteTags, hasLength(1));
      final tag = await (target.select(
        target.tags,
      )..where((t) => t.id.equals(noteTags.single.tagId))).getSingle();
      expect(tag.name, 'health');
      expect(await target.select(target.oneNoteResources).get(), hasLength(1));
      expect(await target.select(target.contacts).get(), hasLength(1));
      expect(await target.select(target.pendingOperations).get(), hasLength(1));
      expect(await target.select(target.cloudAttachments).get(), hasLength(1));
      expect(await target.select(target.occurrenceCache).get(), isEmpty);
      final folders = await target.select(target.folders).get();
      expect(folders, hasLength(2));
    },
  );

  test('B01 accepts a v1 fixture and rebuilds derived note tags', () async {
    final service = BackupService(db);
    final v1 = <String, dynamic>{
      'version': 1,
      'exportedAt': 1,
      'tables': {
        'notes': [
          {
            'id': 'n1',
            'title': 'Old',
            'body': 'hello #tag1',
            'pinned': false,
            'createdAt': 1,
            'updatedAt': 2,
            'dirty': false,
          },
        ],
        'tags': [
          {'id': 't1', 'name': 'tag1', 'createdAt': 1, 'updatedAt': 1},
        ],
      },
    };
    await service.restoreJson(v1);
    final tags = await db.select(db.noteTags).get();
    expect(tags, hasLength(1));
    expect(tags.single.tagId, 't1');
  });
}
