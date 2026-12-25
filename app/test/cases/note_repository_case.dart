import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

Future<String> _eventRow(
  AppDatabase db, {
  String id = 'ev1',
  String? notes,
  String? notesOverflowNoteId,
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal1',
          name: 'c',
          createdAt: now,
          updatedAt: now,
        ),
        mode: InsertMode.insertOrIgnore,
      );
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          id: id,
          calendarId: 'cal1',
          notes: Value(notes),
          notesOverflowNoteId: Value(notesOverflowNoteId),
          createdAt: now,
          updatedAt: now,
        ),
      );
  return id;
}

Future<Event> _event(AppDatabase db, String id) {
  return (db.select(db.events)..where((e) => e.id.equals(id))).getSingle();
}

late AppDatabase db;

void main() {
  setUpAll(() async {
    db = newTestDb();
  });
  tearDownAll(() async {});
  setUp(() async {
    await resetTestDb(db);
  });
  test('nested folders, move, delete reparents to parent', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final root = await repo.createFolder('Root');
    final child = await repo.createFolder('Child', parentId: root);
    final n = await repo.createNote(title: 'N', folderId: child);
    await repo.moveFolder(child, null);
    expect((await repo.breadcrumbs(child)).map((f) => f.name), ['Child']);
    final root2 = await repo.createFolder('Root2');
    await repo.moveFolder(child, root2);
    expect((await repo.breadcrumbs(child)).map((f) => f.name), [
      'Root2',
      'Child',
    ]);
    await repo.deleteFolder(root2);
    // Child reparented to root2's parent (null); note follows folder.
    expect((await repo.breadcrumbs(child)).map((f) => f.name), ['Child']);
    final notes = await repo.notesInFolder(child);
    expect(notes.map((e) => e.id), contains(n));
  });

  test('pin, duplicate, trash and restore', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'A', body: 'hello');
    await repo.setPinned(id, true);
    final dup = await repo.duplicateNote(id);
    expect(dup, isNot(id));
    await repo.trashNote(id);
    expect(await repo.notesInFolder(null), hasLength(1));
    expect((await repo.notesInFolder(null)).single.id, dup);
    await repo.restoreNote(id);
    expect(await repo.notesInFolder(null), hasLength(2));
  });

  test('note tags round-trip, dedupe and mark the note dirty', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Tagged');
    final before = (await repo.getNote(id))!;
    expect(before.dirty, isFalse);
    expect(await repo.noteTagIds(id), isEmpty);

    // (c) Shared helper reuses an existing tag by name and creates when missing.
    // The tag itself is shared with tasks: one row in Tags.
    final workId = await TaskRepository(db).ensureTag('work');
    await repo.setNoteTags(id, [' Work ', 'work', '#home']);
    final ids = await repo.noteTagIds(id);
    expect(ids, hasLength(2));
    expect(ids, contains(workId));
    final tags = await db.select(db.tags).get();
    expect(tags.map((t) => t.name).toSet(), {'work', 'home'});

    final after = (await repo.getNote(id))!;
    expect(after.dirty, isTrue);
    expect(after.updatedAt, greaterThanOrEqualTo(before.updatedAt));
    expect(await db.select(db.outbox).get(), isEmpty);

    // (a) Same tag set is a true no-op: no updatedAt/dirty bump, no row rewrite.
    final beforeNoop = (await repo.getNote(id))!;
    await repo.setNoteTags(id, ['home', 'work']);
    final afterNoop = (await repo.getNote(id))!;
    expect((await repo.noteTagIds(id)).toSet(), ids.toSet());
    expect(await db.select(db.noteTags).get(), hasLength(2));
    expect(afterNoop.updatedAt, beforeNoop.updatedAt);
    expect(afterNoop.dirty, beforeNoop.dirty);

    // (b) Changing tags replaces rows and marks dirty/updatedAt.
    await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
      const NotesCompanion(updatedAt: Value(1000), dirty: Value(false)),
    );
    await repo.setNoteTags(id, ['home']);
    final homeId = ids.firstWhere((tagId) => tagId != workId);
    expect(await repo.noteTagIds(id), [homeId]);
    expect(await db.select(db.noteTags).get(), hasLength(1));
    final afterChange = (await repo.getNote(id))!;
    expect(afterChange.dirty, isTrue);
    expect(afterChange.updatedAt, greaterThan(1000));

    // Empty clears the relation but keeps the tag rows.
    await (db.update(db.notes)..where((n) => n.id.equals(id))).write(
      const NotesCompanion(updatedAt: Value(2000), dirty: Value(false)),
    );
    await repo.setNoteTags(id, const <String>[]);
    expect(await repo.noteTagIds(id), isEmpty);
    expect(await db.select(db.noteTags).get(), isEmpty);
    expect(await db.select(db.tags).get(), hasLength(2));
    final afterClear = (await repo.getNote(id))!;
    expect(afterClear.dirty, isTrue);
    expect(afterClear.updatedAt, greaterThan(2000));

    // Same empty set is also a no-op.
    final beforeEmptyNoop = (await repo.getNote(id))!;
    await repo.setNoteTags(id, const <String>[]);
    final afterEmptyNoop = (await repo.getNote(id))!;
    expect(afterEmptyNoop.updatedAt, beforeEmptyNoop.updatedAt);
    expect(afterEmptyNoop.dirty, beforeEmptyNoop.dirty);
  });

  test('fts search finds snippet', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    await repo.createNote(title: 'Shopping', body: 'buy oat milk and honey');
    await repo.createNote(title: 'Other', body: 'unrelated text here');
    final hits = await repo.searchNotes('oat milk');
    expect(hits.length, 1);
    expect(hits.single.note.title, 'Shopping');
    expect(hits.single.snippet.toLowerCase(), contains('oat'));
  });

  test('create derives tags from body hashtags, body unchanged', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    const body = 'Meeting notes #work #Home, follow up #work.';
    final id = await repo.createNote(title: 'Tagged', body: body);
    final note = (await repo.getNote(id))!;
    // The stored body keeps the original hashtags verbatim.
    expect(note.body, body);
    expect((await db.select(db.tags).get()).map((t) => t.name).toSet(), {
      'work',
      'home',
    });
    expect((await repo.noteTagIds(id)).toSet(), hasLength(2));
  });

  test(
    'update re-derives tags and unchanged body causes no tag churn',
    () async {
      final repo = NoteRepository(db, attachmentDir: null);
      final id = await repo.createNote(title: 'Tags', body: 'plain #alpha');
      expect((await db.select(db.tags).get()).map((t) => t.name).toSet(), {
        'alpha',
      });

      // Adding a hashtag adds the tag; removing one removes it.
      await repo.updateNote(id, body: () => 'plain #alpha #beta');
      expect((await db.select(db.tags).get()).map((t) => t.name).toSet(), {
        'alpha',
        'beta',
      });
      expect((await repo.noteTagIds(id)), hasLength(2));
      await repo.updateNote(id, body: () => 'plain text');
      expect(await repo.noteTagIds(id), isEmpty);
      // Tag rows are kept for reuse even when no note links them.
      expect((await db.select(db.tags).get()).map((t) => t.name).toSet(), {
        'alpha',
        'beta',
      });

      // An unchanged body leaves the tag relation untouched: same rows and
      // no extra setNoteTags write beyond the normal update.
      await repo.updateNote(id, body: () => 'still #gamma here');
      final rowsBefore = await db.select(db.noteTags).get();
      final noteBefore = (await repo.getNote(id))!;
      await repo.updateNote(id, body: () => 'still #gamma here');
      final rowsAfter = await db.select(db.noteTags).get();
      expect(
        rowsAfter.map((r) => '${r.noteId}:${r.tagId}').toSet(),
        rowsBefore.map((r) => '${r.noteId}:${r.tagId}').toSet(),
      );
      expect((await repo.getNote(id))!.dirty, noteBefore.dirty);

      // A title-only update never touches the tags.
      final tagIds = await repo.noteTagIds(id);
      await repo.updateNote(id, title: 'Renamed');
      expect(await repo.noteTagIds(id), tagIds);
    },
  );

  test('hashtagsFromBody parses punctuation, dupes and unicode', () {
    expect(NoteRepository.hashtagsFromBody(null), isEmpty);
    expect(NoteRepository.hashtagsFromBody(''), isEmpty);
    expect(NoteRepository.hashtagsFromBody('no tags here'), isEmpty);
    expect(NoteRepository.hashtagsFromBody('#'), isEmpty);
    expect(NoteRepository.hashtagsFromBody('Meeting #work, and #home.'), [
      'work',
      'home',
    ]);
    expect(NoteRepository.hashtagsFromBody('#Work #work #WORK'), ['work']);
    expect(NoteRepository.hashtagsFromBody('café #café naïve #naïve!'), [
      'café',
      'naïve',
    ]);
    expect(NoteRepository.hashtagsFromBody('日本語 #日本語 #中文标签;'), ['日本語', '中文标签']);
    expect(
      NoteRepository.hashtagsFromBody('mix #tag-name #tag_name #tag123!'),
      ['tag-name', 'tag_name', 'tag123'],
    );
    expect(NoteRepository.hashtagsFromBody('trailing #dash- and #under_ ok'), [
      'dash',
      'under',
    ]);
  });

  test('searchNotes matches derived tag names via the tag relation', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    // Body carries the hashtag, so both title/body LIKE and the tag
    // relation can match; the relation path is exercised below with a
    // directly-assigned tag whose name never appears in title/body.
    final derived = await repo.createNote(
      title: 'Sprint',
      body: 'planning notes #sprint42',
    );
    expect(
      (await repo.searchNotes('sprint42')).map((h) => h.note.id),
      contains(derived),
    );

    final manual = await repo.createNote(
      title: 'Grocery list',
      body: 'eggs and milk',
    );
    await repo.setNoteTags(manual, ['groceries']);
    expect(
      (await repo.searchNotes('groceries')).map((h) => h.note.id),
      contains(manual),
    );
    // Title/body matches keep working alongside tag matches.
    expect(
      (await repo.searchNotes('eggs')).map((h) => h.note.id),
      contains(manual),
    );
  });

  test(
    'searchNotes excludes a soft-deleted note matched only by tag relation',
    () async {
      final repo = NoteRepository(db, attachmentDir: null);
      final trashed = await repo.createNote(
        title: 'Archive',
        body: 'no tag words appear here',
      );
      await repo.setNoteTags(trashed, ['zparchive']);
      expect(
        (await repo.searchNotes('zparchive')).map((h) => h.note.id),
        contains(trashed),
      );

      await repo.trashNote(trashed);

      expect(
        (await repo.searchNotes('zparchive')).map((h) => h.note.id),
        isNot(contains(trashed)),
      );
    },
  );

  test(
    'ensureDescriptionNote creates, updates, and clears the same note',
    () async {
      final repo = NoteRepository(db, attachmentDir: null);
      await _eventRow(db);
      final noteId = await repo.ensureDescriptionNote('ev1', 'hello');
      expect(noteId, isNotNull);
      var note = await repo.getNote(noteId!);
      expect(note!.title, 'Event description');
      expect(note.body, 'hello');
      expect(note.linkedEventId, 'ev1');
      var event = await _event(db, 'ev1');
      expect(event.notesOverflowNoteId, noteId);

      // Idempotent for an unchanged body.
      expect(await repo.ensureDescriptionNote('ev1', 'hello'), noteId);
      await repo.ensureDescriptionNote('ev1', 'updated');
      note = await repo.getNote(noteId);
      expect(note!.body, 'updated');
      event = await _event(db, 'ev1');
      expect(event.notesOverflowNoteId, noteId);

      // Empty text clears the body but keeps the note and link.
      await repo.ensureDescriptionNote('ev1', '');
      note = await repo.getNote(noteId);
      expect(note!.body, '');
      expect(note.deletedAt, isNull);
      event = await _event(db, 'ev1');
      expect(event.notesOverflowNoteId, noteId);

      // No note is created for an empty description on a fresh event.
      await _eventRow(db, id: 'ev2');
      expect(await repo.ensureDescriptionNote('ev2', ''), isNull);
      event = await _event(db, 'ev2');
      expect(event.notesOverflowNoteId, isNull);
    },
  );

  test(
    'canonical description note updates event notes and enqueues sync',
    () async {
      final repo = NoteRepository(db, attachmentDir: null);
      await _eventRow(db, notes: 'old');
      final noteId = (await repo.ensureDescriptionNote('ev1', 'short'))!;
      final long = 'y' * 9000;
      await repo.updateNote(noteId, body: () => long);

      final event = await _event(db, 'ev1');
      expect(event.notes, NoteRepository.cappedEventNotes(long));
      expect(event.notes!.length, lessThan(long.length));
      expect(event.dirty, isTrue);
      final note = await repo.getNote(noteId);
      expect(note!.body, long);

      final outbox = await db.select(db.outbox).get();
      expect(
        outbox.where(
          (o) => o.entity == 'event' && o.entityId == 'ev1' && o.op == 'update',
        ),
        hasLength(1),
      );
    },
  );

  test('reverse sync updates every event sharing a description note', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    await _eventRow(db, id: 'ev1');
    await _eventRow(db, id: 'ev2');
    final noteId = await repo.createNote(
      title: 'Event description',
      body: 'old',
    );
    await (db.update(db.events)..where((e) => e.id.isIn(['ev1', 'ev2']))).write(
      EventsCompanion(notesOverflowNoteId: Value(noteId)),
    );

    await repo.updateNote(noteId, body: () => 'shared');

    expect((await _event(db, 'ev1')).notes, 'shared');
    expect((await _event(db, 'ev2')).notes, 'shared');
    final outbox = await db.select(db.outbox).get();
    for (final id in ['ev1', 'ev2']) {
      expect(
        outbox.where(
          (o) => o.entity == 'event' && o.entityId == id && o.op == 'update',
        ),
        hasLength(1),
      );
    }

    // A soft-deleted row never wins deterministic note-to-event resolution.
    await (db.update(db.events)..where((e) => e.id.equals('ev1'))).write(
      EventsCompanion(deletedAt: Value(1)),
    );
    expect((await repo.eventForNote(noteId))!.id, 'ev2');
  });

  test(
    'trashing a note keeps the event; deleting an event keeps the note',
    () async {
      final repo = NoteRepository(db, attachmentDir: null);
      await _eventRow(db, notes: 'description');
      final noteId = (await repo.ensureDescriptionNote('ev1', 'description'))!;

      await repo.trashNote(noteId);
      var event = await _event(db, 'ev1');
      expect(event.deletedAt, isNull);
      expect(event.notes, 'description');
      expect(event.notesOverflowNoteId, noteId);
      var note = await repo.getNote(noteId);
      expect(note!.deletedAt, isNotNull);

      await repo.restoreNote(noteId);
      final events = EventRepository(db, OccurrenceRepository(db));
      await events.deleteEvent('ev1');
      event = await _event(db, 'ev1');
      expect(event.deletedAt, isNotNull);
      note = await repo.getNote(noteId);
      expect(note!.deletedAt, isNull);
      expect(note.linkedEventId, 'ev1');
    },
  );

  test('eventForNote resolves canonical and direct event links', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    await _eventRow(db);
    final canonical = (await repo.ensureDescriptionNote('ev1', 'desc'))!;
    expect((await repo.eventForNote(canonical))!.id, 'ev1');

    await _eventRow(db, id: 'ev2');
    final direct = await repo.createNote(title: 'Prep', linkedEventId: 'ev2');
    expect((await repo.eventForNote(direct))!.id, 'ev2');
    expect(await repo.eventForNote('missing'), isNull);
  });

  test('event-linked notes listed', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    await repo.createNote(title: 'Prep', linkedEventId: 'ev1');
    await repo.createNote(title: 'Plain');
    final linked = await repo.notesForEvent('ev1');
    expect(linked.map((n) => n.title), ['Prep']);
  });

  test('watchNotesForEvent emits a newly linked note', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final iterator = StreamIterator(repo.watchNotesForEvent('ev1'));
    addTearDown(iterator.cancel);
    expect(await iterator.moveNext(), isTrue);
    expect(iterator.current, isEmpty);

    await repo.createNote(title: 'Prep', linkedEventId: 'ev1');
    expect(await iterator.moveNext(), isTrue);
    expect(iterator.current.map((n) => n.title), ['Prep']);
  });

  test('backlinks resolve [[Title]] and list incoming links', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final a = await repo.createNote(title: 'Alpha');
    final b = await repo.createNote(
      title: 'Beta',
      body: 'see [[Alpha]] and [[Missing]]',
    );
    expect(await repo.backlinks(a), hasLength(1));
    expect((await repo.backlinks(a)).first.id, b);
    expect(await repo.forwardLinks(b), hasLength(1));
    // Missing titles are ignored, not stored.
    expect(await repo.backlinks(b), isEmpty);
    // Renaming away drops the link.
    await repo.updateNote(b, body: () => 'no links');
    expect(await repo.backlinks(a), isEmpty);
  });

  test('md import uses file name as title', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final dir = await Directory.systemTemp.createTemp('ephemeron-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/ideas.md');
    await file.writeAsString('# Hello\nbody text');
    final id = await repo.importMarkdownFile(file.path);
    final note = await repo.getNote(id);
    expect(note!.title, 'ideas');
    expect(note.body, contains('Hello'));
  });

  test('notes ordered pinned first then updatedAt desc', () async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'a',
            title: const Value('a'),
            createdAt: now - 2000,
            updatedAt: now - 2000,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'b',
            title: const Value('b'),
            pinned: const Value(true),
            createdAt: now - 1000,
            updatedAt: now - 1000,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'c',
            title: const Value('c'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final repo = NoteRepository(db, attachmentDir: null);
    final notes = await repo.notesInFolder(null);
    expect(notes.map((n) => n.id).toList(), ['b', 'c', 'a']);
  });

  test('renameFolder trims, preserves hierarchy and ignores empty', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final root = await repo.createFolder('Old');
    final child = await repo.createFolder('Child', parentId: root);
    final before = await (db.select(
      db.folders,
    )..where((t) => t.id.equals(root))).getSingle();
    await repo.renameFolder(root, '  New name  ');
    final after = await (db.select(
      db.folders,
    )..where((t) => t.id.equals(root))).getSingle();
    expect(after.name, 'New name');
    expect(after.parentId, isNull);
    expect(after.updatedAt, greaterThanOrEqualTo(before.updatedAt));
    expect((await repo.breadcrumbs(child)).map((f) => f.name), [
      'New name',
      'Child',
    ]);
    await repo.renameFolder(root, '   ');
    expect(
      (await (db.select(
        db.folders,
      )..where((t) => t.id.equals(root))).getSingle()).name,
      'New name',
    );
  });

  test('moveFolder refuses cycle into descendant', () async {
    final repo = NoteRepository(db, attachmentDir: null);
    final parent = await repo.createFolder('Parent');
    final child = await repo.createFolder('Child', parentId: parent);
    await repo.moveFolder(parent, child);
    final crumbs = await repo.breadcrumbs(parent);
    expect(crumbs.map((f) => f.id).toList(), [parent]);
  });
}
