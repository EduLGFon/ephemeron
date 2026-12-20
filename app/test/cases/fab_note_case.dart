import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/notes/presentation/markdown_preview.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_create.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_note.dart';
import 'package:ephemeron/features/quick_add/presentation/open_quick_add.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_fixtures.dart';

final _fixedNow = DateTime(2026, 3, 4, 9, 20);

final _refProvider = Provider<Ref>((ref) => ref);

Folder _folder({required String id, required String name, String? parentId}) {
  return Folder(
    id: id,
    parentId: parentId,
    name: name,
    sortOrder: 0,
    createdAt: 0,
    updatedAt: 0,
  );
}

Widget _app(
  WidgetTester tester, {
  List<Folder> folders = const <Folder>[],
  Size? size,
  bool maximized = false,
}) {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  return ProviderScope(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _fixedNow),
      quickAddLocaleProvider.overrideWithValue('en'),
      foldersProvider(null).overrideWithValue(AsyncData<List<Folder>>(folders)),
    ],
    child: MaterialApp(
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: EphemeronTheme.build(
        mode: 'light',
        platformBrightness: Brightness.light,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: NoteQuickAddLayout(maximized: maximized),
        ),
      ),
    ),
  );
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(NoteQuickAddLayout)));

Future<void> _openNote(WidgetTester tester) async {
  final container = _container(tester);
  final ctrl = container.read(quickAddControllerProvider.notifier);
  ctrl.setKind(QuickAddKind.note);
  await tester.pump();
}

void main() {
  testWidgets('title and body update note draft', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openNote(tester);

    await tester.enterText(find.byType(TextField).first, 'My note');
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('note-body-field')),
      'Body text',
    );
    await tester.pump();

    final state = _container(tester).read(quickAddControllerProvider);
    expect(state.draft, isA<NoteDraft>());
    final draft = state.draft as NoteDraft;
    expect(draft.title, 'My note');
    expect(draft.body, 'Body text');
  });

  testWidgets('folder chip picker opens and selects folder', (tester) async {
    await tester.pumpWidget(
      _app(
        tester,
        folders: <Folder>[_folder(id: 'folder-1', name: 'Work')],
      ),
    );
    await _openNote(tester);

    await tester.tap(find.byKey(const ValueKey<String>('note-folder-chip')));
    await settle(tester);

    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(find.text('Work'), findsWidgets);

    // Select the second entry (Work) by dragging the wheel up one item.
    await tester.drag(
      find.byKey(const ValueKey<String>('big-wheel-first')),
      const Offset(0, -DsSpace.x48),
    );
    await settle(tester);

    final state = _container(tester).read(quickAddControllerProvider);
    final draft = state.draft as NoteDraft;
    expect(draft.folderId, 'folder-1');
    expect(state.userSet.contains(FabField.container), isTrue);

    // Close overlay and confirm chip label shows folder name.
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(find.text('Work'), findsWidgets);
  });

  testWidgets('nested folder picker flattens folders with indentation', (
    tester,
  ) async {
    final parent = _folder(id: 'p', name: 'Parent');
    final child = _folder(id: 'c', name: 'Child', parentId: 'p');
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(newTestDb()),
          quickAddClockProvider.overrideWithValue(() => _fixedNow),
          quickAddLocaleProvider.overrideWithValue('en'),
          allFoldersProvider.overrideWithValue(
            AsyncData<List<Folder>>(<Folder>[parent, child]),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: EphemeronTheme.build(
            mode: 'light',
            platformBrightness: Brightness.light,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteQuickAddLayout(maximized: false),
            ),
          ),
        ),
      ),
    );
    await _openNote(tester);

    await tester.tap(find.byKey(const ValueKey<String>('note-folder-chip')));
    await settle(tester);

    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(find.text('Parent'), findsWidgets);
    expect(find.text('  Child'), findsWidgets);
  });

  testWidgets('pin toggle updates draft', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openNote(tester);

    expect(
      (_container(tester).read(quickAddControllerProvider).draft as NoteDraft)
          .pinned,
      isFalse,
    );

    await tester.tap(find.byKey(const ValueKey<String>('note-pin-chip')));
    await tester.pump();

    final draft =
        _container(tester).read(quickAddControllerProvider).draft as NoteDraft;
    expect(draft.pinned, isTrue);
  });

  testWidgets('maximized body expands and shows setting tiles', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openNote(tester);

    expect(
      find.byKey(const ValueKey<String>('note-body-field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('note-folder-tile')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('note-pinned-tile')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('note-tags-tile')), findsNothing);
    expect(find.byKey(const ValueKey<String>('note-tags-input')), findsNothing);

    // Maximized body: tall multiline field (scrolls with page, no Expanded).
    final bodySize = tester.getSize(
      find.byKey(const ValueKey<String>('note-body-field')),
    );
    expect(bodySize.height, greaterThan(60));
  });

  testWidgets('compact layout has no separate tag input', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openNote(tester);

    // Tags come from #hashtags in the body; there is no tag editor.
    expect(find.byKey(const ValueKey<String>('note-tags-input')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('token-chips-field')),
      findsNothing,
    );
  });

  testWidgets('maximized layout has no separate tag input', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openNote(tester);

    expect(find.byKey(const ValueKey<String>('note-tags-input')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('token-chips-field')),
      findsNothing,
    );
  });

  test(
    'buildNoteArgs keeps the body and createNoteFromDraft derives tags',
    () async {
      final draft = NoteDraft.defaults(_fixedNow)
          .copyWith(title: 'Tagged', body: 'Standup notes #Work #home.');
      expect(buildNoteArgs(draft).body, 'Standup notes #Work #home.');

      final db = newTestDb();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      await createNoteFromDraft(container.read(_refProvider), draft);

      final notes = await db.select(db.notes).get();
      expect(notes, hasLength(1));
      // The body is stored verbatim; tags are derived from its hashtags.
      expect(notes.single.body, 'Standup notes #Work #home.');
      final tagIds = await container
          .read(noteRepositoryProvider)
          .noteTagIds(notes.single.id);
      expect(tagIds, hasLength(2));
      expect((await db.select(db.tags).get()).map((t) => t.name).toSet(), {
        'work',
        'home',
      });
    },
  );

  test('createNoteFromDraft resolves nested folder id', () async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = NoteRepository(db, attachmentDir: null);
    final parent = await repo.createFolder('Parent');
    final child = await repo.createFolder('Child', parentId: parent);

    final container = ProviderContainer(
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    final draft = NoteDraft.defaults(_fixedNow)
        .copyWith(title: 'Nested', folderId: child);
    await createNoteFromDraft(container.read(_refProvider), draft);

    final notes = await db.select(db.notes).get();
    expect(notes, hasLength(1));
    expect(notes.single.folderId, child);
    // No stray root folder created.
    final folders = await db.select(db.folders).get();
    expect(folders, hasLength(2));
  });

  testWidgets('compact layout has no overflow at 320dp', (tester) async {
    await tester.pumpWidget(_app(tester, size: const Size(320, 700)));
    await _openNote(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('note-body-field')),
      'Line 1\nLine 2\nLine 3',
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('empty body cannot submit but title makes it submittable', (
    tester,
  ) async {
    await tester.pumpWidget(_app(tester));
    await _openNote(tester);

    final ctrl = _container(tester).read(quickAddControllerProvider.notifier);
    expect(ctrl.canSubmit, isFalse);

    ctrl.setPlainTitle('A title');
    await tester.pump();
    expect(ctrl.canSubmit, isTrue);

    ctrl.setPlainTitle('');
    ctrl.updateDraft((d) => (d as NoteDraft).copyWith(body: 'Body only'));
    await tester.pump();
    expect(ctrl.canSubmit, isTrue);
  });

  testWidgets('state survives rebuild across compact and maximized', (
    tester,
  ) async {
    final maximized = ValueNotifier<bool>(false);
    addTearDown(maximized.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          quickAddClockProvider.overrideWithValue(() => _fixedNow),
          quickAddLocaleProvider.overrideWithValue('en'),
          foldersProvider(null)
              .overrideWith((ref) => Stream.value(const <Folder>[])),
        ],
        child: MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: EphemeronTheme.build(
            mode: 'light',
            platformBrightness: Brightness.light,
          ),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: maximized,
              builder: (context, isMax, _) => SingleChildScrollView(
                child: NoteQuickAddLayout(maximized: isMax),
              ),
            ),
          ),
        ),
      ),
    );
    await _openNote(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('note-body-field')),
      'Persistent body',
    );
    await tester.pump();

    // Switch to maximized and back; same ProviderScope keeps draft state.
    maximized.value = true;
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('note-folder-tile')),
      findsOneWidget,
    );

    maximized.value = false;
    await tester.pump();

    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('note-body-field')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, 'Persistent body');
    final draft =
        _container(tester).read(quickAddControllerProvider).draft as NoteDraft;
    expect(draft.body, 'Persistent body');
  });

  group('edit mode', () {
    late AppDatabase db;

    setUp(() {
      db = newTestDb();
    });
    tearDown(() async {
      await db.close();
    });

    Widget editApp(
      WidgetTester tester, {
      List<Folder> folders = const <Folder>[],
      List<Folder>? allFolders,
      Size? size,
      bool maximized = true,
    }) {
      if (size != null) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      return ProviderScope(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(db),
          quickAddClockProvider.overrideWithValue(() => _fixedNow),
          quickAddLocaleProvider.overrideWithValue('en'),
          foldersProvider(null)
              .overrideWithValue(AsyncData<List<Folder>>(folders)),
          if (allFolders != null)
            allFoldersProvider.overrideWithValue(
              AsyncData<List<Folder>>(allFolders),
            ),
          attachmentStoreProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: EphemeronTheme.build(
            mode: 'light',
            platformBrightness: Brightness.light,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteQuickAddLayout(maximized: maximized),
            ),
          ),
        ),
      );
    }

    Future<void> openEdit(WidgetTester tester, String noteId) async {
      final container = _container(tester);
      final ctrl = container.read(quickAddControllerProvider.notifier);
      await ctrl.open(
        QuickCreateRequest(kind: QuickAddKind.note, entityId: noteId),
      );
      await tester.pump();
      await tester.pump();
      // Existing notes open in read mode; switch to edit for editor tests.
      await tester.tap(find.byKey(const Key('fab-note-toggle-mode')));
      await tester.pump();
    }

    Future<void> openRead(WidgetTester tester, String noteId) async {
      final container = _container(tester);
      final ctrl = container.read(quickAddControllerProvider.notifier);
      await ctrl.open(
        QuickCreateRequest(kind: QuickAddKind.note, entityId: noteId),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('existing note opens in read mode by default', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(
        title: 'Loaded title',
        body: 'Loaded body',
      );
      await tester.pumpWidget(editApp(tester));
      await openRead(tester, noteId);

      expect(
        find.byKey(const ValueKey<String>('note-body-preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('note-body-field')),
        findsNothing,
      );
      expect(find.byType(MarkdownBody), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('new note stays in edit mode', (tester) async {
      await tester.pumpWidget(editApp(tester));
      await tester.pump();
      final container = _container(tester);
      final ctrl = container.read(quickAddControllerProvider.notifier);
      ctrl.setKind(QuickAddKind.note);
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('note-body-field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('note-body-preview')),
        findsNothing,
      );
    });

    testWidgets('edit loads title body folder pinned', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final folderId = await repo.createFolder('Work');
      final noteId = await repo.createNote(
        title: 'Loaded title',
        body: 'Loaded body',
        folderId: folderId,
      );
      await repo.setPinned(noteId, true);
      final folder = (await repo.childFolders(null)).single;

      await tester.pumpWidget(editApp(tester, folders: <Folder>[folder]));
      await openEdit(tester, noteId);

      expect(find.text('Loaded title'), findsWidgets);
      final body = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-body-field')),
      );
      expect(body.controller!.text, 'Loaded body');
      final draft =
          _container(tester).read(quickAddControllerProvider).draft
              as NoteDraft;
      expect(draft.pinned, isTrue);
      expect(draft.folderId, folderId);
      expect(find.text('Work'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('markdown toolbar formats selected text', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'T', body: 'hello');
      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);

      final fieldFinder = find.byKey(const ValueKey<String>('note-body-field'));
      final field = tester.widget<TextField>(fieldFinder);
      field.controller!.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.pump();

      await tester.tap(find.byTooltip('Bold'));
      await tester.pump();

      final updated = tester.widget<TextField>(fieldFinder);
      expect(updated.controller!.text, '*hello*');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('autosave persists body changes in edit mode', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'T', body: 'old');
      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);

      await tester.enterText(
        find.byKey(const ValueKey<String>('note-body-field')),
        'new body',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();

      final saved = await repo.getNote(noteId);
      expect(saved!.body, 'new body');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('attachment section shows row and remove confirms', (
      tester,
    ) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'Files');
      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              id: 'a1',
              ownerType: 'note',
              ownerId: noteId,
              path: '/tmp/fake.txt',
              mime: const Value('text/plain'),
              size: const Value(3),
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );

      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);
      await settle(tester);

      expect(find.byKey(const Key('note-attachments')), findsOneWidget);
      expect(find.textContaining('Attachments ('), findsOneWidget);

      final removeFinder = find.byTooltip('Remove attachment');
      await tester.ensureVisible(removeFinder);
      await tester.tap(removeFinder);
      await settle(tester);
      expect(find.text('Remove attachment?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect((await repo.attachmentsFor(noteId)).length, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('link section shows missing linked event and links', (
      tester,
    ) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(
        title: 'Linked',
        body: 'see [[Other]]',
      );
      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);
      await settle(tester);

      expect(find.text('Other +'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('delete schedules trash with undo', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'Trash me');
      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);
      await settle(tester);

      final del = find.byKey(const Key('fab-note-delete'));
      await tester.ensureVisible(del);
      await tester.tap(del);
      await settle(tester);

      expect(find.text('Note trashed'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('folder move persists via autosave', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final folderId = await repo.createFolder('Work');
      final noteId = await repo.createNote(title: 'T', body: 'b');
      final folder = (await repo.childFolders(null)).single;
      await tester.pumpWidget(editApp(tester, folders: <Folder>[folder]));
      await openEdit(tester, noteId);

      // Move folder via controller (same path the picker uses).
      final container = _container(tester);
      container
          .read(quickAddControllerProvider.notifier)
          .updateDraft(
            (d) => (d as NoteDraft).copyWith(folderId: folderId),
            userField: FabField.container,
          );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      await settle(tester);

      final saved = await repo.getNote(noteId);
      expect(saved!.folderId, folderId);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('existing note moves to nested folder via picker', (
      tester,
    ) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final parentId = await repo.createFolder('Parent');
      final childId = await repo.createFolder('Child', parentId: parentId);
      final noteId = await repo.createNote(title: 'T', body: 'b');
      final parent = (await repo.childFolders(null)).single;
      final child = (await repo.childFolders(parentId)).single;

      await tester.pumpWidget(
        editApp(tester, maximized: false, allFolders: <Folder>[parent, child]),
      );
      await openEdit(tester, noteId);

      await tester.tap(find.byKey(const ValueKey<String>('note-folder-chip')));
      await settle(tester);
      expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);

      // Wheel entries are None, Parent, Child in DFS order.
      final wheel = find.byKey(const ValueKey<String>('big-wheel-first'));
      await tester.drag(wheel, const Offset(0, -DsSpace.x48));
      await settle(tester);
      await tester.drag(wheel, const Offset(0, -DsSpace.x48));
      await settle(tester);

      final draft =
          _container(tester).read(quickAddControllerProvider).draft
              as NoteDraft;
      expect(draft.folderId, childId);

      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.text('Child'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 900));
      await settle(tester);
      final saved = await repo.getNote(noteId);
      expect(saved!.folderId, childId);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('duplicate creates a new note', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'Orig', body: 'body');
      await tester.pumpWidget(editApp(tester));
      await openEdit(tester, noteId);
      await settle(tester);

      final dup = find.byKey(const Key('fab-note-duplicate'));
      await tester.ensureVisible(dup);
      await tester.tap(dup);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final notes = await db.select(db.notes).get();
      expect(notes.length, 2);
      expect(notes.map((n) => n.title), contains('Orig (copy)'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('note helpers set typed FAB edit requests', (tester) async {
      final repo = NoteRepository(db, attachmentDir: null);
      final noteId = await repo.createNote(title: 'Tap me');
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => ListView(
                children: <Widget>[
                  TextButton(
                    onPressed: () =>
                        openQuickAddNoteEditContext(context, noteId: noteId),
                    child: const Text('Open note'),
                  ),
                  TextButton(
                    onPressed: () => openQuickAddNoteEditContext(
                      context,
                      noteId: noteId,
                      linkedEventId: 'ev1',
                    ),
                    child: const Text('Open linked note'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.text('Open note')),
        listen: false,
      );

      await tester.tap(find.text('Open note'));
      await tester.pump();
      var request = container.read(quickCreateRequestProvider);
      expect(request?.kind, QuickAddKind.note);
      expect(request?.entityId, noteId);
      expect(request?.mode, QuickCreateMode.edit);
      expect(request?.linkedType, isNull);

      await tester.tap(find.text('Open linked note'));
      await tester.pump();
      request = container.read(quickCreateRequestProvider);
      expect(request?.entityId, noteId);
      expect(request?.linkedType, 'event');
      expect(request?.linkedId, 'ev1');
    });
  });
}
