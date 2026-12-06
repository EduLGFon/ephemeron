import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/app/shell/modal_visibility.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/wheel_picker.dart';
import 'package:ephemeron/core/ui/app_sheet.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

Widget _harness({
  required List<int> primary,
  List<int> secondary = const <int>[5, 6, 7],
  int currentIndex = 0,
  double textScale = 1,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
  ValueChanged<int>? onSelected,
  VoidCallback? onMore,
  VoidCallback? onSettings,
  Widget? content,
}) {
  return ProviderScope(
    overrides: [appDatabaseProvider.overrideWithValue(db)],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(textScale),
          padding: padding,
          viewInsets: viewInsets,
        ),
        child: AdaptiveShell(
          currentIndex: currentIndex,
          content: content ?? const Center(child: Text('Body')),
          primary: primary,
          secondary: secondary,
          onDestinationSelected: onSelected ?? (_) {},
          onMore: onMore ?? () {},
          onSettings: onSettings ?? () {},
        ),
      ),
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Pumps the quick-create pill in an isolated scope. [extra] is stacked above
/// the pill and is used by the z-order test to host a modal entity sheet.
Future<ProviderContainer> _pumpPill(
  WidgetTester tester, {
  Size size = const Size(500, 900),
  Widget? extra,
  List<Calendar> calendars = const <Calendar>[],
}) async {
  _setSize(tester, size);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      taskListsProvider.overrideWith((ref) => Stream.value(const <TaskList>[])),
      calendarsProvider.overrideWith((ref) => Stream.value(calendars)),
      habitSectionsProvider.overrideWith(
        (ref) => Stream.value(const <HabitSection>[]),
      ),
      settingsRepositoryProvider.overrideWith(
        (ref) async => SettingsRepository(prefs),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(
            children: <Widget>[
              const Center(child: QuickAddPill()),
              ?extra,
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return container;
}

const Key pillKey = ValueKey<String>('quick-create-pill');
const Key pillInputKey = ValueKey<String>('quick-create-input');
const Key pillCardKey = ValueKey<String>('quick-create-card');
const Key pillHandleKey = ValueKey<String>('quick-create-drag-handle');
const Key pillLayerKey = ValueKey<String>('quick-create-layer');
const Key pillBarrierKey = ValueKey<String>('quick-create-barrier');

Future<void> _jumpPillWheel(
  WidgetTester tester,
  String wheelKey,
  int index,
) async {
  final finder = find.byKey(ValueKey<String>(wheelKey));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  final wheel = tester.widget<ListWheelScrollView>(
    find.descendant(of: finder, matching: find.byType(ListWheelScrollView)),
  );
  (wheel.controller! as FixedExtentScrollController).jumpToItem(index);
  await tester.pumpAndSettle();
}

NavigationBar _bar(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar));

/// Opacity of the label fade inside the destination that shows [label].
double _labelOpacity(WidgetTester tester, String label) =>
    _labelFade(tester, label).opacity.value;

FadeTransition _labelFade(WidgetTester tester, String label) {
  return tester.widget<FadeTransition>(
    find
        .ancestor(of: find.text(label), matching: find.byType(FadeTransition))
        .first,
  );
}

late AppDatabase db;

void main() {
  setUpAll(() async {
    db = newTestDb();
  });
  setUp(() {});
  tearDownAll(() async {
    await db.close();
  });
  setUp(() async {
    await resetTestDb(db);
  });
  testWidgets('compact width uses bottom navigation and a quick-create pill', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Focus'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('medium width uses a navigation rail', (tester) async {
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('expanded width uses a labelled sidebar', (tester) async {
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

    expect(find.byKey(const ValueKey<String>('shell-sidebar')), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Ephemeron'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('primary destinations follow the persisted order', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[4, 0, 1, 2, 3]));

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      bar.destinations.map((d) => (d as NavigationDestination).label).toList(),
      <String>['Focus', 'Today', 'Tasks', 'Calendar', 'Habits', 'More'],
    );

    int? selected;
    await tester.pumpWidget(
      _harness(
        primary: const <int>[4, 0, 1, 2, 3],
        onSelected: (value) => selected = value,
      ),
    );
    await tester.tap(find.text('Tasks'));
    await tester.pump();
    expect(selected, 1);
  });

  testWidgets('Stream appears only when enabled in the secondary list', (
    tester,
  ) async {
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(find.text('Stream'), findsNothing);

    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7, 8],
      ),
    );
    expect(find.text('Stream'), findsOneWidget);
    expect(find.text('Countdowns'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
  });

  testWidgets('320dp at 200% text hides labels instead of clipping', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 640));
    await tester.pumpWidget(
      _harness(primary: const <int>[0, 1, 2, 3, 4], textScale: 2),
    );

    expect(tester.takeException(), isNull);
    final bar = _bar(tester);
    expect(bar.destinations, hasLength(6));
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.alwaysHide,
      reason: 'narrow widths must not wrap six destination labels',
    );
    for (final label in <String>[
      'Today',
      'Tasks',
      'Calendar',
      'Habits',
      'Focus',
      'More',
    ]) {
      expect(find.text(label), findsOneWidget);
      expect(_labelOpacity(tester, label), 0, reason: '$label stays hidden');
    }
    // Hiding labels must not drop tooltips or semantics.
    final tooltips = tester
        .widgetList<Tooltip>(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.byType(Tooltip),
          ),
        )
        .map((tooltip) => tooltip.message)
        .toList();
    expect(tooltips, hasLength(6));
    expect(tooltips, contains('Today (1)'));
    expect(tooltips, contains('More (C)'));
    // The faded label stays in the semantics tree for screen readers.
    expect(_labelFade(tester, 'Today').alwaysIncludeSemantics, isTrue);
  });

  testWidgets('411dp at normal text keeps compact labels visible', (
    tester,
  ) async {
    _setSize(tester, const Size(411, 891));
    await tester.pumpWidget(
      _harness(primary: const <int>[0, 1, 2, 3, 4], textScale: 1),
    );

    expect(tester.takeException(), isNull);
    final bar = _bar(tester);
    expect(bar.destinations, hasLength(6));
    expect(
      bar.labelBehavior,
      NavigationDestinationLabelBehavior.alwaysShow,
      reason: 'labels must remain visible at normal phone widths',
    );
    for (final label in <String>['Today', 'Tasks', 'Calendar', 'More']) {
      expect(find.text(label), findsOneWidget);
      expect(_labelOpacity(tester, label), 1, reason: '$label stays visible');
    }
  });

  testWidgets('selected indicator stays inside the bar at 320dp/200%', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 640));
    for (final slot in <int>[0, 4]) {
      await tester.pumpWidget(
        _harness(
          primary: const <int>[0, 1, 2, 3, 4],
          currentIndex: slot,
          textScale: 2,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final bar = tester.getRect(find.byType(NavigationBar));
      final indicator = tester.getRect(
        find.byType(NavigationIndicator).at(slot),
      );
      // Six destinations leave a slot narrower than the 64dp Material default,
      // so the indicator is clamped to the slot and must stay on screen for
      // both the first and last destination.
      expect(indicator.left, greaterThanOrEqualTo(bar.left));
      expect(indicator.right, lessThanOrEqualTo(bar.right));
      expect(indicator.width, lessThanOrEqualTo(bar.width / 6 + 0.01));
      expect(indicator.width, greaterThan(0));
    }
  });

  testWidgets('compact bar keeps destinations above the bottom inset', (
    tester,
  ) async {
    _setSize(tester, const Size(411, 891));
    // Three-button Android navigation bars reserve about this much space.
    const gestureInset = 48.0;
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        padding: const EdgeInsets.only(bottom: gestureInset),
      ),
    );

    final bar = tester.getRect(find.byType(NavigationBar));
    final icon = tester.getRect(find.byIcon(Icons.today_outlined));
    // NavigationBar owns a bottom SafeArea; its content must stay clear of the
    // gesture area instead of painting under it.
    expect(icon.bottom, lessThanOrEqualTo(bar.bottom - gestureInset));
  });

  testWidgets('pushed pages keep a back affordance over the shell', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        content: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Pushed')),
                    body: const Text('Pushed body'),
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Pushed body'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Body'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets(
    'expanded quick-create pill does not overflow at small viewport with keyboard',
    (tester) async {
      _setSize(tester, const Size(360, 800));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            taskListsProvider.overrideWith(
              (ref) => Stream.value(const <TaskList>[]),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(
                viewInsets: EdgeInsets.only(bottom: 320),
              ),
              child: AdaptiveShell(
                currentIndex: 0,
                content: const Center(child: Text('Body')),
                primary: const <int>[0, 1, 2, 3, 4],
                secondary: const <int>[5, 6, 7],
                onDestinationSelected: (_) {},
                onMore: () {},
                onSettings: () {},
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey<String>('quick-create-input')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('quick-create pill creates a habit', (tester) async {
    _setSize(tester, const Size(500, 800));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          calendarsProvider.overrideWith(
            (ref) => Stream.value(const <Calendar>[]),
          ),
          habitSectionsProvider.overrideWith(
            (ref) => Stream.value(const <HabitSection>[]),
          ),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Center(child: QuickAddPill())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final kindWheel = tester.widget<ListWheelScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
        matching: find.byType(ListWheelScrollView),
      ),
    );
    (kindWheel.controller! as FixedExtentScrollController).jumpToItem(2);
    await tester.pumpAndSettle();

    // Weekdays plus a custom mask are exposed in the pill, not only in the
    // full habit editor.
    await _jumpPillWheel(tester, 'quick-create-habit-frequency-wheel', 1);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('quick-create-habit-days-wheel')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('quick-create-habit-day-0')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey<String>('quick-create-input')),
      'Drink water',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-submit')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final habits = await db.select(db.habits).get();
    expect(habits, hasLength(1));
    expect(habits.single.name, 'Drink water');
    expect(habits.single.frequency, 'weekdays');
    expect(habits.single.weekdaysMask, 126);
  });

  testWidgets('quick-create pill creates a countdown', (tester) async {
    _setSize(tester, const Size(500, 800));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          calendarsProvider.overrideWith(
            (ref) => Stream.value(const <Calendar>[]),
          ),
          habitSectionsProvider.overrideWith(
            (ref) => Stream.value(const <HabitSection>[]),
          ),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Center(child: QuickAddPill())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final kindWheel = tester.widget<ListWheelScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
        matching: find.byType(ListWheelScrollView),
      ),
    );
    (kindWheel.controller! as FixedExtentScrollController).jumpToItem(3);
    await tester.pumpAndSettle();

    await _jumpPillWheel(tester, 'quick-create-countdown-yearly-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-countdown-show-age-wheel', 1);

    await tester.enterText(
      find.byKey(const ValueKey<String>('quick-create-input')),
      'Trip',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-submit')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final countdowns = await db.select(db.countdowns).get();
    expect(countdowns, hasLength(1));
    expect(countdowns.single.title, 'Trip');
    expect(countdowns.single.yearlyRepeat, isTrue);
    expect(countdowns.single.showAge, isTrue);
  });

  testWidgets(
    'quick-create pill falls back to event editor when no writable calendar exists',
    (tester) async {
      _setSize(tester, const Size(500, 800));
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            taskListsProvider.overrideWith(
              (ref) => Stream.value(const <TaskList>[]),
            ),
            settingsRepositoryProvider.overrideWith(
              (ref) async => SettingsRepository(prefs),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: Center(child: QuickAddPill())),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final kindWheel = tester.widget<ListWheelScrollView>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
          matching: find.byType(ListWheelScrollView),
        ),
      );
      (kindWheel.controller! as FixedExtentScrollController).jumpToItem(1);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('quick-create-input')),
        'No calendar event',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('quick-create-submit')),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('No calendar event'), findsWidgets);
      expect(await db.select(db.events).get(), isEmpty);

      await tester.pumpWidget(Container());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('quick-create pill saves all-day event options', (tester) async {
    final repo = EventRepository(db, OccurrenceRepository(db));
    final calendarId = await repo.createCalendar('Work');
    final calendar = await (db.select(
      db.calendars,
    )..where((c) => c.id.equals(calendarId))).getSingle();

    await _pumpPill(tester, calendars: <Calendar>[calendar]);
    await tester.tap(find.byKey(pillKey));
    await tester.pumpAndSettle();

    await _jumpPillWheel(tester, 'quick-create-kind-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-all-day-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-duration-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-event-repeat-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-color-wheel', 1);

    await tester.enterText(find.byKey(pillInputKey), 'Offsite');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-submit')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final events = await db.select(db.events).get();
    expect(events, hasLength(1));
    final event = events.single;
    expect(event.title, 'Offsite');
    expect(event.calendarId, calendarId);
    expect(event.isAllDay, isTrue);
    expect(event.rrule, 'FREQ=DAILY');
    expect(event.colorId, '1');
    expect(event.endDate, isNot(event.startDate));
  });

  testWidgets(
    'expanded pill barrier fills the shell and the card stays on screen',
    (tester) async {
      _setSize(tester, const Size(400, 800));
      await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));

      await tester.tap(find.byKey(pillKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final barrier = tester.getRect(find.byKey(pillBarrierKey));
      expect(barrier.width, greaterThan(300));
      expect(barrier.height, greaterThan(400));

      final card = tester.getRect(find.byKey(pillCardKey));
      expect(card.left, greaterThanOrEqualTo(0));
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.right, lessThanOrEqualTo(400));
      expect(card.bottom, lessThanOrEqualTo(800));
      expect(tester.takeException(), isNull);

      // Dispose the watched Drift stream inside the test so its zero-delay
      // cleanup timer cannot outlive the fake-async zone.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'expanded pill keeps every task option in compact wheels without repeated headers',
    (tester) async {
      await _pumpPill(tester);
      await tester.tap(find.byKey(pillKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      for (final wheel in <String>[
        'quick-create-kind-wheel',
        'quick-create-date-wheel',
        'quick-create-time-hour-wheel',
        'quick-create-time-minute-wheel',
        'quick-create-planned-wheel',
        'quick-create-prio-wheel',
        'quick-create-repeat-wheel',
        'quick-create-reminder-wheel',
        'quick-create-alarm-wheel',
        'quick-create-pinned-wheel',
      ]) {
        expect(
          find.byKey(ValueKey<String>(wheel)),
          findsOneWidget,
          reason: wheel,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('quick-create-list-wheel')),
        findsNothing,
      );
      expect(find.byKey(pillInputKey), findsOneWidget);

      // Headers name the field once; the selected value lives in the wheel.
      String header(String key) =>
          tester.widget<Text>(find.byKey(ValueKey<String>(key))).data!;
      expect(header('quick-create-kind-label'), 'Type');
      expect(header('quick-create-date-label'), 'Date');
      expect(header('quick-create-time-label'), 'Time');
      expect(header('quick-create-planned-label'), 'Planned');
      expect(header('quick-create-prio-label'), 'Priority');

      // The old decorative header icons and the input prefix icon are gone.
      expect(
        find.byKey(const ValueKey<String>('quick-create-kind-icon')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-prio-icon')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-selector-grid')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('priority wheel labels priority names with the shared palette', (
    tester,
  ) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final wheel = tester.widget<WheelPicker<int>>(
      find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
    );
    expect(wheel.items.map((item) => item.label), <String>[
      'Unclassified',
      'Max',
      'High',
      'Medium',
      'Low',
    ]);
    for (final item in wheel.items) {
      expect(item.color, isNull);
      expect(item.icon, isNull);
    }

    final prioWheel = tester.widget<ListWheelScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
        matching: find.byType(ListWheelScrollView),
      ),
    );
    (prioWheel.controller! as FixedExtentScrollController).jumpToItem(1);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<WheelPicker<int>>(
            find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
          )
          .value,
      1,
    );
  });

  testWidgets('tapping outside the expanded pill dismisses it', (tester) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(pillInputKey), findsOneWidget);

    // Tap the top-left of the screen, well clear of the bottom-anchored card.
    await tester.tapAt(const Offset(20, 80));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(pillInputKey), findsNothing);
    expect(find.byKey(pillKey), findsOneWidget);
  });

  testWidgets(
    'drag up expands the pill to fullscreen and drag down restores it',
    (tester) async {
      await _pumpPill(tester);
      await tester.tap(find.byKey(pillKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final normal = tester.getRect(find.byKey(pillCardKey));
      expect(
        find.byKey(const ValueKey<String>('quick-create-selector-grid')),
        findsNothing,
      );

      await tester.drag(find.byKey(pillHandleKey), const Offset(0, -120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final fullscreen = tester.getRect(find.byKey(pillCardKey));
      expect(fullscreen.height, greaterThan(normal.height + 40));
      expect(fullscreen.top, greaterThanOrEqualTo(0));
      expect(fullscreen.bottom, lessThanOrEqualTo(900));
      // Maximized: the horizontal strip becomes a wrapping grid so every
      // option is arranged on screen.
      expect(
        find.byKey(const ValueKey<String>('quick-create-selector-grid')),
        findsOneWidget,
      );

      await tester.drag(find.byKey(pillHandleKey), const Offset(0, 120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final restored = tester.getRect(find.byKey(pillCardKey));
      expect(restored.height, lessThan(fullscreen.height - 40));
      expect(
        find.byKey(const ValueKey<String>('quick-create-selector-grid')),
        findsNothing,
      );
    },
  );

  testWidgets('switching the entity keeps the typed text', (tester) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byKey(pillInputKey), 'Buy milk');
    await tester.pump();

    final kindWheel = tester.widget<ListWheelScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
        matching: find.byType(ListWheelScrollView),
      ),
    );
    (kindWheel.controller! as FixedExtentScrollController).jumpToItem(1);
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byKey(pillInputKey));
    expect(field.controller!.text, 'Buy milk');
    expect(find.text('Buy milk'), findsOneWidget);
  });

  testWidgets('the pill renders behind entity sheets', (tester) async {
    var sheetTaps = 0;
    final openSheet = Positioned(
      top: 16,
      left: 16,
      child: Builder(
        builder: (context) => TextButton(
          key: const ValueKey<String>('open-entity-sheet'),
          onPressed: () => showAppSheet<void>(
            context,
            builder: (_) => Center(
              key: const ValueKey<String>('entity-sheet'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('Entity sheet'),
                  TextButton(
                    key: const ValueKey<String>('sheet-action'),
                    onPressed: () => sheetTaps++,
                    child: const Text('Sheet action'),
                  ),
                ],
              ),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    final container = await _pumpPill(tester, extra: openSheet);

    await tester.tap(find.byKey(const ValueKey<String>('open-entity-sheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey<String>('entity-sheet')), findsOneWidget);

    // Expand the pill while the sheet is open. Its dismiss barrier belongs to
    // the shell route, so it must stay underneath the modal sheet.
    container.read(quickCreatePillRequestProvider.notifier).state++;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(pillLayerKey), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('sheet-action')));
    await tester.pump();
    expect(
      sheetTaps,
      1,
      reason: 'the entity sheet receives taps above the pill',
    );
    expect(
      find.byKey(pillLayerKey),
      findsOneWidget,
      reason: 'the pill barrier must not intercept the sheet',
    );
  });

  testWidgets('collapsed pill keeps outline border, surface fill and shadow', (
    tester,
  ) async {
    await _pumpPill(tester);
    final scheme = Theme.of(tester.element(find.byKey(pillKey))).colorScheme;
    final container = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.byKey(pillKey),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, scheme.surfaceContainerHigh);
    expect((decoration.border! as Border).top.color, scheme.outline);
    expect(decoration.boxShadow, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expanded pill card keeps surface fill and shadow', (
    tester,
  ) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final scheme = Theme.of(tester.element(find.byKey(pillCardKey)))
        .colorScheme;
    final container = tester.widget<AnimatedContainer>(find.byKey(pillCardKey));
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, scheme.surface);
    expect((decoration.border! as Border).top.color, scheme.outline);
    expect(decoration.boxShadow, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typing -p2 selects P2 in the priority wheel', (tester) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byKey(pillInputKey), 'Buy milk -p2');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The wheel reflects the parsed token (text stays source of truth).
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('quick-create-prio-label')),
          )
          .data,
      'Priority',
    );
    expect(
      tester
          .widget<WheelPicker<int>>(
            find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
          )
          .value,
      2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecting None after typing -p2 clears effective priority', (
    tester,
  ) async {
    _setSize(tester, const Size(500, 800));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          taskListsProvider.overrideWith(
            (ref) => Stream.value(const <TaskList>[]),
          ),
          calendarsProvider.overrideWith(
            (ref) => Stream.value(const <Calendar>[]),
          ),
          habitSectionsProvider.overrideWith(
            (ref) => Stream.value(const <HabitSection>[]),
          ),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Center(child: QuickAddPill())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byKey(pillInputKey), 'Task -p2');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester
          .widget<WheelPicker<int>>(
            find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
          )
          .value,
      2,
    );

    // Selecting None strips the parsed "-p2" token from the text.
    final prioWheel = tester.widget<ListWheelScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
        matching: find.byType(ListWheelScrollView),
      ),
    );
    (prioWheel.controller! as FixedExtentScrollController).jumpToItem(0);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<WheelPicker<int>>(
            find.byKey(const ValueKey<String>('quick-create-prio-wheel')),
          )
          .value,
      0,
    );
    final field = tester.widget<TextField>(find.byKey(pillInputKey));
    expect(field.controller!.text, 'Task');

    // The saved task carries no priority: effective priority is now None.
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-submit')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final tasks = await db.select(db.tasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.priority, 0);
  });

  testWidgets('quick-create pill saves task repeat, reminder and pinned', (
    tester,
  ) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pumpAndSettle();

    await _jumpPillWheel(tester, 'quick-create-planned-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-repeat-wheel', 1);
    await _jumpPillWheel(tester, 'quick-create-reminder-wheel', 2);
    await _jumpPillWheel(tester, 'quick-create-pinned-wheel', 1);

    await tester.enterText(find.byKey(pillInputKey), 'Plan demo');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-submit')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final tasks = await db.select(db.tasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.title, 'Plan demo');
    expect(tasks.single.plannedDate, isNotNull);
    expect(tasks.single.rrule, 'FREQ=DAILY');
    expect(tasks.single.reminders, '[10]');
    expect(tasks.single.pinned, isTrue);
  });

  testWidgets('quick-create pill hides behind sheets and pushed pages', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        content: Builder(
          builder: (context) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextButton(
                  key: const ValueKey<String>('open-sheet'),
                  onPressed: () => showAppSheet<void>(
                    context,
                    builder: (_) => const Center(child: Text('Sheet')),
                  ),
                  child: const Text('Open sheet'),
                ),
                TextButton(
                  key: const ValueKey<String>('open-page'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(
                        body: Center(child: Text('Pushed page')),
                      ),
                    ),
                  ),
                  child: const Text('Open page'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-sheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sheet'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-page')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Pushed page'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsNothing,
    );

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick-create pill stays compact', (tester) async {
    await _pumpPill(tester);
    final size = tester.getSize(find.byKey(pillKey));
    expect(size.height, lessThanOrEqualTo(44));
  });

  testWidgets('quick-create pill wheels render smaller inside capsules', (
    tester,
  ) async {
    await _pumpPill(tester);
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final wheel = tester.widget<WheelPicker<QuickAddKind>>(
      find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
    );
    expect(wheel.itemExtent, 40.0);
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
          )
          .height,
      wheel.itemExtent * kWheelPickerVisibleRows,
    );

    // Selection is signalled by scale plus semantics, not a check glyph.
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byType(AnimatedScale), findsWidgets);

    // The wheel sits in a pill container with a subtle surface fill.
    expect(find.byType(ClipRRect), findsWidgets);

    expect(tester.takeException(), isNull);
  });

  testWidgets('quick-create pill wheels grow at 200% text on 320dp width', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 800));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        taskListsProvider.overrideWith(
          (ref) => Stream.value(const <TaskList>[]),
        ),
        calendarsProvider.overrideWith(
          (ref) => Stream.value(const <Calendar>[]),
        ),
        habitSectionsProvider.overrideWith(
          (ref) => Stream.value(const <HabitSection>[]),
        ),
        settingsRepositoryProvider.overrideWith(
          (ref) async => SettingsRepository(prefs),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 800),
              textScaler: TextScaler.linear(2.0),
            ),
            child: const Scaffold(body: Center(child: QuickAddPill())),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(pillKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final wheel = tester.widget<WheelPicker<QuickAddKind>>(
      find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
    );
    expect(wheel.itemExtent, greaterThan(40.0));
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey<String>('quick-create-kind-wheel')),
          )
          .height,
      wheel.itemExtent * kWheelPickerVisibleRows,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'medium width surfaces secondary destinations beyond the compact bar cap',
    (tester) async {
      _setSize(tester, const Size(700, 900));
      await tester.pumpWidget(
        _harness(
          primary: const <int>[0, 1, 2, 3, 4],
          secondary: const <int>[5, 6, 7],
        ),
      );

      expect(find.byType(NavigationRail), findsOneWidget);
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      // All 8 destinations fit at this height, exceeding the compact
      // barSlotCount=5 cap, plus the Settings trailing slot. More is
      // hidden because no screen is left out.
      expect(rail.destinations.length, 8 + 1);
      expect(find.text('More'), findsNothing);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Countdowns'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('Matrix'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('slot-count fitting shrinks with available height', (
    tester,
  ) async {
    // Tall enough for every destination to fit.
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7],
      ),
    );
    final tallRail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    final tallCount = tallRail.destinations.length;
    // Every screen fits at full height, so More stays hidden.
    expect(find.text('More'), findsNothing);

    // Smaller height leaves room for fewer destination slots.
    _setSize(tester, const Size(700, 420));
    await tester.pumpWidget(
      _harness(
        primary: const <int>[0, 1, 2, 3, 4],
        secondary: const <int>[5, 6, 7],
      ),
    );
    final shortRail = tester.widget<NavigationRail>(
      find.byType(NavigationRail),
    );
    expect(shortRail.destinations.length, lessThan(tallCount));
    expect(shortRail.scrollable, isTrue);
    // Overflowed screens stay reachable through More.
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Screens bar semantics label is present on navigation chrome', (
    tester,
  ) async {
    Finder screensBar() => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Screens bar',
    );

    // Compact: bottom navigation bar is named.
    _setSize(tester, const Size(400, 800));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);

    // Medium: navigation rail is named.
    _setSize(tester, const Size(700, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);

    // Expanded: sidebar is named.
    _setSize(tester, const Size(1000, 900));
    await tester.pumpWidget(_harness(primary: const <int>[0, 1, 2, 3, 4]));
    expect(screensBar(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pill hides under sheets opened on a nested branch navigator', (
    tester,
  ) async {
    // Regression: branch screens open sheets on their nested Navigator,
    // which leaves the shell route current. The pill must hide via modal
    // visibility, not just ModalRoute.isCurrent.
    _setSize(tester, const Size(400, 800));
    final visibility = ModalVisibility();
    // One observer per Navigator (a RouteObserver tracks a single
    // Navigator); both report to the same visibility, like GoRouter's
    // root, shell and branch navigators do in the app.
    final rootObserver = ModalRouteObserver(visibility);
    final branchObserver = ModalRouteObserver(visibility);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          modalVisibilityProvider.overrideWith(() => visibility),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [rootObserver],
          home: MediaQuery(
            data: const MediaQueryData(),
            child: AdaptiveShell(
              currentIndex: 0,
              content: Navigator(
                observers: [branchObserver],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => Center(
                    child: TextButton(
                      key: const ValueKey<String>('open-branch-sheet'),
                      onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        builder: (_) => const Text(
                          'Branch sheet',
                          key: ValueKey<String>('branch-sheet'),
                        ),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
              primary: const <int>[0, 1],
              secondary: const <int>[],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddPill), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('open-branch-sheet')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Branch sheet'), findsOneWidget);
    expect(
      find.byType(QuickAddPill),
      findsNothing,
      reason: 'pill hides under nested-navigator sheets',
    );

    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    expect(find.text('Branch sheet'), findsNothing);
    expect(
      find.byType(QuickAddPill),
      findsOneWidget,
      reason: 'pill returns after the sheet closes',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('pill hides under dialogs opened on a nested branch navigator', (
    tester,
  ) async {
    _setSize(tester, const Size(400, 800));
    final visibility = ModalVisibility();
    final rootObserver = ModalRouteObserver(visibility);
    final branchObserver = ModalRouteObserver(visibility);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          modalVisibilityProvider.overrideWith(() => visibility),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [rootObserver],
          home: MediaQuery(
            data: const MediaQueryData(),
            child: AdaptiveShell(
              currentIndex: 0,
              content: Navigator(
                observers: [branchObserver],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => Center(
                    child: TextButton(
                      key: const ValueKey<String>('open-branch-dialog'),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const Text(
                          'Branch dialog',
                          key: ValueKey<String>('branch-dialog'),
                        ),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
              primary: const <int>[0, 1],
              secondary: const <int>[],
              onDestinationSelected: (_) {},
              onMore: () {},
              onSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddPill), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('open-branch-dialog')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Branch dialog'), findsOneWidget);
    expect(
      find.byType(QuickAddPill),
      findsNothing,
      reason: 'pill hides under nested-navigator dialogs',
    );
    expect(tester.takeException(), isNull);
  });
}
