// Global search suite: per-repo search hits, empty queries,
// wildcard safety.
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/search/presentation/search_screen.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

late AppDatabase db;

Future<void> _seed(AppDatabase db) async {
  const now = 1700000000000;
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
  await EventRepository(db, OccurrenceRepository(db)).createEvent(
    calendarId: 'cal1',
    title: 'Dentist appointment',
    location: 'Downtown clinic',
  );
  final tasks = TaskRepository(db);
  final listId = await tasks.createList('Inbox');
  final taskId = await tasks.createTask(listId: listId, title: 'Buy milk');
  await tasks.setTaskTags(taskId, ['groceries']);
  await NoteRepository(db).createNote(title: 'Shopping', body: 'milk and eggs');
  await HabitRepository(db).createHabit(name: 'Read daily');
  await CountdownRepository(db)
      .createCountdown(title: 'Trip to beach', targetDate: '2027-06-01');
}

void main() {
  setUpAll(() {
    db = newTestDb();
  });
  setUp(() => resetTestDb(db));
  tearDownAll(() async {
    await db.close();
  });
  test('search finds rows across entities', () async {
    await _seed(db);
    final tasks = TaskRepository(db);
    expect(
      (await tasks.searchTasks('milk')).map((t) => t.title),
      contains('Buy milk'),
    );
    expect(await tasks.searchTasks('dentist'), isEmpty);
    expect(
      (await tasks.searchTags('groc')).map((t) => t.name),
      contains('groceries'),
    );
    expect(
      (await EventRepository(
        db,
        OccurrenceRepository(db),
      ).searchEvents('clinic')).map((e) => e.title),
      contains('Dentist appointment'),
    );
    expect(
      (await NoteRepository(db).searchNotes('eggs')).map((h) => h.note.title),
      contains('Shopping'),
    );
    expect(
      (await HabitRepository(db).searchHabits('read')).map((h) => h.name),
      contains('Read daily'),
    );
    expect(
      (await CountdownRepository(db).searchCountdowns('beach'))
          .map((c) => c.title),
      contains('Trip to beach'),
    );
  });

  test('searchNotes finds notes by derived hashtag names', () async {
    await _seed(db);
    final repo = NoteRepository(db);
    final tagged = await repo.createNote(
      title: 'Sprint plan',
      body: 'topics for #sprint42 review',
    );
    await repo.createNote(title: 'Unrelated', body: 'nothing to see');

    // Tag-relation match plus the normal body/title matches.
    expect(
      (await repo.searchNotes('sprint42')).map((h) => h.note.id),
      contains(tagged),
    );
    expect(
      (await repo.searchNotes('#sprint42')).map((h) => h.note.id),
      contains(tagged),
    );
    expect(
      (await repo.searchNotes('topics')).map((h) => h.note.id),
      contains(tagged),
    );
  });

  testWidgets('search hint cross-fades to results and settles', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(() => disposeWidgetTree(tester));
    await _seed(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SearchScreen(),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Type to search.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search-field')), 'milk');
    await settle(tester);

    expect(find.text('Type to search.'), findsNothing);
    expect(find.text('Buy milk'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a result tap returns to the shell with the edit request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(() => disposeWidgetTree(tester));
    await _seed(db);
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
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('push-search'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SearchScreen(),
                    ),
                  ),
                  child: const Text('Open search'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('push-search')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('search-field')), 'milk');
    await settle(tester);
    await tester.tap(find.text('Buy milk'));
    await settle(tester);

    expect(find.byType(SearchScreen), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('push-search'))),
    );
    final request = container.read(quickCreateRequestProvider);
    expect(request?.kind, QuickAddKind.task);
    expect(request?.entityId, isNotNull);
  });

  test('empty queries and wildcards are safe', () async {
    await _seed(db);
    final tasks = TaskRepository(db);
    expect(await tasks.searchTasks(''), isEmpty);
    expect(await tasks.searchTasks('   '), isEmpty);
    // Literal % must not match everything.
    expect(await tasks.searchTasks('%'), isEmpty);
    expect(await HabitRepository(db).searchHabits('%'), isEmpty);
  });

  test('searchEvents excludes events in disabled calendars', () async {
    await _seed(db);
    final repo = EventRepository(db, OccurrenceRepository(db));
    expect(
      (await repo.searchEvents('dentist')).map((e) => e.title),
      contains('Dentist appointment'),
    );

    await repo.setCalendarEnabled('cal1', false);
    expect(await repo.searchEvents('dentist'), isEmpty);
    expect(await repo.searchEvents('clinic'), isEmpty);
    // Event data is not deleted.
    expect(
      (await db.select(db.events).get()).map((e) => e.title),
      contains('Dentist appointment'),
    );

    await repo.setCalendarEnabled('cal1', true);
    expect(
      (await repo.searchEvents('dentist')).map((e) => e.title),
      contains('Dentist appointment'),
    );
  });
}
