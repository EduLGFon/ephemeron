import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/features/notes/application/note_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

void main() {
  late AppDatabase db;
  late Directory dir;

  setUp(() async {
    db = newTestDb();
    dir = await Directory.systemTemp.createTemp('note-attachments-test');
  });

  tearDown(() async {
    await db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('adds attachments and lists/watches them', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final noteId = await repo.createNote(title: 'With files');
    final src = File('${dir.path}/source.txt');
    await src.writeAsBytes(utf8.encode('hello world'));

    final id = await repo.addAttachment(
      ownerId: noteId,
      sourcePath: src.path,
      mime: 'text/plain',
    );
    expect(id, isNotNull);

    final rows = await repo.attachmentsFor(noteId);
    expect(rows, hasLength(1));
    expect(rows.single.id, id);
    expect(rows.single.ownerId, noteId);
    expect(rows.single.mime, 'text/plain');
    expect(rows.single.size, 11);
    expect(File(rows.single.path).existsSync(), isTrue);

    final iterator = StreamIterator(repo.watchAttachments(noteId));
    addTearDown(iterator.cancel);
    expect(await iterator.moveNext(), isTrue);
    expect(iterator.current, hasLength(1));
    expect(iterator.current.single.id, id);
  });

  test(
    'addAttachment creates a caller-supplied destination directory',
    () async {
      final repo = NoteRepository(db);
      final noteId = await repo.createNote(title: 'UI path');
      final src = File('${dir.path}/ui.txt');
      await src.writeAsBytes(utf8.encode('ui bytes'));
      final store = '${dir.path}/notes_attachments';

      expect(Directory(store).existsSync(), isFalse);
      final id = await repo.addAttachment(
        ownerId: noteId,
        sourcePath: src.path,
        destinationDir: store,
      );
      expect(id, isNotNull);
      expect(Directory(store).existsSync(), isTrue);
      final rows = await repo.attachmentsFor(noteId);
      expect(rows.single.path, startsWith(store));
      expect(File(rows.single.path).existsSync(), isTrue);
    },
  );

  test('remove is ref-count-safe for files shared by hash path', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final firstNote = await repo.createNote(title: 'First');
    final secondNote = await repo.createNote(title: 'Second');
    final bytes = List<int>.generate(64, (i) => i % 251);
    final one = File('${dir.path}/one.bin');
    final two = File('${dir.path}/two.bin');
    await one.writeAsBytes(bytes);
    await two.writeAsBytes(bytes);

    final id1 = await repo.addAttachment(
      ownerId: firstNote,
      sourcePath: one.path,
      mime: 'application/octet-stream',
    );
    final id2 = await repo.addAttachment(
      ownerId: secondNote,
      sourcePath: two.path,
      mime: 'application/octet-stream',
    );
    expect(id1, isNot(id2));
    final sharedPath = (await repo.attachmentsFor(firstNote)).single.path;
    expect((await repo.attachmentsFor(secondNote)).single.path, sharedPath);

    // First row gone, but the shared file stays for the second row.
    expect(await repo.deleteAttachment(id1!), 0);
    expect(await repo.attachmentsFor(firstNote), isEmpty);
    expect(File(sharedPath).existsSync(), isTrue);
    expect((await repo.attachmentsFor(secondNote)).single.id, id2);

    // Last row gone, so the backing file is deleted exactly once.
    expect(await repo.deleteAttachment(id2!), 1);
    expect(await repo.attachmentsFor(secondNote), isEmpty);
    expect(File(sharedPath).existsSync(), isFalse);
    expect(await repo.deleteAttachment(id2), 0);
  });

  test('orphan cleanup counts, deletes rows and removes their files', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final noteId = await repo.createNote(title: 'Temporary');
    final src = File('${dir.path}/orphan.txt');
    await src.writeAsBytes(utf8.encode('orphan body'));
    await repo.addAttachment(ownerId: noteId, sourcePath: src.path);
    final path = (await repo.attachmentsFor(noteId)).single.path;

    expect(await repo.orphanAttachmentCount(), 0);
    await (db.delete(db.notes)..where((t) => t.id.equals(noteId))).go();
    expect(await repo.orphanAttachmentCount(), 1);

    expect(await repo.deleteOrphanAttachments(), 1);
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(File(path).existsSync(), isFalse);
    expect(await repo.orphanAttachmentCount(), 0);
  });

  test('markdown copy/export content is a pure, testable value', () async {
    expect(
      noteToMarkdown(title: 'Diary', body: 'Line one\nLine two'),
      '# Diary\n\nLine one\nLine two',
    );
    expect(noteToMarkdown(title: '   ', body: 'Just body'), 'Just body');
    expect(noteToMarkdown(title: 'No body'), '# No body\n\n');
    expect(markdownFileName('a/b:c*d'), 'a_b_c_d.md');
    expect(markdownFileName('  '), 'note.md');
  });
}
