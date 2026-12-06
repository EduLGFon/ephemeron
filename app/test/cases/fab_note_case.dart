import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_create.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_note.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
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
    await tester.pumpAndSettle();

    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(find.text('Work'), findsWidgets);

    // Select the second entry (Work) by dragging the wheel up one item.
    await tester.drag(
      find.byKey(const ValueKey<String>('big-wheel-first')),
      const Offset(0, -DsSpace.x48),
    );
    await tester.pumpAndSettle();

    final state = _container(tester).read(quickAddControllerProvider);
    final draft = state.draft as NoteDraft;
    expect(draft.folderId, 'folder-1');
    expect(state.userSet.contains(FabField.container), isTrue);

    // Close overlay and confirm chip label shows folder name.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Work'), findsWidgets);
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
    expect(
      find.byKey(const ValueKey<String>('note-tags-tile')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('note-tags-input')),
      findsOneWidget,
    );

    // Maximized body: tall multiline field (scrolls with page, no Expanded).
    final bodySize = tester.getSize(
      find.byKey(const ValueKey<String>('note-body-field')),
    );
    expect(bodySize.height, greaterThan(60));
  });

  testWidgets('compact tag input updates draft tags', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openNote(tester);

    expect(
      find.byKey(const ValueKey<String>('note-tags-input')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('token-chips-field')),
      'work ',
    );
    await tester.pump();

    final state = _container(tester).read(quickAddControllerProvider);
    final draft = state.draft as NoteDraft;
    expect(draft.tags, ['work']);
    expect(state.userSet.contains(FabField.tag), isTrue);
    expect(
      find.byKey(const ValueKey<String>('token-chip-work')),
      findsOneWidget,
    );
  });

  testWidgets('maximized tag input updates draft tags', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openNote(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('token-chips-field')),
      '#home ',
    );
    await tester.pump();

    final draft =
        _container(tester).read(quickAddControllerProvider).draft as NoteDraft;
    expect(draft.tags, ['#home']);

    // A bare '#' is rejected by the same validation as task tags.
    await tester.enterText(
      find.byKey(const ValueKey<String>('token-chips-field')),
      '# ',
    );
    await tester.pump();
    expect(
      (_container(tester).read(quickAddControllerProvider).draft as NoteDraft)
          .tags,
      ['#home'],
    );
  });

  test(
    'buildNoteArgs sanitizes tags and createNoteFromDraft persists them',
    () async {
      final draft = NoteDraft.defaults(_fixedNow).copyWith(
        title: 'Tagged',
        tags: const <String>[' #Work ', 'work', 'home'],
      );
      expect(buildNoteArgs(draft).tags, ['Work', 'work', 'home']);

      final db = newTestDb();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      await createNoteFromDraft(container.read(_refProvider), draft);

      final notes = await db.select(db.notes).get();
      expect(notes, hasLength(1));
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
}
