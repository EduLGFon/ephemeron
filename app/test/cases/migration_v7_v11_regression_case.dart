import 'dart:io';

import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart';

// Regression: upgrades crossing v7 and v11 in one pass must not fail with
// "duplicate column name: source_type". v7 recreates occurrence_cache with the
// current schema; v11 also recreates it, so v11 must not addColumn source_type.
// Also verifies current migrations add task occurrence state table/index.
void main() {
  test('migration from v6 to current succeeds across v7/v11', () async {
    final dir = Directory.systemTemp.createTempSync('ephemeron_v6mig_');
    final path = '${dir.path}/v6.db';
    addTearDown(() async {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    // Minimal v6 schema with tables/columns touched by migrations v7-v12.
    final db = sqlite3.open(path);
    try {
      db.execute('''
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
  google_account TEXT
);
''');
      db.execute('''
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
  google_account TEXT
);
''');
      db.execute('''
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
  remote_etag TEXT
);
''');
      // v6 tasks: has reminders (v6), no plannedDate (v10), no v11 cols,
      // no google_account (v9), no microsoft_account (v12).
      db.execute('''
CREATE TABLE tasks (
  id TEXT NOT NULL PRIMARY KEY,
  list_id TEXT,
  title TEXT NOT NULL DEFAULT '',
  notes TEXT,
  priority INTEGER NOT NULL DEFAULT 0,
  due_date TEXT,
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
  remote_etag TEXT
);
''');
      // v6 countdowns: alarm_preset was added in v5; no v15 link columns.
      db.execute('''
CREATE TABLE countdowns (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL,
  type TEXT,
  template TEXT,
  target_date TEXT,
  yearly_repeat INTEGER NOT NULL DEFAULT 0,
  show_age INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  alert_offset_days INTEGER,
  alert_time_min INTEGER,
  alarm_preset TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
      // Pre-v7 occurrence_cache (no source_type).
      db.execute('''
CREATE TABLE occurrence_cache (
  id TEXT NOT NULL PRIMARY KEY,
  event_id TEXT NOT NULL,
  title TEXT,
  color_id TEXT,
  start_utc INTEGER NOT NULL,
  end_utc INTEGER NOT NULL,
  day_key TEXT NOT NULL
);
''');
      db.execute(
        "INSERT INTO calendars (id, name, created_at, updated_at) VALUES ('c1','Cal',1,1);",
      );
      db.execute(
        "INSERT INTO tasks (id, title, rrule, due_date, created_at, updated_at) VALUES ('t1','Task','FREQ=DAILY','2026-01-01',1,1);",
      );
      db.execute(
        "INSERT INTO countdowns (id, title, target_date, created_at, updated_at) VALUES ('cd1','Old countdown','2027-01-01',1,1);",
      );
      db.execute('''
CREATE TABLE folders (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE notes (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE tags (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  color TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE alarms_index (
  id TEXT NOT NULL PRIMARY KEY,
  source_type TEXT NOT NULL,
  source_id TEXT NOT NULL,
  fire_at_utc INTEGER NOT NULL,
  preset_step INTEGER,
  request_code INTEGER,
  state TEXT NOT NULL DEFAULT 'scheduled',
  kind TEXT NOT NULL DEFAULT 'alarm',
  title TEXT,
  preset TEXT
);
''');
      db.execute('PRAGMA user_version = 6;');
    } finally {
      db.close();
    }

    final migrated = AppDatabase.forTesting(NativeDatabase(File(path)));
    try {
      expect(migrated.schemaVersion, 20);

      final tos = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='task_occurrence_states'",
          )
          .get();
      expect(tos, isNotEmpty);
      final tosIdx = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_task_occurrence_states_series_date'",
          )
          .get();
      expect(tosIdx, isNotEmpty);

      final taskCols = await migrated
          .customSelect('PRAGMA table_info(tasks)')
          .get();
      final taskNames = taskCols.map((r) => r.read<String>('name')).toSet();
      expect(
        taskNames,
        containsAll([
          'google_account',
          'microsoft_account',
          'planned_date',
          'planned_start',
          'planned_end',
          'series_id',
          'recurrence_key',
          'reminders',
        ]),
      );

      final occCols = await migrated
          .customSelect('PRAGMA table_info(occurrence_cache)')
          .get();
      final occNames = occCols.map((r) => r.read<String>('name')).toSet();
      expect(
        occNames,
        containsAll(['source_type', 'source_label', 'source_account']),
      );

      final task = await migrated
          .customSelect(
            "SELECT series_id, recurrence_key FROM tasks WHERE id = 't1'",
          )
          .getSingle();
      expect(task.read<String?>('series_id'), 't1');
      expect(task.read<String?>('recurrence_key'), '2026-01-01');

      final idx = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_occurrence_cache_day'",
          )
          .get();
      expect(idx, isNotEmpty);

      final countdownCols = await migrated
          .customSelect('PRAGMA table_info(countdowns)')
          .get();
      final countdownNames = countdownCols
          .map((r) => r.read<String>('name'))
          .toSet();
      expect(countdownNames, containsAll(['linked_type', 'linked_id']));
      final countdown = await migrated
          .customSelect(
            "SELECT title, target_date, linked_type, linked_id FROM countdowns WHERE id = 'cd1'",
          )
          .getSingle();
      expect(countdown.read<String>('title'), 'Old countdown');
      expect(countdown.read<String?>('target_date'), '2027-01-01');
      expect(countdown.read<String?>('linked_type'), isNull);
      expect(countdown.read<String?>('linked_id'), isNull);
      final countdownIdx = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_countdowns_linked'",
          )
          .get();
      expect(countdownIdx, isNotEmpty);
    } finally {
      await migrated.close();
    }
  });

  test(
    'migration from v13 to v15 adds source and link columns and keeps rows',
    () async {
      final dir = Directory.systemTemp.createTempSync('ephemeron_v13mig_');
      final path = '${dir.path}/v13.db';
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final db = sqlite3.open(path);
      try {
        db.execute('''
CREATE TABLE occurrence_cache (
  id TEXT NOT NULL PRIMARY KEY,
  event_id TEXT NOT NULL,
  title TEXT,
  color_id TEXT,
  start_utc INTEGER NOT NULL,
  end_utc INTEGER NOT NULL,
  day_key TEXT NOT NULL,
  source_type TEXT NOT NULL DEFAULT 'event'
);
''');
        db.execute('''
CREATE TABLE countdowns (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL,
  type TEXT,
  template TEXT,
  target_date TEXT,
  yearly_repeat INTEGER NOT NULL DEFAULT 0,
  show_age INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  alert_offset_days INTEGER,
  alert_time_min INTEGER,
  alarm_preset TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
        db.execute(
          "INSERT INTO occurrence_cache (id, event_id, title, start_utc, end_utc, day_key) "
          "VALUES ('o1', 'e1', 'Old row', 1000, 2000, '2026-01-01');",
        );
        db.execute(
          "INSERT INTO countdowns (id, title, target_date, created_at, updated_at) "
          "VALUES ('cd1', 'Old countdown', '2027-01-01', 1, 1);",
        );
        db.execute('''
CREATE TABLE calendars (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
        db.execute('''
CREATE TABLE events (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
        db.execute('''
CREATE TABLE task_lists (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
        db.execute('''
CREATE TABLE tasks (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
        db.execute('''
CREATE TABLE folders (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
        db.execute('''
CREATE TABLE notes (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
        db.execute('''
CREATE TABLE tags (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  color TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
        db.execute('''
CREATE TABLE alarms_index (
  id TEXT NOT NULL PRIMARY KEY,
  source_type TEXT NOT NULL,
  source_id TEXT NOT NULL,
  fire_at_utc INTEGER NOT NULL,
  preset_step INTEGER,
  request_code INTEGER,
  state TEXT NOT NULL DEFAULT 'scheduled',
  kind TEXT NOT NULL DEFAULT 'alarm',
  title TEXT,
  preset TEXT
);
''');
        db.execute('PRAGMA user_version = 13;');
      } finally {
        db.close();
      }

      final migrated = AppDatabase.forTesting(NativeDatabase(File(path)));
      try {
        expect(migrated.schemaVersion, 20);
        final cols = await migrated
            .customSelect('PRAGMA table_info(occurrence_cache)')
            .get();
        final names = cols.map((r) => r.read<String>('name')).toSet();
        expect(names, containsAll(['source_label', 'source_account']));

        final row = await migrated
            .customSelect(
              "SELECT title, source_label, source_account FROM occurrence_cache WHERE id = 'o1'",
            )
            .getSingle();
        expect(row.read<String>('title'), 'Old row');
        expect(row.read<String?>('source_label'), isNull);
        expect(row.read<String?>('source_account'), isNull);

        final countdown = await migrated
            .customSelect(
              "SELECT title, target_date, linked_type, linked_id FROM countdowns WHERE id = 'cd1'",
            )
            .getSingle();
        expect(countdown.read<String>('title'), 'Old countdown');
        expect(countdown.read<String?>('target_date'), '2027-01-01');
        expect(countdown.read<String?>('linked_type'), isNull);
        expect(countdown.read<String?>('linked_id'), isNull);
      } finally {
        await migrated.close();
      }
    },
  );

  test('migration from v14 to v15 adds nullable link columns and keeps rows', () async {
    final dir = Directory.systemTemp.createTempSync('ephemeron_v14mig_');
    final path = '${dir.path}/v14.db';
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    final db = sqlite3.open(path);
    try {
      db.execute('''
CREATE TABLE countdowns (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL,
  type TEXT,
  template TEXT,
  target_date TEXT,
  yearly_repeat INTEGER NOT NULL DEFAULT 0,
  show_age INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  alert_offset_days INTEGER,
  alert_time_min INTEGER,
  alarm_preset TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
      db.execute('''
INSERT INTO countdowns (
  id, title, target_date, yearly_repeat, show_age, alarm_preset,
  created_at, updated_at
) VALUES ('cd1', 'Launch', '2026-12-31', 1, 1, 'gentle', 1000, 2000);
''');
      db.execute('''
CREATE TABLE calendars (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE events (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
      db.execute('''
CREATE TABLE task_lists (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
      db.execute('''
CREATE TABLE tasks (
  id TEXT NOT NULL PRIMARY KEY,
  remote_id TEXT
);
''');
      db.execute('''
CREATE TABLE folders (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE notes (
  id TEXT NOT NULL PRIMARY KEY,
  title TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE tags (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  color TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
      db.execute('''
CREATE TABLE alarms_index (
  id TEXT NOT NULL PRIMARY KEY,
  source_type TEXT NOT NULL,
  source_id TEXT NOT NULL,
  fire_at_utc INTEGER NOT NULL,
  preset_step INTEGER,
  request_code INTEGER,
  state TEXT NOT NULL DEFAULT 'scheduled',
  kind TEXT NOT NULL DEFAULT 'alarm',
  title TEXT,
  preset TEXT
);
''');
      db.execute('PRAGMA user_version = 14;');
    } finally {
      db.close();
    }

    final migrated = AppDatabase.forTesting(NativeDatabase(File(path)));
    try {
      expect(migrated.schemaVersion, 20);
      final cols = await migrated
          .customSelect('PRAGMA table_info(countdowns)')
          .get();
      final byName = {for (final row in cols) row.read<String>('name'): row};
      for (final name in const ['linked_type', 'linked_id']) {
        expect(byName.keys, contains(name));
        expect(byName[name]!.read<int>('notnull'), 0);
      }

      final row = await migrated
          .customSelect(
            "SELECT title, target_date, yearly_repeat, show_age, alarm_preset, "
            "linked_type, linked_id FROM countdowns WHERE id = 'cd1'",
          )
          .getSingle();
      expect(row.read<String>('title'), 'Launch');
      expect(row.read<String?>('target_date'), '2026-12-31');
      expect(row.read<int>('yearly_repeat'), 1);
      expect(row.read<int>('show_age'), 1);
      expect(row.read<String?>('alarm_preset'), 'gentle');
      expect(row.read<String?>('linked_type'), isNull);
      expect(row.read<String?>('linked_id'), isNull);

      final idx = await migrated
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_countdowns_linked'",
          )
          .get();
      expect(idx, isNotEmpty);
    } finally {
      await migrated.close();
    }
  });
}
