// Month view: event rows inside day cells, overflow count, day selection
// updating the agenda below, vertical scroll revealing it, and the empty
// state. Tapping a day selects it without leaving the month view.
import 'package:drift/drift.dart' hide isNull;
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/app/session/session_restore.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/application/calendar_state.dart';
import 'package:ephemeron/features/calendar/presentation/calendar_screen.dart';
import 'package:ephemeron/features/calendar/presentation/month_view.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart'
    show QuickAddKind;
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart'
    show QuickCreateMode;
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart'
    show quickCreateRequestProvider;
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';

Future<void> _seed(
  AppDatabase db,
  List<({String id, String title, DateTime day, int hour})> events, {
  String calendarName = 'c',
  String? googleAccount,
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          id: 'cal1',
          name: calendarName,
          googleAccount: Value(googleAccount),
          createdAt: now,
          updatedAt: now,
        ),
      );
  for (final e in events) {
    final start = DateTime(e.day.year, e.day.month, e.day.day, e.hour).toUtc();
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            id: e.id,
            calendarId: 'cal1',
            title: Value(e.title),
            startUtc: Value(start.millisecondsSinceEpoch),
            endUtc: Value(
              start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
            ),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }
}

Future<void> _seedTask(
  AppDatabase db, {
  required String title,
  required DateTime day,
}) async {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  await db
      .into(db.taskLists)
      .insert(
        TaskListsCompanion.insert(
          id: 'list1',
          name: 'Errands',
          googleAccount: const Value('gt@example.com'),
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.tasks)
      .insert(
        TasksCompanion.insert(
          id: 't1',
          listId: const Value('list1'),
          title: Value(title),
          plannedDate: Value(dateKey(day)),
          createdAt: now,
          updatedAt: now,
        ),
      );
}

class _FixedWindow extends CalendarState {
  _FixedWindow(this.window);
  final CalendarWindow window;
  @override
  CalendarWindow build() => window;
}

Future<void> _pumpMonth(
  WidgetTester tester,
  AppDatabase db,
  DateTime anchor, {
  int weekStart = SettingsRepository.defaultWeekStart,
}) async {
  final window = CalendarWindow(
    anchor: anchor,
    view: CalendarViewKind.month,
    weekStart: weekStart,
  );
  await OccurrenceRepository(
    db,
  ).rebuildWindow(windowStartUtc: window.fromUtc, windowEndUtc: window.toUtc);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        calendarStateProvider.overrideWith(() => _FixedWindow(window)),
      ],
      child: const MaterialApp(home: Scaffold(body: MonthView())),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _revealAgenda(WidgetTester tester) async {
  await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tearDown(WidgetTester tester) async {
  // Unmount and flush Drift's stream-cache timers before closing: closing
  // while a watched stream is still cached deadlocks on fake async.
  await tester.pumpWidget(Container());
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// The production weekday header row rendered by _WeekdayHeader.
///
/// Scoped finds collect the 7 labels IN ORDER instead of scanning every Text
/// in the tree (which also picks up stale or unrelated text).
Finder _weekdayHeaderRow() => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_WeekdayHeader',
      ),
      matching: find.byType(Row),
    )
    .first;

List<String> _weekdayHeaderLabels(WidgetTester tester) {
  final headerRow = _weekdayHeaderRow();
  return tester
      .widgetList<Text>(
        find.descendant(of: headerRow, matching: find.byType(Text)),
      )
      .map((t) => t.data ?? '')
      .toList();
}

/// Ordered day-number labels for the 42 cells in the month grid.
///
/// Scoped to keyed cells (month-day-...) inside MonthView, reading the
/// production month-day-number-... label, so a day number appearing both as
/// a lead cell and later in the month is not double-counted.
List<String> _gridCellDayNumbers(WidgetTester tester) {
  final cells = find.descendant(
    of: find.byType(MonthView),
    matching: find.byWidgetPredicate((w) {
      if (w is! Expanded) return false;
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('month-day-');
    }),
  );
  final cellKeys = tester
      .widgetList<Expanded>(cells)
      .map((e) => (e.key! as ValueKey<String>).value)
      .toList();
  final numbers = <String>[];
  for (final cellKey in cellKeys) {
    final dayKey = cellKey.substring('month-day-'.length);
    final numberFinder = find.descendant(
      of: find.byKey(Key('month-day-number-$dayKey')),
      matching: find.byType(Text),
    );
    numbers.add(tester.widget<Text>(numberFinder.first).data ?? '');
  }
  return numbers;
}

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('month cells show event titles for their day', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(db, [(id: 'e1', title: 'Standup', day: day, hour: 10)]);
    await _pumpMonth(tester, db, today);

    // Once in the grid cell, once in the selected-day agenda below.
    expect(find.text('Standup'), findsWidgets);
    await _tearDown(tester);
  });

  testWidgets('crowded days collapse into an overflow count', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(db, [
      for (var i = 0; i < 8; i++)
        (id: 'e$i', title: 'Event $i', day: day, hour: (8 + i) % 23),
    ]);
    await _pumpMonth(tester, db, today);

    expect(find.textContaining(RegExp(r'\+\d+ more')), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets('tapping a day selects it and updates the agenda', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    final other = day.day <= 7
        ? day.add(const Duration(days: 2))
        : day.subtract(const Duration(days: 2));
    expect(other.month, day.month);
    await _seed(db, [
      (id: 'e1', title: 'Today Thing', day: day, hour: 10),
      (id: 'e2', title: 'Later Thing', day: other, hour: 11),
    ]);
    await _pumpMonth(tester, db, today);

    await tester.tap(find.byKey(Key('month-day-${dateKey(other)}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await _revealAgenda(tester);

    expect(find.byKey(const ValueKey('month-agenda-e2')), findsOneWidget);
    expect(find.byKey(const ValueKey('month-agenda-e1')), findsNothing);
    await _tearDown(tester);
  });

  testWidgets('scrolling reveals the selected-day agenda below the grid', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(db, [(id: 'e1', title: 'Standup', day: day, hour: 10)]);
    await _pumpMonth(tester, db, today);

    await _revealAgenda(tester);

    expect(find.byKey(const Key('month-agenda-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('month-agenda-e1')), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets('selected-day agenda labels event and task sources', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(
      db,
      [(id: 'e1', title: 'Standup', day: day, hour: 10)],
      calendarName: 'Work',
      googleAccount: 'g@example.com',
    );
    await _seedTask(db, title: 'Buy milk', day: day);
    await _pumpMonth(tester, db, today);
    await _revealAgenda(tester);

    expect(find.text('Work - g@example.com'), findsOneWidget);
    expect(find.text('Errands - gt@example.com'), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets('agenda rows without a source render no blank label', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.tasks)
        .insert(
          TasksCompanion.insert(
            id: 't1',
            title: const Value('No source task'),
            plannedDate: Value(dateKey(day)),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await _pumpMonth(tester, db, today);
    await _revealAgenda(tester);

    expect(find.text('No source task'), findsWidgets);
    expect(find.byIcon(Icons.swap_horiz), findsNothing);
    expect(tester.takeException(), isNull);
    await _tearDown(tester);
  });

  testWidgets('days without events show the empty agenda state', (
    WidgetTester tester,
  ) async {
    await _seed(db, []);
    await _pumpMonth(tester, db, DateTime.now());

    await _revealAgenda(tester);

    expect(find.byKey(const Key('month-agenda-empty')), findsOneWidget);
    expect(find.text('Nothing on this day'), findsOneWidget);
    expect(find.text('Add event'), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets('habit markers fit a 320dp month grid', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = HabitRepository(db);
    final today = DateTime.now();
    await repo.createHabit(
      name: 'A long habit name',
      frequency: 'daily',
      startDate: '2020-01-01',
    );
    await _seed(db, [
      (
        id: 'e1',
        title: 'Standup',
        day: DateTime(today.year, today.month, today.day),
        hour: 10,
      ),
    ]);
    await _pumpMonth(tester, db, today);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('A long habit name'), findsWidgets);
    expect(tester.takeException(), null);
    await _tearDown(tester);
  });

  testWidgets('long-pressing a day cell creates an event at 320dp', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = DateTime.now();
    final target = DateTime(
      today.year,
      today.month,
      today.day,
    ).add(const Duration(days: 1));
    await _seed(db, []);
    await _pumpMonth(tester, db, today);

    await tester.longPress(find.byKey(Key('month-day-${dateKey(target)}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The FAB pill owns event creation: long-press sets a timed request.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MonthView)),
      listen: false,
    );
    final req = container.read(quickCreateRequestProvider);
    expect(req?.kind, QuickAddKind.event);
    expect(req?.mode, QuickCreateMode.create);
    expect(
      req?.initialStart,
      DateTime(target.year, target.month, target.day, 9),
    );
    expect(
      req?.initialEnd,
      DateTime(target.year, target.month, target.day, 10),
    );
    expect(tester.takeException(), isNull);
    await _tearDown(tester);
  });

  testWidgets('habit marker opens the action sheet and logs done', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Read',
      frequency: 'daily',
      startDate: '2020-01-01',
    );
    await _pumpMonth(tester, db, DateTime.now());
    await tester.pump(const Duration(milliseconds: 100));

    final today = habitDateKey(DateTime.now());
    final marker = find.byKey(ValueKey('month-habit-$id-$today'));
    expect(marker, findsOneWidget);
    await tester.tap(marker);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MonthView)),
      listen: false,
    );
    final request = container.read(quickCreateRequestProvider);
    expect(request?.kind, QuickAddKind.habit);
    expect(request?.entityId, id);
    expect(request?.mode, QuickCreateMode.detail);
    await _tearDown(tester);
  });

  testWidgets('hiding all-day habits removes month markers and agenda rows', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'calendar.showHabitsInAllDayViews': false,
    });
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Hidden habit',
      frequency: 'daily',
      startDate: '2020-01-01',
    );
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(db, [(id: 'e1', title: 'Standup', day: day, hour: 10)]);
    await _pumpMonth(tester, db, today);
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(ValueKey('month-habit-$id-${habitDateKey(today)}')),
      findsNothing,
    );
    expect(find.text('Hidden habit'), findsNothing);
    await _revealAgenda(tester);
    expect(find.byKey(const ValueKey('month-agenda-e1')), findsOneWidget);
    expect(find.text('Hidden habit'), findsNothing);
    await _tearDown(tester);
  });

  testWidgets('tapping an agenda event opens its details', (
    WidgetTester tester,
  ) async {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    await _seed(db, [(id: 'e1', title: 'Standup', day: day, hour: 10)]);
    await _pumpMonth(tester, db, today);
    await _revealAgenda(tester);

    await tester.tap(find.byKey(const ValueKey('month-agenda-e1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MonthView)),
      listen: false,
    );
    final request = container.read(quickCreateRequestProvider);
    expect(request?.kind, QuickAddKind.event);
    expect(request?.entityId, 'e1');
    expect(request?.mode, QuickCreateMode.detail);
    expect(request?.occurrenceStartMs != null, isTrue);
    await _tearDown(tester);
  });

  testWidgets('agenda renders events and habits on first open', (
    WidgetTester tester,
  ) async {
    final repo = HabitRepository(db);
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    // A long-running daily habit must not push today below a wall of past
    // rows: the agenda list starts at the anchor day.
    final habitId = await repo.createHabit(
      name: 'Read',
      frequency: 'daily',
      startDate: '2020-01-01',
    );
    await _seed(db, [(id: 'e1', title: 'Standup', day: day, hour: 10)]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: CalendarScreen()),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CalendarScreen)),
    );
    final notifier = container.read(calendarStateProvider.notifier);
    notifier.restore(CalendarViewKind.agenda, today);
    container.read(initialRestoreDoneProvider.notifier).markDone();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), null);
    expect(find.textContaining('Today, '), findsOneWidget);
    expect(find.text('Standup'), findsOneWidget);
    expect(
      find.byKey(ValueKey('agenda-habit-$habitId-${dateKey(day)}')),
      findsOneWidget,
    );

    // Switching away and back keeps today's rows visible.
    notifier.setView(CalendarViewKind.month);
    await tester.pump();
    notifier.setView(CalendarViewKind.agenda);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), null);
    expect(find.text('Standup'), findsOneWidget);
    await _tearDown(tester);
  });

  testWidgets(
    'month-grid weekday headers honor full order: Sunday-first vs Monday-first differ',
    (WidgetTester tester) async {
      final now = DateTime.now();

      // --- Sunday week start: headers in order are ['S','M','T','W','T','F','S'] ---
      await _pumpMonth(tester, db, now, weekStart: DateTime.sunday);
      // Re-pump to ensure widget tree is fully settled before collecting headers.
      await tester.pump();
      // Scope to the weekday header row; collect the 7 labels IN ORDER.
      final sundayHeaders = _weekdayHeaderLabels(tester);
      expect(sundayHeaders, hasLength(7));
      expect(sundayHeaders, const ['S', 'M', 'T', 'W', 'T', 'F', 'S']);

      // Unmount so the next ProviderScope creates a fresh container.
      await tester.pumpWidget(Container());
      await tester.pump();

      // --- Monday week start: headers in order are ['M','T','W','T','F','S','S'] ---
      await _pumpMonth(tester, db, now, weekStart: DateTime.monday);
      // Re-pump to ensure widget tree is fully settled before collecting headers.
      await tester.pump();
      final mondayHeaders = _weekdayHeaderLabels(tester);
      expect(mondayHeaders, hasLength(7));
      expect(mondayHeaders, const ['M', 'T', 'W', 'T', 'F', 'S', 'S']);

      // DISCRIMINATION CHECK: the two full lists must differ (first element 'S' vs 'M').
      expect(sundayHeaders, isNot(mondayHeaders));
      expect(sundayHeaders.first, 'S');
      expect(mondayHeaders.first, 'M');
      await _tearDown(tester);
    },
  );

  testWidgets('month-grid lead placement: Dec 2026 concrete dates differ', (
    WidgetTester tester,
  ) async {
    // December 2026: Dec 1 = Tuesday (Dart weekday=2).
    final anchor = DateTime(2026, 12, 1);

    // --- Sunday weekStart: grid starts Nov 29 (Sunday) ---
    await _pumpMonth(tester, db, anchor, weekStart: DateTime.sunday);
    // Scope to grid cells; a lead '29' and a later '29' are distinct.
    expect(_gridCellDayNumbers(tester).first, '29');
    expect(_gridCellDayNumbers(tester)[6], '5');

    // Unmount so the next ProviderScope creates a fresh container.
    await tester.pumpWidget(Container());
    await tester.pump();

    // --- Monday weekStart: grid starts Nov 30 (Monday) ---
    await _pumpMonth(tester, db, anchor, weekStart: DateTime.monday);
    expect(_gridCellDayNumbers(tester).first, '30');
    expect(_gridCellDayNumbers(tester)[6], '6');

    // DISCRIMINATION: the two configurations produce different first cells
    // ('29' vs '30') and different last-first-row cells ('5' vs '6').
    // If weekStart were ignored, both would show the same first cell date.
    // (Verified by swapping weekStart -> test goes red; see run log.)
    await _tearDown(tester);
  });

  testWidgets(
    'cold-start: resolved settings provider applies Monday weekStart via real CalendarScreen',
    (WidgetTester tester) async {
      // Pre-seed SharedPreferences with calendar.weekStart=Monday.
      SharedPreferences.setMockInitialValues({
        'calendar.weekStart': DateTime.monday, // Monday = 1
        'calendar.view': 'month', // render MonthView weekday header
      });

      // Let the REAL settingsRepositoryProvider resolve: no fake repository,
      // no manual SettingsRepository; cold-start from mocked SharedPreferences.
      // Pump the REAL CalendarScreen exactly as calendar_screen_ui_case.dart
      // does. We do NOT override calendarStateProvider.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: CalendarScreen()),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CalendarScreen)),
      );
      container.read(initialRestoreDoneProvider.notifier).markDone();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Assert the applied window weekStart == Monday.
      final window = container.read(calendarStateProvider);
      expect(window.weekStart, DateTime.monday);

      // The REAL settings provider resolves Monday from seeded prefs.
      final repo = await container.read(settingsRepositoryProvider.future);
      expect(repo.weekStart, DateTime.monday);

      // Assert the first header label == 'M' (Monday-first rotation).
      final headerLabels = _weekdayHeaderLabels(tester);
      expect(headerLabels, hasLength(7));
      expect(headerLabels.first, 'M');

      await _tearDown(tester);
    },
  );

  test('switching to the month view resets the anchor to today', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(calendarStateProvider.notifier);
    notifier.restore(CalendarViewKind.month, DateTime(2020, 1, 15));
    notifier.setView(CalendarViewKind.day);
    notifier.goTo(DateTime(2020, 5, 5));
    notifier.setView(CalendarViewKind.month);

    final window = container.read(calendarStateProvider);
    final now = DateTime.now();
    expect(window.view, CalendarViewKind.month);
    expect(window.anchor.year, now.year);
    expect(window.anchor.month, now.month);
    expect(window.anchor.day, now.day);
  });
}
