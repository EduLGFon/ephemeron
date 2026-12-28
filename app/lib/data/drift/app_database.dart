import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../core/db/database_directory.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Calendars,
    Events,
    EventAttendees,
    EventAttachments,
    OccurrenceCache,
    TaskLists,
    Tasks,
    TaskChecklistItems,
    TaskAttachments,
    TaskTags,
    SmartLists,
    Tags,
    TagDefaults,
    HabitSections,
    Habits,
    HabitLogs,
    Countdowns,
    FocusSessions,
    Folders,
    Notes,
    OneNoteNotebooks,
    OneNoteSections,
    OneNotePages,
    OneNotePageTags,
    NoteLinks,
    NoteTags,
    Attachments,
    OneNoteResources,
    OneNoteSyncCursors,
    Contacts,
    CloudBackups,
    CloudAttachments,
    AlarmsIndex,
    Outbox,
    SyncState,
    PendingOperations,
    Drafts,
    TaskOccurrenceStates,
    SyncLocks,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 21;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createIndexesAndFts(this);
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(occurrenceCache, occurrenceCache.title);
        await m.addColumn(occurrenceCache, occurrenceCache.colorId);
      }
      if (from < 3) {
        await m.addColumn(events, events.createMeet);
      }
      if (from < 4) {
        await m.addColumn(calendars, calendars.googleAccount);
        await m.addColumn(taskLists, taskLists.googleAccount);
      }
      if (from < 5) {
        await m.addColumn(countdowns, countdowns.alarmPreset);
        await m.addColumn(alarmsIndex, alarmsIndex.kind);
        await m.addColumn(alarmsIndex, alarmsIndex.title);
        await m.addColumn(alarmsIndex, alarmsIndex.preset);
      }
      if (from < 6) {
        await m.addColumn(tasks, tasks.reminders);
        await m.addColumn(focusSessions, focusSessions.alarmPreset);
      }
      if (from < 7) {
        await m.deleteTable('occurrence_cache');
        await m.createTable(occurrenceCache);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_occurrence_cache_day ON occurrence_cache(day_key);',
        );
      }
      if (from < 8) {
        await m.createTable(pendingOperations);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_pending_operations_scheduled ON pending_operations(scheduled_at);',
        );
      }
      if (from < 9) {
        await m.addColumn(events, events.googleAccount);
        await m.addColumn(tasks, tasks.googleAccount);
        // Link existing rows to their parent calendar/list account.
        await customStatement(
          'UPDATE events SET google_account = '
          '(SELECT google_account FROM calendars '
          'WHERE calendars.id = events.calendar_id) '
          'WHERE google_account IS NULL;',
        );
        await customStatement(
          'UPDATE tasks SET google_account = '
          '(SELECT google_account FROM task_lists '
          'WHERE task_lists.id = tasks.list_id) '
          'WHERE google_account IS NULL;',
        );
      }
      if (from < 10) {
        await m.addColumn(tasks, tasks.plannedDate);
      }
      if (from < 11) {
        await m.addColumn(tasks, tasks.plannedStart);
        await m.addColumn(tasks, tasks.plannedEnd);
        await m.addColumn(tasks, tasks.seriesId);
        await m.addColumn(tasks, tasks.recurrenceKey);
        await customStatement(
          "UPDATE tasks SET series_id = id, recurrence_key = COALESCE(planned_date, due_date) WHERE rrule IS NOT NULL AND rrule <> '';",
        );
        await m.deleteTable('occurrence_cache');
        await m.createTable(occurrenceCache);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_occurrence_cache_day ON occurrence_cache(day_key);',
        );
      }
      if (from < 12) {
        await m.addColumn(calendars, calendars.microsoftAccount);
        await m.addColumn(events, events.microsoftAccount);
        await m.addColumn(taskLists, taskLists.microsoftAccount);
        await m.addColumn(tasks, tasks.microsoftAccount);
      }
      if (from < 13) {
        await m.createTable(taskOccurrenceStates);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_task_occurrence_states_series_date ON task_occurrence_states(series_id, occurrence_date);',
        );
      }
      // v7/v11 recreate occurrence_cache from the current schema, so older
      // upgrades already have the v14 columns. Only 11-13 need the ALTERs.
      if (from < 14 && from >= 11) {
        await m.addColumn(occurrenceCache, occurrenceCache.sourceLabel);
        await m.addColumn(occurrenceCache, occurrenceCache.sourceAccount);
      }
      if (from < 15) {
        await m.addColumn(countdowns, countdowns.linkedType);
        await m.addColumn(countdowns, countdowns.linkedId);
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_countdowns_linked ON countdowns(linked_type, linked_id);',
        );
      }
      if (from < 16) {
        await m.addColumn(calendars, calendars.shared);
        await m.addColumn(notes, notes.microsoftAccount);
        await m.addColumn(notes, notes.onenoteNotebookId);
        await m.addColumn(notes, notes.onenoteSectionId);
        await m.addColumn(folders, folders.microsoftAccount);
        await m.addColumn(folders, folders.remoteId);
        await m.addColumn(folders, folders.remoteEtag);
        await m.addColumn(folders, folders.onenoteNotebookId);
        await m.addColumn(folders, folders.onenoteSectionId);
      }
      if (from < 17) {
        await m.addColumn(alarmsIndex, alarmsIndex.phase);
        await m.addColumn(alarmsIndex, alarmsIndex.body);
      }
      if (from < 18) {
        await m.createTable(syncLocks);
      }
      if (from < 19) {
        await m.createTable(noteTags);
      }
      if (from < 20) {
        // Cloud parity: Google/Microsoft event and calendar metadata.
        await m.addColumn(calendars, calendars.defaultRemindersJson);
        await m.addColumn(calendars, calendars.timeZone);
        await m.addColumn(calendars, calendars.workingHoursJson);
        await m.addColumn(calendars, calendars.calendarGroup);
        await m.addColumn(events, events.showAs);
        await m.addColumn(events, events.eventType);
        await m.addColumn(events, events.conferenceJson);
        await m.addColumn(events, events.guestPermissionsJson);
        await m.addColumn(events, events.extendedPropertiesJson);
        await m.addColumn(events, events.organizerJson);
        await m.addColumn(events, events.sourceJson);
        await m.addColumn(events, events.createdUtc);
        await m.addColumn(events, events.updatedUtc);
        await m.createTable(eventAttachments);

        // Cloud parity: Google Tasks / Microsoft To Do metadata.
        await m.addColumn(taskLists, taskLists.isHidden);
        await m.addColumn(tasks, tasks.startDate);
        await m.addColumn(tasks, tasks.orderPosition);
        await m.addColumn(tasks, tasks.bodyContentType);
        await m.addColumn(tasks, tasks.remoteRecurrenceJson);
        await m.createTable(taskChecklistItems);
        await m.createTable(taskAttachments);

        // Remote task categories reuse the local Tags table.
        await m.addColumn(tags, tags.source);
        await m.addColumn(tags, tags.remoteId);

        // OneNote hierarchy, pages, native tags, resources and cursors.
        await m.createTable(oneNoteNotebooks);
        await m.createTable(oneNoteSections);
        await m.createTable(oneNotePages);
        await m.createTable(oneNotePageTags);
        await m.createTable(oneNoteResources);
        await m.createTable(oneNoteSyncCursors);

        // Contacts import and Drive/OneDrive app-folder storage.
        await m.createTable(contacts);
        await m.createTable(cloudBackups);
        await m.createTable(cloudAttachments);

        await _createCloudParityIndexes(this);
      }
      if (from < 21) {
        // Recurring task COUNT origin and habit-log uniqueness. Historical
        // test fixtures may omit unrelated columns/tables, so check before
        // running the data backfill on real v19/v20 databases.
        await m.addColumn(tasks, tasks.seriesOrigin);
        final taskCols = {
          for (final row in await customSelect(
            'PRAGMA table_info(tasks)',
          ).get())
            row.read<String>('name'),
        };
        if (taskCols.containsAll([
          'series_id',
          'recurrence_key',
          'planned_date',
          'due_date',
        ])) {
          await customStatement(
            'UPDATE tasks SET series_origin = COALESCE('
            '(SELECT MIN(t2.recurrence_key) FROM tasks t2 '
            ' WHERE t2.series_id = tasks.series_id '
            '   AND t2.recurrence_key IS NOT NULL), '
            'recurrence_key, planned_date, due_date) '
            "WHERE rrule IS NOT NULL AND rrule <> '' "
            'AND series_origin IS NULL;',
          );
        } else if (taskCols.contains('due_date')) {
          await customStatement(
            'UPDATE tasks SET series_origin = due_date '
            "WHERE rrule IS NOT NULL AND rrule <> '' "
            'AND series_origin IS NULL;',
          );
        }
        final tables = {
          for (final row in await customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table'",
          ).get())
            row.read<String>('name'),
        };
        if (tables.contains('habit_logs')) {
          await customStatement(
            'UPDATE habit_logs SET '
            'amount = (SELECT MAX(l2.amount) FROM habit_logs l2 '
            '  WHERE l2.habit_id = habit_logs.habit_id '
            '    AND l2.day_key = habit_logs.day_key), '
            'done = (SELECT MAX(l2.done) FROM habit_logs l2 '
            '  WHERE l2.habit_id = habit_logs.habit_id '
            '    AND l2.day_key = habit_logs.day_key), '
            'skipped = CASE WHEN (SELECT MAX(l2.done) FROM habit_logs l2 '
            '  WHERE l2.habit_id = habit_logs.habit_id '
            '    AND l2.day_key = habit_logs.day_key) = 1 THEN 0 '
            '  ELSE (SELECT MIN(l2.skipped) FROM habit_logs l2 '
            '  WHERE l2.habit_id = habit_logs.habit_id '
            '    AND l2.day_key = habit_logs.day_key) END, '
            'updated_at = (SELECT MAX(l2.updated_at) FROM habit_logs l2 '
            '  WHERE l2.habit_id = habit_logs.habit_id '
            '    AND l2.day_key = habit_logs.day_key) '
            'WHERE id IN (SELECT MIN(id) FROM habit_logs '
            '  GROUP BY habit_id, day_key);',
          );
          await customStatement(
            'DELETE FROM habit_logs WHERE id NOT IN '
            '(SELECT MIN(id) FROM habit_logs GROUP BY habit_id, day_key);',
          );
          await customStatement(
            'DROP INDEX IF EXISTS idx_habit_logs_habit_day;',
          );
          await customStatement(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_habit_logs_habit_day '
            'ON habit_logs(habit_id, day_key);',
          );
        }
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON;');
      await customStatement('PRAGMA journal_mode = WAL;');
      await customStatement('PRAGMA synchronous = NORMAL;');
    },
  );

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'ephemeron_db',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
      native: DriftNativeOptions(databaseDirectory: resolveDatabaseDirectory),
    );
  }
}

Future<void> _createIndexesAndFts(AppDatabase db) async {
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_events_calendar_start ON events(calendar_id, start_utc);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_events_recurring_master ON events(recurring_master_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_occurrence_cache_day ON occurrence_cache(day_key);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_tasks_list_deleted_completed_due ON tasks(list_id, deleted_at, completed_at, due_date);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_tasks_parent ON tasks(parent_id);',
  );
  await db.customStatement(
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_habit_logs_habit_day ON habit_logs(habit_id, day_key);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_focus_sessions_start ON focus_sessions(start_utc);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_notes_folder_updated ON notes(folder_id, updated_at);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_alarms_fire ON alarms_index(fire_at_utc);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_pending_operations_scheduled ON pending_operations(scheduled_at);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_occurrence_states_series_date ON task_occurrence_states(series_id, occurrence_date);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_countdowns_linked ON countdowns(linked_type, linked_id);',
  );

  await _createCloudParityIndexes(db);

  await db.customStatement(
    "CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(title, body, content='notes', content_rowid='rowid');",
  );
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS notes_ai AFTER INSERT ON notes BEGIN
  INSERT INTO notes_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
END;''');
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS notes_ad AFTER DELETE ON notes BEGIN
  INSERT INTO notes_fts(notes_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
END;''');
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS notes_au AFTER UPDATE ON notes BEGIN
  INSERT INTO notes_fts(notes_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
  INSERT INTO notes_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
END;''');

  await db.customStatement(
    "CREATE VIRTUAL TABLE IF NOT EXISTS tasks_fts USING fts5(title, notes, content='tasks', content_rowid='rowid');",
  );
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS tasks_ai AFTER INSERT ON tasks BEGIN
  INSERT INTO tasks_fts(rowid, title, notes) VALUES (new.rowid, new.title, new.notes);
END;''');
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS tasks_ad AFTER DELETE ON tasks BEGIN
  INSERT INTO tasks_fts(tasks_fts, rowid, title, notes) VALUES ('delete', old.rowid, old.title, old.notes);
END;''');
  await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS tasks_au AFTER UPDATE ON tasks BEGIN
  INSERT INTO tasks_fts(tasks_fts, rowid, title, notes) VALUES ('delete', old.rowid, old.title, old.notes);
  INSERT INTO tasks_fts(rowid, title, notes) VALUES (new.rowid, new.title, new.notes);
END;''');
}

/// Cloud-parity lookups shared by onCreate and the v19 -> v20 migration.
/// Table names follow Drift's snake_case conversion of the table classes.
Future<void> _createCloudParityIndexes(AppDatabase db) async {
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_events_remote ON events(remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_tasks_remote ON tasks(remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_lists_remote ON task_lists(remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_tags_source_remote ON tags(source, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_event_attachments_event ON event_attachments(event_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_event_attachments_remote ON event_attachments(provider, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_checklist_items_task ON task_checklist_items(task_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_checklist_items_remote ON task_checklist_items(remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_attachments_task ON task_attachments(task_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_task_attachments_remote ON task_attachments(provider, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_notebooks_account_remote ON one_note_notebooks(account, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_sections_notebook ON one_note_sections(notebook_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_sections_account_remote ON one_note_sections(account, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_pages_note ON one_note_pages(note_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_pages_section ON one_note_pages(section_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_pages_account_remote ON one_note_pages(account, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_page_tags_page ON one_note_page_tags(page_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_resources_page ON one_note_resources(page_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_resources_attachment ON one_note_resources(attachment_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_one_note_resources_remote ON one_note_resources(remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_contacts_account_remote ON contacts(account, remote_id);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_contacts_email ON contacts(email);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_cloud_backups_provider_modified ON cloud_backups(provider, modified_utc);',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_cloud_attachments_provider_remote ON cloud_attachments(provider, remote_id);',
  );
}
