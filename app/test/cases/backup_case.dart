// Backup suite: export/import round-trip preserves user tables,
// malformed input throws typed errors, and restore safety snapshots data.
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/features/settings/data/backup_service.dart';
import 'package:ephemeron/features/settings/data/backup_service/backup_file_store.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';
import 'package:ephemeron/features/settings/presentation/backup_section_web.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show Builder, GlobalMaterialLocalizations, MaterialApp, Text, TextButton;
import 'package:shared_preferences/shared_preferences.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

Future<Directory> _tempDirectory() async {
  final directory = await Directory.systemTemp.createTemp('ephemeron-backup-');
  addTearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return directory;
}

class _ObservingStore extends NativeBackupFileStore {
  _ObservingStore(Directory directory, this.onWrite)
    : super(directory: directory);

  final Future<void> Function(String prefix) onWrite;

  @override
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  }) async {
    await onWrite(prefix);
    return super.write(prefix: prefix, raw: raw, at: at);
  }
}

class _FailingSnapshotStore extends NativeBackupFileStore {
  _FailingSnapshotStore(Directory directory) : super(directory: directory);

  @override
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  }) async {
    if (prefix == preRestoreBackupPrefix) {
      throw const FileSystemException('Snapshot storage is unavailable');
    }
    return super.write(prefix: prefix, raw: raw, at: at);
  }
}

class _FailingRotationStore extends NativeBackupFileStore {
  _FailingRotationStore(Directory directory) : super(directory: directory);

  bool failDeletes = false;

  @override
  Future<void> delete(BackupFile file) async {
    if (failDeletes) {
      throw const FileSystemException('Rotation cleanup is unavailable');
    }
    await super.delete(file);
  }
}

Future<void> _seed(AppDatabase db) async {
  final habits = HabitRepository(db);
  final sectionId = await habits.createSection('Health');
  final habitId = await habits.createHabit(name: 'Read', sectionId: sectionId);
  await habits.logDone(habitId, '2026-03-08');

  final countdowns = CountdownRepository(db);
  await countdowns.createCountdown(
    title: 'Trip',
    targetDate: '2027-06-01',
    yearlyRepeat: true,
    showAge: true,
  );

  final focus = FocusRepository(db);
  final sessionId = await focus.startSession(durationMin: 25);
  await focus.finishSession(sessionId, note: 'deep work');

  const now = 1700000000000;
  await db
      .into(db.taskLists)
      .insert(
        TaskListsCompanion.insert(
          id: 'list1',
          name: 'Inbox',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.tags)
      .insert(
        TagsCompanion.insert(
          id: 'tag1',
          name: 'home',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.tasks)
      .insert(
        TasksCompanion.insert(
          id: 'task1',
          listId: const Value('list1'),
          title: const Value('Buy milk'),
          dueDate: const Value('2026-03-02'),
          plannedDate: const Value('2026-03-01'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.taskTags)
      .insert(TaskTagsCompanion.insert(taskId: 'task1', tagId: 'tag1'));
  await db
      .into(db.taskOccurrenceStates)
      .insert(
        TaskOccurrenceStatesCompanion.insert(
          seriesId: 'series-backup',
          occurrenceDate: '2026-03-05',
          status: 'completed',
          updatedAt: now,
        ),
      );
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal1',
          name: 'Personal',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: 'event1',
          calendarId: 'cal1',
          title: const Value('Dentist'),
          startUtc: const Value(1800000000000),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.eventAttendees)
      .insert(
        EventAttendeesCompanion.insert(
          id: 'att1',
          eventId: 'event1',
          email: 'a@example.com',
        ),
      );
  await db
      .into(db.folders)
      .insert(
        FoldersCompanion.insert(
          id: 'f1',
          name: 'Notes',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.notes)
      .insert(
        NotesCompanion.insert(
          id: 'n1',
          folderId: const Value('f1'),
          title: const Value('Shopping'),
          body: const Value('milk and eggs'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.notes)
      .insert(
        NotesCompanion.insert(
          id: 'n2',
          title: const Value('Other'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.noteLinks)
      .insert(NoteLinksCompanion.insert(fromNoteId: 'n1', toNoteId: 'n2'));
}

Future<Map<String, int>> _counts(AppDatabase db) async {
  Future<int> n(dynamic table) =>
      db.select(table as TableInfo<Table, dynamic>).get().then((r) => r.length);
  return {
    'calendars': await n(db.calendars),
    'events': await n(db.events),
    'event_attendees': await n(db.eventAttendees),
    'task_lists': await n(db.taskLists),
    'tasks': await n(db.tasks),
    'task_tags': await n(db.taskTags),
    'task_occurrence_states': await n(db.taskOccurrenceStates),
    'tags': await n(db.tags),
    'habit_sections': await n(db.habitSections),
    'habits': await n(db.habits),
    'habit_logs': await n(db.habitLogs),
    'countdowns': await n(db.countdowns),
    'focus_sessions': await n(db.focusSessions),
    'folders': await n(db.folders),
    'notes': await n(db.notes),
    'note_links': await n(db.noteLinks),
  };
}

Future<Map<String, dynamic>> _habitBackup(String name) async {
  final source = _db();
  addTearDown(source.close);
  await source
      .into(source.habits)
      .insert(
        HabitsCompanion.insert(
          id: name,
          name: name,
          createdAt: 1,
          updatedAt: 1,
        ),
      );
  return BackupService(source).exportJson();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('export/import round-trip preserves rows', () async {
    final db1 = _db();
    addTearDown(db1.close);
    await _seed(db1);
    final before = await _counts(db1);

    final service1 = BackupService(db1);
    final raw = service1.encode(await service1.exportJson());

    final db2 = _db();
    addTearDown(db2.close);
    final service2 = BackupService(db2);
    await service2.restoreJson(service2.decode(raw));
    expect(await _counts(db2), before);

    final habit = await (db2.select(
      db2.habits,
    )..where((h) => h.name.equals('Read'))).getSingle();
    expect(habit.sectionId, isNotNull);
    final log = await (db2.select(
      db2.habitLogs,
    )..where((l) => l.habitId.equals(habit.id))).getSingle();
    expect(log.done, isTrue);
    final countdown = await (db2.select(
      db2.countdowns,
    )..where((c) => c.title.equals('Trip'))).getSingle();
    expect(countdown.showAge, isTrue);
    final session = await db2.select(db2.focusSessions).getSingle();
    expect(session.note, 'deep work');
    final note = await (db2.select(
      db2.notes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(note.body, 'milk and eggs');
    final task = await (db2.select(
      db2.tasks,
    )..where((t) => t.id.equals('task1'))).getSingle();
    expect(task.title, 'Buy milk');
    expect(task.dueDate, '2026-03-02');
    expect(task.plannedDate, '2026-03-01');
    final event = await (db2.select(
      db2.events,
    )..where((e) => e.id.equals('event1'))).getSingle();
    expect(event.title, 'Dentist');
    final occState = await db2.select(db2.taskOccurrenceStates).getSingle();
    expect(occState.seriesId, 'series-backup');
    expect(occState.occurrenceDate, '2026-03-05');
    expect(occState.status, 'completed');
  });

  test('restore rejects bad input with typed errors', () async {
    final db = _db();
    addTearDown(db.close);
    final service = BackupService(db);
    expect(
      () => service.decode('[1,2]'),
      throwsA(isA<BackupFormatException>()),
    );
    expect(
      () => service.decodeBytes(null),
      throwsA(isA<BackupFormatException>()),
    );
    expect(
      () => service.restoreJson({'version': 999, 'tables': {}}),
      throwsA(isA<BackupFormatException>()),
    );
    expect(
      () => service.restoreJson({'version': 1, 'tables': []}),
      throwsA(isA<BackupFormatException>()),
    );
    expect(
      () => service.restoreJson({
        'version': 1,
        'tables': {
          'habits': [
            {'name': 'missing id'},
          ],
        },
      }),
      throwsA(isA<BackupFormatException>()),
    );
    // Failed restore leaves existing rows untouched.
    await HabitRepository(db).createHabit(name: 'Keep');
    expect(
      () => service.restoreJson({
        'version': 1,
        'tables': {
          'habits': [
            {'id': 'x'},
          ],
        },
      }),
      throwsA(isA<BackupFormatException>()),
    );
    expect(await db.select(db.habits).get(), hasLength(1));
  });

  test('backup preserves planned scheduling fields', () async {
    final db1 = _db();
    addTearDown(db1.close);
    const now = 1700000000000;
    await db1
        .into(db1.taskLists)
        .insert(
          TaskListsCompanion.insert(
            id: 'list1',
            name: 'Inbox',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db1
        .into(db1.tasks)
        .insert(
          TasksCompanion.insert(
            id: 'task1',
            listId: const Value('list1'),
            title: const Value('Plan'),
            plannedStart: const Value('2026-03-01T10:00'),
            plannedEnd: const Value('2026-03-01T11:00'),
            seriesId: const Value('series-1'),
            recurrenceKey: const Value('2026-03-02'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final svc1 = BackupService(db1);
    final raw = svc1.encode(await svc1.exportJson());

    final db2 = _db();
    addTearDown(db2.close);
    await BackupService(db2).restoreJson(BackupService(db2).decode(raw));
    final row = await (db2.select(db2.tasks)).getSingle();
    expect(row.plannedStart, '2026-03-01T10:00');
    expect(row.plannedEnd, '2026-03-01T11:00');
    expect(row.seriesId, 'series-1');
    expect(row.recurrenceKey, '2026-03-02');
  });

  test('automatic backups keep the newest five in order', () async {
    final db = _db();
    addTearDown(db.close);
    final directory = await _tempDirectory();
    final store = NativeBackupFileStore(directory: directory);
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2026, 1, 1);
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: store,
      now: () => now,
    );

    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    final manual = await service.exportToFile();
    final snapshot = await service.createPreRestoreSnapshot();
    final writtenAt = <DateTime>[now];
    for (var i = 0; i < 7; i++) {
      now = now.add(const Duration(days: 8));
      writtenAt.add(now);
      expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    }

    final files = await store.listJson();
    final automatic = files
        .where((file) => file.name.startsWith('$automaticBackupPrefix-'))
        .toList();
    expect(automatic, hasLength(5));
    expect(automatic.map((file) => file.name), [
      for (final at in writtenAt.skip(3).toList().reversed)
        backupFileName(automaticBackupPrefix, at),
    ]);
    expect(
      files.map((file) => file.name),
      containsAll([manual.name, snapshot.name]),
    );
    // Equal timestamps are non-positive elapsed time and remain due.
    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    expect((await store.listJson()).length, files.length);
    now = now.add(const Duration(seconds: 1));
    expect(await service.runAutomaticBackupIfNeeded(), isFalse);
    expect((await store.listJson()).length, files.length);
  });

  test('automatic backup only runs after more than seven days', () async {
    final db = _db();
    addTearDown(db.close);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2026, 1, 1);
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: store,
      now: () => now,
    );

    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    now = now.add(BackupService.automaticBackupInterval);
    expect(await service.runAutomaticBackupIfNeeded(), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
  });

  test('future last_backup_at still runs an automatic backup', () async {
    final db = _db();
    addTearDown(db.close);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.utc(2026, 1, 1);
    await prefs.setString(
      BackupService.lastBackupAtKey,
      now.add(const Duration(days: 1)).toIso8601String(),
    );
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: store,
      now: () => now,
    );

    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    expect(await service.lastBackupAt, now);
    expect(await store.listJson(), hasLength(1));
  });

  test('rotation cleanup failure still records the new backup', () async {
    final db = _db();
    addTearDown(db.close);
    final store = _FailingRotationStore(await _tempDirectory());
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2026, 1, 1);
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: store,
      now: () => now,
    );

    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    for (var i = 0; i < 4; i++) {
      now = now.add(const Duration(days: 8));
      expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    }
    store.failDeletes = true;
    now = now.add(const Duration(days: 8));

    expect(await service.runAutomaticBackupIfNeeded(), isTrue);
    expect(await service.lastBackupAt, now);
    final automatic = (await store.listJson())
        .where((file) => file.name.startsWith('$automaticBackupPrefix-'))
        .toList();
    expect(automatic, hasLength(6));

    now = now.add(const Duration(seconds: 1));
    expect(await service.runAutomaticBackupIfNeeded(), isFalse);
    expect(
      (await store.listJson()).where(
        (file) => file.name.startsWith('$automaticBackupPrefix-'),
      ),
      hasLength(6),
    );
  });

  test('successful file export and restore write last_backup_at', () async {
    final db = _db();
    addTearDown(db.close);
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.utc(2026, 2, 3, 4, 5, 6);
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: store,
      now: () => now,
    );

    await service.exportToFile();
    expect(
      prefs.getString(BackupService.lastBackupAtKey),
      now.toIso8601String(),
    );
    expect(await service.lastBackupAt, now);

    await prefs.remove(BackupService.lastBackupAtKey);
    await service.restoreJson(await service.exportJson());
    expect(
      prefs.getString(BackupService.lastBackupAtKey),
      now.toIso8601String(),
    );
  });

  test('metadata write failure does not fail a committed restore', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'keep',
            name: 'Keep',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final prefs = await SharedPreferences.getInstance();
    var writes = 0;
    final service = BackupService(
      db,
      preferences: prefs,
      fileStore: NativeBackupFileStore(directory: await _tempDirectory()),
      writeLastBackupAt: (_) async {
        writes++;
        throw const FileSystemException('Metadata storage is unavailable');
      },
    );

    await expectLater(
      service.restoreWithSnapshot(await _habitBackup('Replacement')),
      completes,
    );

    expect(writes, 1);
    expect((await db.select(db.habits).getSingle()).name, 'Replacement');
    expect(prefs.getString(BackupService.lastBackupAtKey), isNull);
  });

  test('pre-restore snapshot captures data before replacement', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'keep',
            name: 'Keep',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    String? nameSeenDuringSnapshot;
    final store = _ObservingStore(await _tempDirectory(), (prefix) async {
      if (prefix == preRestoreBackupPrefix) {
        nameSeenDuringSnapshot = (await db.select(db.habits).getSingle()).name;
      }
    });
    final service = BackupService(
      db,
      preferences: await SharedPreferences.getInstance(),
      fileStore: store,
    );

    await service.restoreWithSnapshot(await _habitBackup('Replacement'));

    expect(nameSeenDuringSnapshot, 'Keep');
    expect((await db.select(db.habits).getSingle()).name, 'Replacement');
    final snapshots = (await store.listJson())
        .where((file) => file.name.startsWith('$preRestoreBackupPrefix-'))
        .toList();
    expect(snapshots, hasLength(1));
    final snapshot = await service.readLocalBackup(snapshots.single);
    expect(
      ((snapshot['tables'] as Map)['habits'] as List).single['name'],
      'Keep',
    );
  });

  test('directory fsync failure does not abort a written snapshot', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'keep',
            name: 'Keep',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    var syncCalls = 0;
    final store = NativeBackupFileStore(
      directory: await _tempDirectory(),
      syncDirectory: (_) async {
        syncCalls++;
        throw const FileSystemException('Directory fsync is unavailable');
      },
    );
    final service = BackupService(
      db,
      preferences: await SharedPreferences.getInstance(),
      fileStore: store,
    );

    await service.restoreWithSnapshot(await _habitBackup('Replacement'));

    expect(syncCalls, 1);
    expect((await db.select(db.habits).getSingle()).name, 'Replacement');
    expect(
      (await store.listJson()).where(
        (file) => file.name.startsWith('$preRestoreBackupPrefix-'),
      ),
      hasLength(1),
    );
  });

  test('failed restore rolls back after writing a snapshot', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'keep',
            name: 'Keep',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final prefs = await SharedPreferences.getInstance();
    final store = NativeBackupFileStore(directory: await _tempDirectory());
    final service = BackupService(db, preferences: prefs, fileStore: store);

    await expectLater(
      service.restoreWithSnapshot({
        'version': 1,
        'tables': {
          'habits': [
            {'id': 'invalid'},
          ],
        },
      }),
      throwsA(isA<BackupFormatException>()),
    );

    expect((await db.select(db.habits).getSingle()).name, 'Keep');
    expect(prefs.getString(BackupService.lastBackupAtKey), isNull);
    expect(
      (await store.listJson()).where(
        (file) => file.name.startsWith('$preRestoreBackupPrefix-'),
      ),
      hasLength(1),
    );
  });

  test('failed pre-restore snapshot aborts without replacing data', () async {
    final db = _db();
    addTearDown(db.close);
    await db
        .into(db.habits)
        .insert(
          HabitsCompanion.insert(
            id: 'keep',
            name: 'Keep',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    final prefs = await SharedPreferences.getInstance();
    final store = _FailingSnapshotStore(await _tempDirectory());
    final service = BackupService(db, preferences: prefs, fileStore: store);

    await expectLater(
      service.restoreWithSnapshot(await _habitBackup('Replacement')),
      throwsA(isA<BackupSnapshotException>()),
    );

    expect((await db.select(db.habits).getSingle()).name, 'Keep');
    expect(prefs.getString(BackupService.lastBackupAtKey), isNull);
    expect(await store.listJson(), isEmpty);
  });

  test(
    'restore preview reports exported date version and table counts',
    () async {
      final db = _db();
      addTearDown(db.close);
      await _seed(db);
      final now = DateTime.utc(2026, 3, 8, 12);
      final backup = await BackupService(db, now: () => now).exportJson();

      final preview = BackupPreview.fromBackup(backup);

      expect(preview.version, BackupService.version);
      expect(preview.exportedAt, now);
      expect(preview.tableRowCounts['tasks'], 1);
      expect(preview.tableRowCounts['habits'], 1);
      expect(preview.tableRowCounts['notes'], 2);
      expect(
        preview.totalRows,
        preview.tableRowCounts.values.reduce((a, b) => a + b),
      );
      expect(
        () => BackupPreview.fromBackup({
          'version': 1,
          'tables': {'tasks': 'bad'},
        }),
        throwsA(isA<BackupFormatException>()),
      );
    },
  );

  testWidgets('restore preview shows counts and requires confirmation', (
    tester,
  ) async {
    bool? confirmed;
    final preview = BackupPreview(
      version: 1,
      exportedAt: DateTime.utc(2026, 3, 8, 12),
      tableRowCounts: const {'tasks': 3, 'notes': 2},
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              confirmed = await showBackupPreviewDialog(context, preview);
            },
            child: const Text('Preview'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Exported:'), findsOneWidget);
    expect(find.text('Backup version: 1'), findsOneWidget);
    expect(find.text('tasks: 3'), findsOneWidget);
    expect(find.text('notes: 2'), findsOneWidget);
    expect(
      find.textContaining('replaces all current on-device data'),
      findsOneWidget,
    );
    expect(confirmed, isNull);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(confirmed, isFalse);
  });
}
