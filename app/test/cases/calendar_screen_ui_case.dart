// Calendar screen chrome and adaptive defaults: fresh-install day/week views,
// persisted view preservation, menu switching, empty/error states, narrow and
// large text layouts, and coordinator rebuilds after occurrence invalidation.
import 'package:ephemeron/app/session/session_restore.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/components/app_states.dart';
import 'package:ephemeron/core/design/layout.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/domain/habits/habit_calendar_entry.dart';
import 'package:ephemeron/features/calendar/application/calendar_cache_coordinator.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/calendar/application/calendar_state.dart';
import 'package:ephemeron/features/calendar/presentation/agenda_view.dart';
import 'package:ephemeron/features/calendar/presentation/calendar_screen.dart';
import 'package:ephemeron/features/calendar/presentation/month_view.dart';
import 'package:ephemeron/features/calendar/presentation/timeline/timeline_chrome.dart';
import 'package:ephemeron/features/calendar/presentation/timeline/timeline_controller.dart';
import 'package:ephemeron/features/calendar/presentation/timeline/timeline_utils.dart';
import 'package:ephemeron/features/calendar/presentation/timeline/timeline_view.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

import 'package:shared_preferences/shared_preferences.dart';

late AppDatabase db;

final _anchor = DateTime(2026, 11, 4);

class _FixedWindow extends CalendarState {
  _FixedWindow(this.window);
  final CalendarWindow window;
  @override
  CalendarWindow build() => window;
}

class _RecordingOccurrenceRepository extends OccurrenceRepository {
  _RecordingOccurrenceRepository(super.db);

  final List<CalendarRange> ranges = <CalendarRange>[];

  @override
  Future<int> rebuildWindow({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) async {
    ranges.add(CalendarRange(fromUtc: windowStartUtc, toUtc: windowEndUtc));
    return 0;
  }
}

class _FailingOccurrenceRepository extends OccurrenceRepository {
  _FailingOccurrenceRepository(super.db);

  @override
  Future<int> rebuildWindow({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) async {
    throw StateError('calendar rebuild failed');
  }
}

/// Mounts [child] one frame after the rest of the tree, like a route pushed
/// after the tab that already watches the occurrence cache.
class _DeferredHost extends StatefulWidget {
  const _DeferredHost({required this.child});

  final Widget child;

  @override
  State<_DeferredHost> createState() => _DeferredHostState();
}

class _DeferredHostState extends State<_DeferredHost> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _show = true);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _show ? widget.child : const SizedBox.shrink();
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<ProviderContainer> _pumpCalendar(
  WidgetTester tester,
  AppDatabase db, {
  Size size = const Size(400, 800),
  AppLayout? layout,
  List<Override> overrides = const <Override>[],
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Widget home = Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: const CalendarScreen(),
    ),
  );
  Widget app = MaterialApp(
    // The default sparkle splash needs a Vulkan-only shader that the Skia
    // test backend cannot load.
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: home,
  );
  if (layout != null) {
    app = AppLayoutScope(layout: layout, child: app);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        ...overrides,
      ],
      child: app,
    ),
  );
  await tester.pump();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(CalendarScreen)),
  );
  container.read(initialRestoreDoneProvider.notifier).markDone();
  await _pumpFrames(tester);
  return container;
}

Future<void> _tearDown(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(Container());
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUpAll(() {
    db = newTestDb();
  });
  setUp(() => resetTestDb(db));
  tearDownAll(() async {
    await db.close();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('compact fresh install opens Day and persists it', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(tester, db);

    expect(find.byType(TimelineView), findsOneWidget);
    expect(tester.widget<TimelineView>(find.byType(TimelineView)).dayCount, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('calendar.view'), 'day');
    expect(prefs.getInt('calendar.dayCount'), 1);

    await _tearDown(tester, db);
  });

  testWidgets('expanded fresh install opens a full week and persists it', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(
      tester,
      db,
      size: const Size(1200, 900),
      layout: AppLayout.expanded,
    );

    expect(find.byType(TimelineView), findsOneWidget);
    expect(tester.widget<TimelineView>(find.byType(TimelineView)).dayCount, 7);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('calendar.view'), 'multiDay');
    expect(prefs.getInt('calendar.dayCount'), 7);

    await _tearDown(tester, db);
  });

  testWidgets('a persisted view is not replaced by the adaptive default', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'calendar.view': 'month',
    });
    await _pumpCalendar(
      tester,
      db,
      overrides: <Override>[
        calendarStateProvider.overrideWith(
          () => _FixedWindow(
            CalendarWindow(anchor: _anchor, view: CalendarViewKind.month),
          ),
        ),
      ],
    );

    expect(find.byType(MonthView), findsOneWidget);
    expect(find.byType(TimelineView), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('calendar.view'), 'month');

    await _tearDown(tester, db);
  });

  testWidgets('view menu switches the visible view and persists it', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(tester, db);
    expect(find.byType(TimelineView), findsOneWidget);

    await tester.tap(find.byKey(const Key('calendar-view-menu')));
    await settle(tester);
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<CalendarViewChoice>, 'Agenda'),
    );
    await settle(tester);
    await _pumpFrames(tester);
    expect(find.byType(AgendaView), findsOneWidget);

    await tester.tap(find.byKey(const Key('calendar-view-menu')));
    await settle(tester);
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<CalendarViewChoice>, 'Month'),
    );
    await settle(tester);
    await _pumpFrames(tester);
    expect(find.byType(MonthView), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('calendar.view'), 'month');

    await _tearDown(tester, db);
  });

  testWidgets('agenda shows its empty state when the range is clear', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(tester, db);

    await tester.tap(find.byKey(const Key('calendar-view-menu')));
    await settle(tester);
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<CalendarViewChoice>, 'Agenda'),
    );
    await settle(tester);
    await _pumpFrames(tester);

    expect(find.byType(AgendaView), findsOneWidget);
    expect(find.text('Nothing scheduled'), findsOneWidget);
    expect(find.byType(AppErrorState), findsNothing);

    await _tearDown(tester, db);
  });

  testWidgets('a failed range rebuild shows the screen error state', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(
      tester,
      db,
      overrides: <Override>[
        occurrenceRepositoryProvider.overrideWithValue(
          _FailingOccurrenceRepository(db),
        ),
      ],
    );

    expect(find.byType(AppErrorState), findsOneWidget);
    expect(find.text('Could not load calendar'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _tearDown(tester, db);
  });

  testWidgets('chrome fits 320dp at 200 percent text', (
    WidgetTester tester,
  ) async {
    await _pumpCalendar(tester, db, size: const Size(320, 640), textScale: 2);

    expect(find.text('Calendar'), findsOneWidget);
    expect(find.byKey(const Key('calendar-view-menu')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _tearDown(tester, db);
  });

  test('hour labels keep a one-hour spacing inside the gutter', () {
    expect(
      timelineHourLabelTop(0, timelineBaseHourHeight),
      -timelineHourLabelCenterOffset,
    );
    expect(
      timelineHourLabelTop(1, timelineBaseHourHeight) -
          timelineHourLabelTop(0, timelineBaseHourHeight),
      timelineBaseHourHeight,
    );
    expect(
      timelineHourLabelTop(23, timelineBaseHourHeight),
      23 * timelineBaseHourHeight - timelineHourLabelCenterOffset,
    );
  });

  testWidgets('midnight label does not overlap the all-day strip at 320dp', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final occurrence = OccurrenceCacheData(
      id: 'all-day-occurrence',
      eventId: 'all-day-event',
      title: 'Holiday',
      colorId: '1',
      startUtc: DateTime.utc(2026, 11, 4).millisecondsSinceEpoch,
      endUtc: DateTime.utc(2026, 11, 5).millisecondsSinceEpoch - 1,
      dayKey: '2026-11-04',
      sourceType: 'event',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  TimelineAllDayStrip(
                    occs: <OccurrenceCacheData>[occurrence],
                    anchor: _anchor,
                    dayCount: 1,
                    gutterWidth: timelineGutterWidth,
                    onTap: (_) {},
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                      top: timelineHourLabelCenterOffset,
                    ),
                    child: TimelineHourGutter(
                      hourHeight: timelineBaseHourHeight,
                      width: timelineGutterWidth,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final midnight = tester.getRect(find.text('00:00'));
    final gutter = tester.getRect(find.byType(TimelineHourGutter));
    final allDay = tester.getRect(find.text('All-day'));
    final strip = tester.getRect(find.byType(TimelineAllDayStrip));

    // The midnight label starts 7dp above the gutter's own bounds, so the
    // Stack must not clip it; the grid inset keeps it clear of the strip.
    final gutterStack = find.descendant(
      of: find.byType(TimelineHourGutter),
      matching: find.byType(Stack),
    );
    expect(gutterStack, findsOneWidget);
    expect(tester.widget<Stack>(gutterStack).clipBehavior, Clip.none);

    // The grid inset places the centred 00:00 label exactly at the strip's
    // bottom edge: no overlap, while every hour label stays one hour apart.
    expect(gutter.top, greaterThanOrEqualTo(strip.bottom));
    expect(allDay.bottom, lessThanOrEqualTo(strip.bottom));
    expect(midnight.top, greaterThanOrEqualTo(strip.bottom));
    expect(midnight.top, greaterThanOrEqualTo(allDay.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('week timeline fits 320dp at 200 percent text', (tester) async {
    final occurrence = OccurrenceCacheData(
      id: 'all-day-fit',
      eventId: 'all-day-fit-event',
      title: 'Holiday',
      colorId: '1',
      startUtc: DateTime.utc(2026, 11, 4).millisecondsSinceEpoch,
      endUtc: DateTime.utc(2026, 11, 5).millisecondsSinceEpoch - 1,
      dayKey: '2026-11-04',
      sourceType: 'event',
    );
    await _pumpCalendar(
      tester,
      db,
      size: const Size(320, 640),
      textScale: 2,
      overrides: <Override>[
        calendarStateProvider.overrideWith(
          () => _FixedWindow(
            CalendarWindow(
              anchor: _anchor,
              view: CalendarViewKind.multiDay,
              dayCount: 7,
            ),
          ),
        ),
        windowOccurrencesProvider.overrideWith(
          (ref, range) => Stream.value(<OccurrenceCacheData>[occurrence]),
        ),
        calendarHabitEntriesProvider.overrideWith(
          (ref, range) => Stream.value(const <HabitCalendarEntry>[]),
        ),
      ],
    );
    await _pumpFrames(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(TimelineView), findsOneWidget);
    final allDay = tester.getRect(find.text('All-day'));
    expect(allDay.left, greaterThanOrEqualTo(0));
    expect(allDay.bottom, lessThanOrEqualTo(640));
    final hour = tester.getRect(find.text('00:00'));
    expect(hour.left, greaterThanOrEqualTo(0));
    expect(hour.right, lessThanOrEqualTo(timelineGutterWidth));
    final chip = tester.getRect(find.text('Holiday'));
    expect(chip.left, greaterThanOrEqualTo(timelineGutterWidth));
    expect(chip.right, lessThanOrEqualTo(320));
    await _tearDown(tester, db);
  });

  testWidgets('dirty occurrences rebuild through a fresh coordinator', (
    WidgetTester tester,
  ) async {
    final repository = _RecordingOccurrenceRepository(db);
    final container = await _pumpCalendar(
      tester,
      db,
      overrides: <Override>[
        occurrenceRepositoryProvider.overrideWithValue(repository),
      ],
    );
    expect(repository.ranges, hasLength(1));

    container.read(occurrenceDirtyProvider.notifier).markDirty();
    await _pumpFrames(tester);

    expect(repository.ranges, hasLength(2));
    await _tearDown(tester, db);
  });

  testWidgets('dirty cold start does not invalidate the cache during build', (
    WidgetTester tester,
  ) async {
    final repository = _RecordingOccurrenceRepository(db);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(db),
          occurrenceRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Column(
            children: <Widget>[
              // A sibling that already subscribes to the cache, like Today.
              // Invalidating the coordinator while the deferred screen mounts
              // marks it dirty outside the subtree being built.
              Consumer(
                key: const Key('cache-consumer'),
                builder: (context, ref, _) {
                  final range = ref.watch(calendarCacheRangeProvider);
                  ref.watch(calendarCacheCoordinatorProvider);
                  ref.watch(calendarRangeOccurrencesProvider(range));
                  return const SizedBox.shrink();
                },
              ),
              const Expanded(child: _DeferredHost(child: CalendarScreen())),
            ],
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('cache-consumer'))),
    );
    expect(repository.ranges, hasLength(1));
    container.read(initialRestoreDoneProvider.notifier).markDone();
    await tester.pump();
    await _pumpFrames(tester);

    expect(tester.takeException(), isNull);
    // The dirty cold start still rebuilds, but through a fresh coordinator
    // instead of invalidating one while the screen initializes.
    expect(repository.ranges, hasLength(2));
    expect(container.read(occurrenceDirtyProvider), isFalse);
    expect(find.byType(TimelineView), findsOneWidget);

    await _tearDown(tester, db);
  });
}
