import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/features/notes/application/note_markdown.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/notes/presentation/note_editor_screen.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

Future<void> _insertRow(
  AppDatabase db, {
  required String id,
  required String ownerType,
  required String ownerId,
  required String path,
  String? mime,
  int? size,
}) async {
  await db
      .into(db.attachments)
      .insert(
        AttachmentsCompanion.insert(
          id: id,
          ownerType: ownerType,
          ownerId: ownerId,
          path: path,
          mime: Value(mime),
          size: Value(size),
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required AppDatabase db,
  required Directory dir,
  required SharedPreferences prefs,
  required String noteId,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        noteRepositoryProvider.overrideWithValue(
          NoteRepository(db, attachmentDir: dir),
        ),
        attachmentStoreProvider.overrideWithValue(AsyncValue.data(dir.path)),
        settingsRepositoryProvider.overrideWith(
          (ref) async => SettingsRepository(prefs),
        ),
      ],
      child: MaterialApp(home: NoteEditorScreen(noteId: noteId)),
    ),
  );
  await settle(tester);
}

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

  test('colliding hashes get distinct files and independent removal', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final noteId = await repo.createNote(title: 'Collision');
    final one = File('${dir.path}/one.bin');
    final two = File('${dir.path}/two.bin');
    // Both byte sequences hash to 31 with the 31-bit polynomial hash.
    await one.writeAsBytes([0, 31]);
    await two.writeAsBytes([1, 0]);

    final id1 = await repo.addAttachment(ownerId: noteId, sourcePath: one.path);
    final id2 = await repo.addAttachment(ownerId: noteId, sourcePath: two.path);
    final rows = await repo.attachmentsFor(noteId);
    expect(rows, hasLength(2));
    expect(rows.map((r) => r.path).toSet(), hasLength(2));
    expect(rows.first.hash, rows.last.hash);
    expect(await repo.readAttachmentBytes(id1!), [0, 31]);
    expect(await repo.readAttachmentBytes(id2!), [1, 0]);

    // Never rely on row order: map by the returned attachment id.
    final pathById = <String, String>{for (final r in rows) r.id: r.path};
    final firstPath = pathById[id1]!;
    final secondPath = pathById[id2]!;
    expect(await repo.deleteAttachment(id1, storeDir: dir.path), 1);
    expect(File(firstPath).existsSync(), isFalse);
    expect(File(secondPath).existsSync(), isTrue);
    expect(await repo.readAttachmentBytes(id2), [1, 0]);
  });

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
    expect(await repo.deleteAttachment(id1!, storeDir: dir.path), 0);
    expect(await repo.attachmentsFor(firstNote), isEmpty);
    expect(File(sharedPath).existsSync(), isTrue);
    expect((await repo.attachmentsFor(secondNote)).single.id, id2);

    // Last row gone, so the backing file is deleted exactly once.
    expect(await repo.deleteAttachment(id2!, storeDir: dir.path), 1);
    expect(await repo.attachmentsFor(secondNote), isEmpty);
    expect(File(sharedPath).existsSync(), isFalse);
    expect(await repo.deleteAttachment(id2, storeDir: dir.path), 0);
  });

  test(
    'paths outside the attachment store are never read or deleted',
    () async {
      final repo = NoteRepository(db, attachmentDir: dir);
      final nested = Directory('${dir.path}/elsewhere');
      await nested.create();
      final victim = File('${nested.path}/victim.txt');
      await victim.writeAsString('keep me');

      await _insertRow(
        db,
        id: 'crafted',
        ownerType: 'note',
        ownerId: 'gone',
        path: victim.path,
      );
      expect(
        await repo.readAttachmentBytes('crafted', storeDir: dir.path),
        isNull,
      );
      expect(await repo.deleteAttachment('crafted', storeDir: dir.path), 0);
      expect(victim.existsSync(), isTrue);
      expect(
        (await db.select(db.attachments).get()).where((r) => r.id == 'crafted'),
        isEmpty,
      );
    },
  );

  test(
    'broken symlink inside store is refused and outside file untouched',
    () async {
      final repo = NoteRepository(db, attachmentDir: dir);
      final outsideDir = await Directory.systemTemp.createTemp(
        'note-att-outside',
      );
      addTearDown(() async {
        if (await outsideDir.exists()) {
          await outsideDir.delete(recursive: true);
        }
      });
      final outside = File('${outsideDir.path}/secret.txt');
      await outside.writeAsString('do not touch');
      final broken = Link('${dir.path}/broken.txt');
      await broken.create('${outsideDir.path}/missing-target.txt');

      await _insertRow(
        db,
        id: 'broken-link',
        ownerType: 'note',
        ownerId: 'gone',
        path: broken.path,
      );

      expect(
        await repo.readAttachmentBytes('broken-link', storeDir: dir.path),
        isNull,
      );
      expect(await repo.deleteAttachment('broken-link', storeDir: dir.path), 0);
      expect(outside.existsSync(), isTrue);
      expect(await outside.readAsString(), 'do not touch');
      expect(FileSystemEntity.isLinkSync(broken.path), isTrue);
    },
  );

  test('a failed file delete keeps the row discoverable', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final blocked = Directory('${dir.path}/blocked');
    await blocked.create();
    await _insertRow(
      db,
      id: 'dir-row',
      ownerType: 'note',
      ownerId: 'gone',
      path: blocked.path,
    );
    expect(await repo.deleteAttachment('dir-row', storeDir: dir.path), 0);
    expect(
      (await db.select(db.attachments).get()).any((r) => r.id == 'dir-row'),
      isTrue,
    );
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

    expect(await repo.deleteOrphanAttachments(storeDir: dir.path), 1);
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(File(path).existsSync(), isFalse);
    expect(await repo.orphanAttachmentCount(), 0);
  });

  test('cleanup keeps files shared with live or other-owner rows', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final liveId = await repo.createNote(title: 'Live');
    final src = File('${dir.path}/shared.txt');
    await src.writeAsBytes(utf8.encode('shared body'));
    await repo.addAttachment(ownerId: liveId, sourcePath: src.path);
    final path = (await repo.attachmentsFor(liveId)).single.path;

    await _insertRow(
      db,
      id: 'orphan-shared',
      ownerType: 'note',
      ownerId: 'gone',
      path: path,
    );
    final other = File('${dir.path}/other-owner.bin');
    await other.writeAsBytes([9, 9]);
    await _insertRow(
      db,
      id: 'other-owner',
      ownerType: 'calendar',
      ownerId: 'gone',
      path: other.path,
    );

    expect(await repo.orphanAttachmentCount(), 1);
    expect(await repo.deleteOrphanAttachments(storeDir: dir.path), 1);
    expect(File(path).existsSync(), isTrue);
    expect(other.existsSync(), isTrue);
    expect((await repo.attachmentsFor(liveId)).single.path, path);
    expect(
      (await db.select(db.attachments).get()).any((r) => r.id == 'other-owner'),
      isTrue,
    );

    await (db.delete(db.notes)..where((t) => t.id.equals(liveId))).go();
    expect(await repo.deleteOrphanAttachments(storeDir: dir.path), 1);
    expect(File(path).existsSync(), isFalse);
    expect(await repo.orphanAttachmentCount(), 0);
  });

  test('cleanup deletes a path shared by two orphan rows only once', () async {
    final repo = NoteRepository(db, attachmentDir: dir);
    final shared = File('${dir.path}/two-orphans.txt');
    await shared.writeAsBytes(utf8.encode('twice'));
    for (final id in ['o1', 'o2']) {
      await _insertRow(
        db,
        id: id,
        ownerType: 'note',
        ownerId: 'gone-$id',
        path: shared.path,
      );
    }
    expect(await repo.orphanAttachmentCount(), 2);
    expect(await repo.deleteOrphanAttachments(storeDir: dir.path), 2);
    expect(shared.existsSync(), isFalse);
    expect(await db.select(db.attachments).get(), isEmpty);
  });

  test('markdown copy/export content and file names are testable', () async {
    expect(
      noteToMarkdown(title: 'Diary', body: 'Line one\nLine two'),
      '# Diary\n\nLine one\nLine two',
    );
    expect(noteToMarkdown(title: '   ', body: 'Just body'), 'Just body');
    expect(noteToMarkdown(title: 'No body'), '# No body\n\n');
    expect(markdownFileName('a/b:c*d'), 'a_b_c_d.md');
    expect(markdownFileName('  '), 'note.md');
    expect(markdownFileName('CON'), '_CON.md');
    expect(markdownFileName('con.txt'), '_con.txt.md');
    expect(markdownFileName('LPT9'), '_LPT9.md');
    expect(markdownFileName('COM1'), '_COM1.md');
    expect(markdownFileName('COM0'), 'COM0.md');
    expect(markdownFileName('a\x01b'), 'a_b.md');
  });

  testWidgets('editor shows no attachment strip for an empty note', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: dir);
    final noteId = await repo.createNote(title: 'Empty');
    await _pumpEditor(tester, db: db, dir: dir, prefs: prefs, noteId: noteId);

    expect(find.byKey(const Key('note-attachments')), findsNothing);
    expect(find.textContaining('Attachments ('), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('file details never expose the local path', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: dir);
    final noteId = await repo.createNote(title: 'Files');
    final localPath = '${dir.path}/123.txt';
    await _insertRow(
      db,
      id: 'details-row',
      ownerType: 'note',
      ownerId: noteId,
      path: localPath,
      mime: 'text/plain',
      size: 3,
    );

    await _pumpEditor(tester, db: db, dir: dir, prefs: prefs, noteId: noteId);

    expect(find.byKey(const Key('note-attachments')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('attachment-details-row')),
      findsOneWidget,
    );
    expect(find.textContaining(localPath), findsNothing);

    await tester.tap(find.byKey(const ValueKey('attachment-details-row')));
    await settle(tester);
    expect(find.text('Local path'), findsNothing);
    expect(find.text('Copy path'), findsNothing);
    expect(find.textContaining(localPath), findsNothing);
    expect(find.text('Size: 3 B'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('remove needs confirmation and deletes the shared file', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: dir);
    // File I/O must run outside the widget test's fake-async zone.
    final row = (await tester.runAsync(() async {
      final id = await repo.createNote(title: 'Files');
      final src = File('${dir.path}/doc.txt');
      await src.writeAsBytes(utf8.encode('abc'));
      await repo.addAttachment(
        ownerId: id,
        sourcePath: src.path,
        mime: 'text/plain',
      );
      return (await repo.attachmentsFor(id)).single;
    }))!;
    final noteId = row.ownerId;
    await _pumpEditor(tester, db: db, dir: dir, prefs: prefs, noteId: noteId);

    expect(find.byKey(const Key('note-attachments')), findsOneWidget);
    expect(find.byKey(ValueKey('attachment-${row.id}')), findsOneWidget);
    expect(find.textContaining(row.path), findsNothing);

    await tester.tap(find.byTooltip('Remove attachment'));
    await settle(tester);
    expect(find.text('Remove attachment?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(await repo.attachmentsFor(noteId), hasLength(1));

    await tester.tap(find.byTooltip('Remove attachment'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    // Let the repository's real file delete complete outside fake async,
    // then pump the fake zone so the UI callback continuation runs.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if ((await repo.attachmentsFor(noteId)).isEmpty) break;
    }
    await settle(tester);

    expect(await repo.attachmentsFor(noteId), isEmpty);
    expect(File(row.path).existsSync(), isFalse);
    expect(find.byKey(const Key('note-attachments')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });
}
