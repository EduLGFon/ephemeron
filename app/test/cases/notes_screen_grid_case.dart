import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/notes/presentation/notes_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

void main() {
  Future<void> seed(AppDatabase db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'older',
            title: const Value('older'),
            body: const Value('body'),
            createdAt: now - 1000,
            updatedAt: now - 1000,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'newer',
            title: const Value('newer'),
            body: const Value('body2'),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  testWidgets('default renders grid with newest first', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seed(db);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byKey(const Key('notes-grid')), findsOneWidget);
    final titles = tester.widgetList<Text>(find.byType(Text)).toList();
    final newerIndex = titles.indexWhere((t) => t.data == 'newer');
    final olderIndex = titles.indexWhere((t) => t.data == 'older');
    expect(newerIndex, greaterThanOrEqualTo(0));
    expect(olderIndex, greaterThanOrEqualTo(0));
    expect(newerIndex, lessThan(olderIndex));

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('grid and list scroll ends clear the shell FAB', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seed(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    double bottomSpacerHeight(String viewKey) {
      final view = tester.widget<CustomScrollView>(find.byKey(Key(viewKey)));
      final last = view.slivers.last as SliverToBoxAdapter;
      return (last.child as SizedBox).height!;
    }

    expect(bottomSpacerHeight('notes-grid'), greaterThanOrEqualTo(64));
    await tester.tap(find.byTooltip('List view'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(bottomSpacerHeight('notes-list'), greaterThanOrEqualTo(64));

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(db.close);
  });

  testWidgets('prefs initialized to list renders list on first build', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notes.viewMode': 'list'});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seed(db);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byKey(const Key('notes-list')), findsOneWidget);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('toggle persists and survives new instance', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seed(db);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byKey(const Key('notes-grid')), findsOneWidget);
    await tester.tap(find.byTooltip('List view'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byKey(const Key('notes-list')), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('notes.viewMode'), 'list');

    // Fresh instance reads persisted choice.
    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byKey(const Key('notes-list')), findsOneWidget);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('folder tap opens it and breadcrumb returns to all notes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'folder',
            name: 'Work',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    await tester.tap(find.text('Work').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('No notes here'), findsOneWidget);
    expect(find.text('Work'), findsWidgets);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('notes.selectedFolder'), 'folder');

    await tester.tap(find.text('All notes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('All notes'), findsOneWidget);

    // Dispose the tree first so Drift streams cancel before the database closes.
    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('folder content cross-fade settles', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'folder',
            name: 'Work',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await seed(db);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'folder-note',
            title: const Value('Folder note'),
            body: const Value('body'),
            folderId: const Value('folder'),
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await settle(tester);
    expect(find.text('newer'), findsOneWidget);

    await tester.tap(find.text('Work').first);
    await settle(tester);

    expect(find.text('Folder note'), findsOneWidget);
    expect(find.text('newer'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() => db.close());
  });

  testWidgets('renders grid and list at 320dp with 200% text', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seed(db);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: const NotesScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byKey(const Key('notes-grid')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('List view'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byKey(const Key('notes-list')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('nested folder expands and collapses under parent', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'parent',
            name: 'Parent',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('parent'),
            name: 'Child',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('Parent'), findsOneWidget);
    expect(find.text('Child'), findsNothing);

    await tester.tap(find.byTooltip('Expand folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('Child'), findsOneWidget);

    await tester.tap(find.byTooltip('Collapse folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('Child'), findsNothing);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('leaf folder shows no expand chevron', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'leaf',
            name: 'Leaf',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('Leaf'), findsOneWidget);
    expect(find.byTooltip('Expand folder'), findsNothing);
    expect(find.byTooltip('Collapse folder'), findsNothing);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('unresolved folder load shows placeholder affordance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'parent',
            name: 'Parent',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('parent'),
            name: 'Child',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('Parent'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(find.byTooltip('Expand folder'), findsNothing);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.byTooltip('Expand folder'), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('loaded empty folder shows leaf affordance', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'leaf',
            name: 'Leaf',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('Leaf'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byTooltip('Expand folder'), findsNothing);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('tapping nested folder name navigates into it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'parent',
            name: 'Parent',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'child',
            parentId: const Value('parent'),
            name: 'Child',
            createdAt: now,
            updatedAt: now,
          ),
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: NotesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    await tester.tap(find.byTooltip('Expand folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    await tester.tap(find.text('Child'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(find.text('No notes here'), findsOneWidget);
    expect(find.text('Child'), findsWidgets);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  Future<void> insertFolder(
    AppDatabase db,
    String id,
    String name, {
    String? parentId,
    int sortOrder = 0,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: id,
            parentId: Value(parentId),
            name: name,
            sortOrder: Value(sortOrder),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> pumpNotesScreen(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const NotesScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
  }

  Future<void> openFolderMoveDialog(
    WidgetTester tester,
    String folderId,
  ) async {
    final slot = find.byKey(ValueKey('folder-slot-$folderId'));
    await tester.tap(
      find.descendant(of: slot, matching: find.byTooltip('Folder actions')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Move'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
  }

  testWidgets(
    'folder move dialog lists DFS destinations without self or descendants',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await insertFolder(db, 'source', 'Source', sortOrder: 0);
      await insertFolder(db, 'source-child', 'SourceChild', parentId: 'source');
      await insertFolder(db, 'alpha', 'Alpha', sortOrder: 1);
      await insertFolder(db, 'alpha-child', 'AlphaChild', parentId: 'alpha');
      await insertFolder(db, 'beta', 'Beta', sortOrder: 2);
      await insertFolder(db, 'beta-child', 'BetaChild', parentId: 'beta');
      await pumpNotesScreen(tester, db);

      await openFolderMoveDialog(tester, 'source');

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Move folder'), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));

      expect(inDialog('Root'), findsOneWidget);
      expect(inDialog('Source'), findsNothing);
      expect(inDialog('SourceChild'), findsNothing);

      final titles = tester
          .widgetList<ListTile>(
            find.descendant(of: dialog, matching: find.byType(ListTile)),
          )
          .map((tile) => (tile.title! as Text).data)
          .toList();
      expect(titles, <String?>[
        'Root',
        'Alpha',
        '  AlphaChild',
        'Beta',
        '  BetaChild',
      ]);

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pumpAndSettle();
      await tester.pumpWidget(Container());
      await tester.pumpAndSettle();
      await db.close();
    },
  );

  testWidgets('renaming folder updates name and keeps hierarchy', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await insertFolder(db, 'parent', 'Parent', sortOrder: 0);
    await insertFolder(db, 'child', 'Child', parentId: 'parent');
    await pumpNotesScreen(tester, db);

    final slot = find.byKey(const ValueKey('folder-slot-parent'));
    await tester.tap(
      find.descendant(of: slot, matching: find.byTooltip('Folder actions')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Rename folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    final field = find.descendant(of: dialog, matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).controller?.text, 'Parent');
    await tester.enterText(field, 'Renamed');
    await tester.tap(find.descendant(of: dialog, matching: find.text('Save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    final renamed = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('parent'))).getSingle();
    expect(renamed.name, 'Renamed');
    expect(renamed.parentId, isNull);
    final child = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('child'))).getSingle();
    expect(child.parentId, 'parent');
    expect(find.text('Renamed'), findsWidgets);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('moving folder into another folder persists new parent', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await insertFolder(db, 'source', 'Source', sortOrder: 0);
    await insertFolder(db, 'destination', 'Destination', sortOrder: 1);
    await pumpNotesScreen(tester, db);

    await openFolderMoveDialog(tester, 'source');
    final dialog = find.byType(AlertDialog);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Destination')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    final moved = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('source'))).getSingle();
    expect(moved.parentId, 'destination');

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });

  testWidgets('moving folder to root persists null parent', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await insertFolder(db, 'outer', 'Outer', sortOrder: 0);
    await insertFolder(db, 'inner', 'Inner', parentId: 'outer');
    await pumpNotesScreen(tester, db);

    await tester.tap(find.byTooltip('Expand folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('Inner'), findsOneWidget);

    await openFolderMoveDialog(tester, 'inner');
    final dialog = find.byType(AlertDialog);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Root')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    final moved = await (db.select(
      db.folders,
    )..where((t) => t.id.equals('inner'))).getSingle();
    expect(moved.parentId, isNull);

    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await db.close();
  });
}
