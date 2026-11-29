// Search operators: pure parser plus task and note filter application.
import 'package:drift/drift.dart' show Value;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/search/search_query.dart';
import 'package:ephemeron/features/search/data/note_search.dart';
import 'package:ephemeron/features/search/presentation/search_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

final DateTime clock = DateTime(2026, 11, 28, 10);

Future<void> seedTasks(TaskRepository tasks) async {
  final work = await tasks.createList('Work');
  final inbox = await tasks.createList('Inbox');
  await tasks.createTask(
    title: 'Write report',
    listId: work,
    tags: const ['work'],
    dueDate: '2026-11-28',
  );
  await tasks.createTask(
    title: 'Buy milk',
    listId: inbox,
    tags: const ['groceries'],
    dueDate: '2026-11-27',
  );
  final old = await tasks.createTask(
    title: 'Old report',
    listId: work,
    tags: const ['work'],
    dueDate: '2026-11-28',
  );
  await tasks.completeTask(old);
  await tasks.createTask(
    title: 'Future report',
    listId: work,
    tags: const ['work'],
    dueDate: '2026-11-29',
  );
  await tasks.createTask(
    title: 'No due report',
    listId: inbox,
    tags: const ['work'],
  );
  await tasks.createTask(
    title: 'Deep focus',
    listId: inbox,
    tags: const ['deep work'],
  );
}

List<String> titles(List<Task> tasks) =>
    tasks.map((t) => t.title).toList()..sort();

void main() {
  setUpAll(() {
    db = newTestDb();
  });
  setUp(() => resetTestDb(db));
  tearDownAll(() async {
    await db.close();
  });

  testWidgets('reduced motion shows operator results without pending frames', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await seedTasks(TaskRepository(db));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const SearchScreen(),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Type to search.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search-field')), 'tag:work');
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 8 && tester.binding.hasScheduledFrame; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(find.text('Type to search.'), findsNothing);
    expect(find.text('Write report'), findsOneWidget);
    expect(find.text('Buy milk'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  });

  group('parser', () {
    test('plain text stays text and empty queries stay empty', () {
      final plain = parseSearchQuery('  buy   milk ');
      expect(plain.text, 'buy milk');
      expect(plain.hasOperators, isFalse);
      expect(plain.isEmpty, isFalse);
      expect(parseSearchQuery('   ').isEmpty, isTrue);
    });

    test('parses all operators and quoted values', () {
      final f = parseSearchQuery(
        'tag:work list:"My List" due:today is:done has:attachment',
      );
      expect(f.tags, ['work']);
      expect(f.lists, ['My List']);
      expect(f.due?.kind, SearchDueKind.today);
      expect(f.status, SearchTaskStatus.done);
      expect(f.hasAttachment, isTrue);
      expect(f.text, '');
      expect(f.operators, [
        'tag:work',
        'list:My List',
        'due:today',
        'is:done',
        'has:attachment',
      ]);
      expect(parseSearchQuery("tag:'deep work'").tags, ['deep work']);
      final repeated = parseSearchQuery('tag:one tag:two list:A list:B');
      expect(repeated.tags, ['one', 'two']);
      expect(repeated.lists, ['A', 'B']);
    });

    test('unknown and invalid operators remain free text', () {
      final f = parseSearchQuery('foo:bar due:soon is:maybe has:photo tag:');
      expect(f.text, 'foo:bar due:soon is:maybe has:photo tag:');
      expect(f.hasOperators, isFalse);
      expect(f.due, isNull);
      expect(f.status, isNull);
      expect(f.hasAttachment, isFalse);
      expect(
        parseSearchQuery('milk due:2026-13-40').text,
        'milk due:2026-13-40',
      );
    });

    test('due presets and explicit dates produce inclusive ranges', () {
      expect(parseSearchQuery('due:today').due?.range(now: clock), (
        from: '2026-11-28',
        to: '2026-11-28',
      ));
      expect(parseSearchQuery('due:tomorrow').due?.range(now: clock), (
        from: '2026-11-29',
        to: '2026-11-29',
      ));
      expect(parseSearchQuery('due:week').due?.range(now: clock), (
        from: '2026-11-28',
        to: '2026-12-04',
      ));
      expect(parseSearchQuery('due:overdue').due?.range(now: clock), (
        from: null,
        to: '2026-11-27',
      ));
      expect(parseSearchQuery('due:2026-12-01').due?.range(now: clock), (
        from: '2026-12-01',
        to: '2026-12-01',
      ));
    });
  });

  group('task filters', () {
    late TaskRepository tasks;
    setUp(() {
      tasks = TaskRepository(db);
    });

    Future<List<Task>> search(String raw) async {
      final f = parseSearchQuery(raw);
      final range = f.due?.range(now: clock);
      return tasks.searchTasksFiltered(
        text: f.text,
        tagNames: f.tags,
        listNames: f.lists,
        dueFrom: range?.from,
        dueTo: range?.to,
        completed: switch (f.status) {
          SearchTaskStatus.done => true,
          SearchTaskStatus.open => false,
          null => null,
        },
        hasAttachment: f.hasAttachment,
      );
    }

    test('tag and list operators narrow results', () async {
      await seedTasks(tasks);
      expect(titles(await search('tag:work')), [
        'Future report',
        'No due report',
        'Old report',
        'Write report',
      ]);
      expect(titles(await search('list:work')), [
        'Future report',
        'Old report',
        'Write report',
      ]);
      expect(titles(await search('tag:"deep work"')), ['Deep focus']);
      expect(titles(await search('tag:missing')), isEmpty);
      expect(titles(await search('list:missing')), isEmpty);
    });

    test('due and status operators narrow results', () async {
      await seedTasks(tasks);
      expect(titles(await search('due:today')), ['Old report', 'Write report']);
      expect(titles(await search('due:tomorrow')), ['Future report']);
      expect(titles(await search('due:overdue')), ['Buy milk']);
      expect(titles(await search('due:week')), [
        'Future report',
        'Old report',
        'Write report',
      ]);
      expect(titles(await search('due:2026-11-28')), [
        'Old report',
        'Write report',
      ]);
      expect(titles(await search('tag:work is:done')), ['Old report']);
      expect(titles(await search('tag:work is:open')), [
        'Future report',
        'No due report',
        'Write report',
      ]);
    });

    test(
      'free text, unknown operators, empty and operator-only queries',
      () async {
        await seedTasks(tasks);
        expect(titles(await search('report')), [
          'Future report',
          'No due report',
          'Old report',
          'Write report',
        ]);
        expect(titles(await search('report due:today')), [
          'Old report',
          'Write report',
        ]);
        expect(titles(await search('foo:bar')), isEmpty);
        expect(titles(await search('')), isEmpty);
        expect(titles(await search('   ')), isEmpty);
        expect(titles(await search('tag:work')), isNotEmpty);
        expect(titles(await search('has:attachment')), isEmpty);
        expect(await tasks.searchTasks(''), isEmpty);
      },
    );
  });

  group('note filters', () {
    late NoteRepository notes;
    setUp(() {
      notes = NoteRepository(db);
    });

    Future<List<String>> search(NoteRepository repo, String raw) async {
      final filter = parseSearchQuery(raw);
      final hits = await searchNotesWithFilter(db, filter);
      return hits.map((h) => h.note.title).toList()..sort();
    }

    setUp(() async {
      final grocery = await notes.createNote(
        title: 'Grocery list',
        body: 'milk and eggs',
      );
      await notes.createNote(title: 'Meeting notes', body: 'agenda');
      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              id: 'att1',
              ownerType: 'note',
              ownerId: grocery,
              path: '/tmp/att1.txt',
              createdAt: 1700000000000,
            ),
          );
    });

    test('has:attachment filters through the attachments table', () async {
      expect(await search(notes, 'has:attachment'), ['Grocery list']);
      expect(await search(notes, 'milk has:attachment'), ['Grocery list']);
      expect(await search(notes, 'agenda has:attachment'), isEmpty);
    });

    test('operator-only searches return a neutral snippet', () async {
      final hits = await searchNotesWithFilter(
        db,
        parseSearchQuery('has:attachment'),
      );
      expect(hits.single.note.title, 'Grocery list');
      expect(hits.single.snippet, isEmpty);
    });

    test('limit caps results after newest-first ordering', () async {
      await db.batch((batch) {
        batch.insertAll(db.notes, [
          NotesCompanion.insert(
            id: 'oldest-match',
            title: const Value('Oldest match'),
            body: const Value('needle'),
            createdAt: 1,
            updatedAt: 1,
          ),
          NotesCompanion.insert(
            id: 'middle-match',
            title: const Value('Middle match'),
            body: const Value('needle'),
            createdAt: 2,
            updatedAt: 2,
          ),
          NotesCompanion.insert(
            id: 'newest-match',
            title: const Value('Newest match'),
            body: const Value('needle'),
            createdAt: 3,
            updatedAt: 3,
          ),
        ]);
      });

      final hits = await searchNotesWithFilter(
        db,
        parseSearchQuery('needle'),
        limit: 2,
      );
      expect(hits.map((h) => h.note.title), ['Newest match', 'Middle match']);
    });

    test('text, unknown operators, empty and task-only operators', () async {
      expect(await search(notes, 'milk'), ['Grocery list']);
      expect(await search(notes, 'agenda'), ['Meeting notes']);
      expect(await search(notes, 'foo:bar'), isEmpty);
      expect(await search(notes, ''), isEmpty);
      expect(await search(notes, 'agenda due:today'), ['Meeting notes']);
      expect(
        (await notes.searchNotes('milk')).map((h) => h.note.title),
        contains('Grocery list'),
      );
    });
  });
}
