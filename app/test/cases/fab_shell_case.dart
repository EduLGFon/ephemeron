import 'package:ephemeron/app/shell/adaptive_shell.dart';
import 'package:ephemeron/app/shell/modal_visibility.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_countdown.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_event.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_note.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_task.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/quick_add/presentation/open_quick_add.dart';
import 'package:ephemeron/features/quick_add/presentation/pill_shell.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/features/quick_add/presentation/summary.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/type_segmented_control.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

final _fixedNow = DateTime(2026, 3, 4, 9, 20);

Calendar _calendar(String id, String name) => Calendar(
  id: id,
  name: name,
  enabled: true,
  readOnly: false,
  source: 'local',
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
  shared: false,
);

TaskList _list(String id, String name) => TaskList(
  id: id,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
);

HabitSection _section(String id, String name) =>
    HabitSection(id: id, name: name, sortOrder: 0, createdAt: 0, updatedAt: 0);

Folder _folder(String id, String name) => Folder(
  id: id,
  parentId: null,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
);

List<Override> _overrides() {
  return <Override>[
    quickAddClockProvider.overrideWithValue(() => _fixedNow),
    quickAddLocaleProvider.overrideWithValue('en'),
    calendarsProvider.overrideWith(
      (ref) => Stream.value(<Calendar>[_calendar('cal1', 'Personal')]),
    ),
    taskListsProvider.overrideWith(
      (ref) => Stream.value(<TaskList>[_list('l1', 'Work')]),
    ),
    habitSectionsProvider.overrideWith(
      (ref) => Stream.value(<HabitSection>[_section('s1', 'Morning')]),
    ),
    foldersProvider(null)
        .overrideWith((ref) => Stream.value(<Folder>[_folder('f1', 'Ideas')])),
    openTasksProvider(null).overrideWith((ref) => const Stream.empty()),
    habitsProvider(false).overrideWith((ref) => const Stream.empty()),
  ];
}

/// Hosts [QuickAddPill] either in the Scaffold body (loose, full-size
/// constraints) or in the floatingActionButton slot, which only hands out the
/// FAB box - the hosting that used to squeeze the open sheet.
Widget _host(
  WidgetTester tester, {
  List<Override>? overrides,
  Size size = const Size(420, 900),
  bool inFabSlot = false,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final Widget pill = inFabSlot
      ? const QuickAddPill()
      : const Align(alignment: Alignment.bottomCenter, child: QuickAddPill());
  return ProviderScope(
    overrides: overrides ?? _overrides(),
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: inFabSlot ? const SizedBox.expand() : pill,
          floatingActionButton: inFabSlot ? pill : null,
          floatingActionButtonLocation:
              FloatingActionButtonLocation.centerFloat,
        ),
      ),
    ),
  );
}

/// Hosts the quick-add pill the way the real shell does: through
/// [AdaptiveShell]'s Scaffold floatingActionButton slot, so the private
/// visibility logic that watches modal state runs under test.
Widget _shellFabHost(
  WidgetTester tester, {
  Widget content = const SizedBox.expand(),
  int currentIndex = 0,
}) {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final visibility = ModalVisibility();
  return ProviderScope(
    overrides: <Override>[
      ..._overrides(),
      modalVisibilityProvider.overrideWith(() => visibility),
    ],
    child: MaterialApp(
      navigatorObservers: [ModalRouteObserver(visibility)],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(size: Size(420, 900)),
        child: AdaptiveShell(
          currentIndex: currentIndex,
          content: content,
          primary: const <int>[0],
          secondary: const <int>[],
          onDestinationSelected: (_) {},
          onMore: () {},
          onSettings: () {},
        ),
      ),
    ),
  );
}

/// The maximized card, its collapse button and the type segmented control must
/// all sit inside the viewport, and the card must really use the screen.
void _expectMaximizedInViewport(WidgetTester tester, Size size) {
  void expectInside(Finder finder, String what) {
    final rect = tester.getRect(finder);
    expect(
      rect.left >= 0 &&
          rect.top >= 0 &&
          rect.right <= size.width &&
          rect.bottom <= size.height,
      isTrue,
      reason: '$what escapes the viewport: $rect vs $size',
    );
  }

  final card = find.byKey(const ValueKey<String>('quick-create-card'));
  expectInside(card, 'card');
  expect(
    tester.getRect(card).height,
    greaterThan(size.height * 0.8),
    reason: 'card must use the real screen height, not the FAB box',
  );
  expectInside(find.byTooltip('Collapse'), 'collapse button');
  expectInside(
    find.byType(TypeSegmentedControl<QuickAddKind>),
    'type segmented control',
  );
}

Future<AppLocalizations> _l10n() async {
  await initializeDateFormatting('en');
  return AppLocalizations.delegate.load(const Locale('en'));
}

void main() {
  group('PillShell', () {
    testWidgets('opens by tapping quick-create-pill key', (tester) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
    });

    testWidgets('opens by incrementing quickCreatePillRequestProvider', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(QuickAddPill)),
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsNothing,
      );

      container.read(quickCreatePillRequestProvider.notifier).state++;
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
    });

    testWidgets(
      'opens after a popup menu modal closes with an editor request',
      (tester) async {
        await tester.pumpWidget(
          _shellFabHost(
            tester,
            content: Builder(
              builder: (context) => Center(
                child: PopupMenuButton<int>(
                  key: const ValueKey<String>('open-edit-menu'),
                  onSelected: (_) => openQuickAddHabitCreateContext(context),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 1, child: Text('Edit habit')),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(QuickAddPill), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('open-edit-menu')));
        await tester.pumpAndSettle();
        // The popup modal hides the pill while the menu is open.
        expect(find.byType(QuickAddPill), findsNothing);
        await tester.tap(find.text('Edit habit'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );
        final state = ProviderScope.containerOf(
          tester.element(find.byType(QuickAddPill)),
        ).read(quickAddControllerProvider);
        expect(state.kind, QuickAddKind.habit);
      },
    );

    testWidgets('a request while the sheet is open switches editor content', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(QuickAddPill)),
      );
      expect(
        container.read(quickAddControllerProvider).kind,
        QuickAddKind.task,
      );

      container
          .read(quickCreateRequestProvider.notifier)
          .state = const QuickCreateRequest(
        kind: QuickAddKind.note,
        entityId: 'missing-note',
        mode: QuickCreateMode.edit,
      );
      await tester.pumpAndSettle();

      expect(
        container.read(quickAddControllerProvider).kind,
        QuickAddKind.note,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
    });

    testWidgets('disposing the pill clears the shell open flag', (
      tester,
    ) async {
      final container = ProviderContainer(overrides: _overrides());
      addTearDown(container.dispose);
      Widget app(Widget child) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(420, 900)),
            child: Scaffold(body: child),
          ),
        ),
      );

      await tester.pumpWidget(
        app(
          const Align(alignment: Alignment.bottomCenter, child: QuickAddPill()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();
      expect(container.read(quickCreatePillOpenProvider), isTrue);

      // Unmount the pill while the sheet is open.
      await tester.pumpWidget(app(const SizedBox.expand()));
      await tester.pumpAndSettle();

      expect(container.read(quickCreatePillOpenProvider), isFalse);
    });

    testWidgets('switching type renders the correct layout widget', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      // Default is task.
      expect(find.byType(TaskQuickAddLayout), findsOneWidget);

      final event = find.text('Event').first;
      await tester.ensureVisible(event);
      await tester.tap(event);
      await tester.pumpAndSettle();
      expect(find.byType(EventQuickAddLayout), findsOneWidget);

      final habit = find.text('Habit').first;
      await tester.ensureVisible(habit);
      await tester.tap(habit);
      await tester.pumpAndSettle();
      expect(find.byType(HabitQuickAddLayout), findsOneWidget);

      final note = find.text('Note').first;
      await tester.ensureVisible(note);
      await tester.tap(note);
      await tester.pumpAndSettle();
      expect(find.byType(NoteQuickAddLayout), findsOneWidget);

      final countdown = find.text('Countdown').first;
      await tester.ensureVisible(countdown);
      await tester.tap(countdown);
      await tester.pumpAndSettle();
      expect(find.byType(CountdownQuickAddLayout), findsOneWidget);

      final task = find.text('Task').first;
      await tester.ensureVisible(task);
      await tester.tap(task);
      await tester.pumpAndSettle();
      expect(find.byType(TaskQuickAddLayout), findsOneWidget);
    });

    testWidgets('maximize and collapse preserve typed title and notes', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      // Type title.
      final titleField = find.byType(TextField).first;
      await tester.enterText(titleField, 'My task');
      await tester.pump();

      // Type notes (task layout has a notes field with hint "Add notes").
      final notesField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Add notes',
      );
      expect(notesField, findsOneWidget);
      await tester.enterText(notesField, 'Some details');
      await tester.pump();

      // Maximize.
      await tester.tap(find.byTooltip('Maximize'));
      await tester.pumpAndSettle();

      expect(find.text('My task'), findsOneWidget);
      expect(find.text('Some details'), findsOneWidget);

      // Collapse.
      await tester.tap(find.byTooltip('Collapse'));
      await tester.pumpAndSettle();

      expect(find.text('My task'), findsOneWidget);
      expect(find.text('Some details'), findsOneWidget);
    });

    testWidgets('rapid reopen during close keeps sheet visible', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(200, 2));
      await tester.pump(const Duration(milliseconds: 40));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(QuickAddPill)),
      );
      container.read(quickCreatePillRequestProvider.notifier).state++;
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('back collapses then closes', (tester) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      // Maximize first.
      await tester.tap(find.byTooltip('Maximize'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Collapse'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );

      // Back collapses.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );
      expect(find.byTooltip('Maximize'), findsOneWidget);

      // Back closes.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('quick-create-pill')),
        findsOneWidget,
      );
    });

    testWidgets('close keeps draft: title preserved after reopen', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Keep me');
      await tester.pump();

      // Close by tapping barrier above the bottom-aligned card.
      await tester.tapAt(const Offset(10, 100));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsNothing,
      );

      // Reopen.
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();
      expect(find.text('Keep me'), findsOneWidget);
    });

    testWidgets('create disabled without title and enabled with title', (
      tester,
    ) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      // Compact footer has a FilledButton with a check icon.
      final createFinder = find.widgetWithIcon(FilledButton, Icons.check);
      expect(createFinder, findsOneWidget);
      expect(find.byTooltip('Create Task'), findsOneWidget);
      var button = tester.widget<FilledButton>(createFinder);
      expect(button.onPressed, isNull);

      // Type title to enable.
      await tester.enterText(find.byType(TextField).first, 'Do it');
      await tester.pump();

      button = tester.widget<FilledButton>(createFinder);
      expect(button.onPressed, isNotNull);
    });

    testWidgets('renders at 320dp without overflow', (tester) async {
      await tester.pumpWidget(_host(tester, size: const Size(320, 700)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('quick-create-card')),
        findsOneWidget,
      );

      // Switch through types to ensure no overflow.
      for (final label in <String>[
        'Event',
        'Habit',
        'Note',
        'Countdown',
        'Task',
      ]) {
        final finder = find.text(label).first;
        await tester.ensureVisible(finder);
        await tester.tap(finder, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
    testWidgets(
      'maximized footer shows create label and disables without title',
      (tester) async {
        await tester.pumpWidget(_host(tester));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('quick-create-pill')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Maximize'));
        await tester.pumpAndSettle();

        final create = find.widgetWithText(FilledButton, 'Create Task');
        expect(create, findsOneWidget);
        final button = tester.widget<FilledButton>(create);
        expect(button.onPressed, isNull);

        await tester.enterText(find.byType(TextField).first, 'A title');
        await tester.pump();
        final enabled = tester.widget<FilledButton>(create);
        expect(enabled.onPressed, isNotNull);
      },
    );

    testWidgets('switching type preserves typed title', (tester) async {
      await tester.pumpWidget(_host(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Carry over');
      await tester.pump();

      await tester.tap(find.text('Event').first);
      await tester.pumpAndSettle();
      expect(find.byType(EventQuickAddLayout), findsOneWidget);
      expect(find.text('Carry over'), findsOneWidget);

      await tester.tap(find.text('Note').first);
      await tester.pumpAndSettle();
      expect(find.byType(NoteQuickAddLayout), findsOneWidget);
      expect(find.text('Carry over'), findsOneWidget);
    });
  });

  testWidgets('barrier exposes close semantics', (tester) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();

    final node = tester.getSemantics(
      find.byKey(const ValueKey<String>('quick-create-barrier')),
    );
    expect(node.label, 'Close');
    expect(node.flagsCollection.isButton, isTrue);
  });

  testWidgets('drag handle exposes maximize semantics and 44dp target', (
    tester,
  ) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();

    final handle = find.byKey(
      const ValueKey<String>('quick-create-drag-handle'),
    );
    expect(handle, findsOneWidget);

    final node = tester.getSemantics(handle);
    expect(node.label, 'Maximize');
    expect(node.flagsCollection.isButton, isTrue);

    final size = tester.getSize(handle);
    expect(size.height, greaterThanOrEqualTo(44.0));

    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse'), findsOneWidget);
  });

  testWidgets('closed trigger is a short pill at the bottom', (tester) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    final trigger = find.byKey(const ValueKey<String>('quick-create-pill'));
    expect(tester.getSize(trigger).height, 48);
    expect(tester.getCenter(trigger).dy, greaterThan(760));
  });

  testWidgets('maximized card stays inside the viewport', (tester) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.open_in_full));
    await tester.pumpAndSettle();
    final card = tester.getRect(
      find.byKey(const ValueKey<String>('quick-create-card')),
    );
    expect(card.top, greaterThanOrEqualTo(0));
    expect(card.bottom, lessThanOrEqualTo(900));
    expect(card.left, greaterThanOrEqualTo(0));
    expect(card.right, lessThanOrEqualTo(420));
    expect(find.byIcon(Icons.close_fullscreen), findsOneWidget);
    _expectMaximizedInViewport(tester, const Size(420, 900));
  });

  testWidgets('maximized sheet fills a compact screen hosted in the FAB slot', (
    tester,
  ) async {
    const size = Size(420, 900);
    await tester.pumpWidget(_host(tester, size: size, inFabSlot: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Maximize'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    _expectMaximizedInViewport(tester, size);

    // The barrier covers the whole screen, so the top edge closes the sheet.
    await tester.tapAt(Offset(size.width / 2, 2));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('quick-create-card')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('quick-create-pill')),
      findsOneWidget,
    );
  });

  testWidgets(
    'maximized sheet stays inside a wide screen hosted in the FAB slot',
    (tester) async {
      const size = Size(1000, 800);
      await tester.pumpWidget(_host(tester, size: size, inFabSlot: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Maximize'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      _expectMaximizedInViewport(tester, size);
    },
  );

  testWidgets('swiping the handle up maximizes', (tester) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byKey(const ValueKey<String>('quick-create-drag-handle')),
      const Offset(0, -120),
      1200,
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close_fullscreen), findsOneWidget);
  });

  testWidgets('a small slow upward drag on the handle maximizes', (
    tester,
  ) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey<String>('quick-create-drag-handle')),
      const Offset(0, -30),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close_fullscreen), findsOneWidget);
    expect(find.byTooltip('Collapse'), findsOneWidget);
  });

  testWidgets('mouse drag upward on the handle maximizes', (tester) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();

    final handle = find.byKey(
      const ValueKey<String>('quick-create-drag-handle'),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close_fullscreen), findsOneWidget);
    expect(find.byTooltip('Collapse'), findsOneWidget);
  });

  testWidgets('dragging the handle down keeps the sheet compact', (
    tester,
  ) async {
    await tester.pumpWidget(_host(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const ValueKey<String>('quick-create-drag-handle')),
      const Offset(0, 40),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Collapse'), findsNothing);
    expect(find.byTooltip('Maximize'), findsOneWidget);
  });

  group('quickAddSummary', () {
    test('event summary includes date, start and end time', () async {
      final l10n = await _l10n();
      final draft = EventDraft.defaults(_fixedNow);
      final summary = quickAddSummary(draft, l10n, _fixedNow);
      expect(summary, contains(l10n.fabToday));
      expect(summary, contains('10:00 - 11:00'));
      expect(summary, contains(' · '));
    });

    test('task summary includes priority and due date', () async {
      final l10n = await _l10n();
      final draft = TaskDraft.defaults(_fixedNow)
          .copyWith(priority: 4, dueDate: DateTime(2026, 3, 4));
      final summary = quickAddSummary(draft, l10n, _fixedNow);
      expect(summary, contains('Max'));
      expect(summary, contains(l10n.fabToday));
      expect(summary, contains(' · '));
    });

    test('habit summary includes frequency and goal', () async {
      final l10n = await _l10n();
      final draft = HabitDraft.defaults(_fixedNow);
      final summary = quickAddSummary(draft, l10n, _fixedNow);
      expect(summary, contains(l10n.fabDailyPreset));
      // default goalType is check => Complete label
      expect(summary, contains(l10n.fabComplete));
    });

    test('note summary reflects pinned state', () async {
      final l10n = await _l10n();
      final pinned = NoteDraft.defaults(_fixedNow).copyWith(pinned: true);
      final unpinned = NoteDraft.defaults(_fixedNow);
      expect(quickAddSummary(pinned, l10n, _fixedNow), l10n.fabPinned);
      expect(quickAddSummary(unpinned, l10n, _fixedNow), l10n.fabNone);
    });

    test('countdown summary includes date and alert days', () async {
      final l10n = await _l10n();
      final draft = CountdownDraft.defaults(_fixedNow);
      final summary = quickAddSummary(draft, l10n, _fixedNow);
      expect(summary, contains(l10n.fabToday));
      expect(summary, contains(l10n.fabAlert));
      expect(summary, contains('3d'));
    });

    test('event summary shows all-day with days', () async {
      final l10n = await _l10n();
      final draft = (EventDraft.defaults(_fixedNow))
          .copyWith(isAllDay: true, allDayDays: 2, date: DateTime(2026, 3, 5));
      final summary = quickAddSummary(draft, l10n, _fixedNow);
      expect(summary, contains(l10n.fabTomorrow));
      expect(summary, contains(l10n.fabAllDay));
      expect(summary, contains('2'));
      expect(summary, contains(l10n.fabDays));
    });
  });

  group('PillFab modal handling', () {
    testWidgets(
      'open sheet stays mounted while a picker dialog opens from it',
      (tester) async {
        await tester.pumpWidget(_shellFabHost(tester));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('quick-create-pill')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('quick-create-pill')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );

        await tester.enterText(find.byType(TextField).first, 'Dialog draft');
        await tester.pump();

        showDialog<void>(
          context: tester.element(
            find.byKey(const ValueKey<String>('quick-create-barrier')),
          ),
          builder: (context) => AlertDialog(
            title: const Text('Pick date'),
            actions: <Widget>[
              TextButton(
                key: const ValueKey<String>('dialog-close'),
                onPressed: () => Navigator.of(context).pop<void>(),
                child: const Text('Close'),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pick date'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey<String>('dialog-close')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );
        expect(find.text('Dialog draft'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tapping a wheel alternative opens the real picker over the sheet',
      (tester) async {
        await tester.pumpWidget(_shellFabHost(tester));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('quick-create-pill')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, 'Due draft');
        await tester.pump();

        // Default kind is Task; column 0 is the due wheel.
        final dueWheel = find.byKey(sharedWheelColumnKey(0));
        await tester.ensureVisible(dueWheel);
        await tester.pumpAndSettle();
        await tester.tap(dueWheel);
        await tester.pumpAndSettle();

        expect(find.byType(DatePickerDialog), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );
        expect(find.text('Due draft'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.byType(DatePickerDialog), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('quick-create-card')),
          findsOneWidget,
        );
        expect(find.text('Due draft'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('closed pill hides under an unrelated dialog', (tester) async {
      await tester.pumpWidget(_shellFabHost(tester));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-pill')),
        findsOneWidget,
      );

      showDialog<void>(
        context: tester.element(find.byType(Scaffold).first),
        builder: (context) => AlertDialog(
          title: const Text('Unrelated'),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('unrelated-dialog-close'),
              onPressed: () => Navigator.of(context).pop<void>(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('quick-create-pill')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('unrelated-dialog-close')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('quick-create-pill')),
        findsOneWidget,
      );
    });
  });

  group('PillFab scroll visibility', () {
    final pillKey = find.byKey(const ValueKey<String>('quick-create-pill'));

    Widget scrollableContent() => ListView(
      children: <Widget>[
        for (var i = 0; i < 30; i++)
          SizedBox(height: 80, child: Text('Row $i')),
      ],
    );

    Widget nonScrollableContent() => const ColoredBox(
      key: ValueKey<String>('fab-drag-surface'),
      color: Color(0xFF112233),
      child: SizedBox.expand(),
    );

    void hidePill(WidgetTester tester) {
      ProviderScope.containerOf(tester.element(find.byType(AdaptiveShell)))
              .read(fabVisibleProvider.notifier)
              .state =
          false;
    }

    testWidgets('scroll down hides and scroll up reveals the pill', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shellFabHost(tester, content: scrollableContent()),
      );
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(pillKey, findsNothing);

      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a slow scroll down keeps the pill hidden on release', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shellFabHost(tester, content: scrollableContent()),
      );
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);

      // 6px per move never crosses the 12px single-update hide threshold,
      // but it is still scrolling down and must not reveal on release.
      hidePill(tester);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      for (var i = 0; i < 30; i++) {
        await gesture.moveBy(const Offset(0, -6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(pillKey, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'slow scroll down from a scrolled position stays hidden on release',
      (tester) async {
        await tester.pumpWidget(
          _shellFabHost(tester, content: scrollableContent()),
        );
        await tester.pumpAndSettle();
        expect(pillKey, findsOneWidget);

        // Scroll down first so the pill is hidden from a non-zero offset,
        // then scroll down slowly: no single update crosses the threshold.
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(pillKey, findsNothing);

        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(ListView)),
        );
        for (var i = 0; i < 30; i++) {
          await gesture.moveBy(const Offset(0, -6));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(pillKey, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('entering a non-scrollable destination reveals the pill', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shellFabHost(tester, content: scrollableContent()),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(pillKey, findsNothing);

      await tester.pumpWidget(
        _shellFabHost(tester, content: nonScrollableContent(), currentIndex: 1),
      );
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dragging down on a non-scrollable screen reveals the pill', (
      tester,
    ) async {
      await tester.pumpWidget(
        _shellFabHost(tester, content: nonScrollableContent()),
      );
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);

      hidePill(tester);
      await tester.pumpAndSettle();
      expect(pillKey, findsNothing);

      await tester.drag(
        find.byKey(const ValueKey<String>('fab-drag-surface')),
        const Offset(0, 200),
      );
      await tester.pumpAndSettle();
      expect(pillKey, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'dragging up on a non-scrollable screen reveals the pill on release',
      (tester) async {
        await tester.pumpWidget(
          _shellFabHost(tester, content: nonScrollableContent()),
        );
        await tester.pumpAndSettle();
        hidePill(tester);
        await tester.pumpAndSettle();
        expect(pillKey, findsNothing);

        await tester.drag(
          find.byKey(const ValueKey<String>('fab-drag-surface')),
          const Offset(0, -200),
        );
        await tester.pumpAndSettle();
        expect(pillKey, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('fabErrorMessage', () {
    test('maps known error codes to distinct messages', () async {
      final l10n = await _l10n();
      expect(fabErrorMessage(l10n, 'no_calendar'), l10n.fabNoCalendar);
      expect(fabErrorMessage(l10n, 'move_failed'), l10n.fabMoveFailed);
      expect(fabErrorMessage(l10n, 'read_only'), l10n.fabReadOnly);
      expect(fabErrorMessage(l10n, 'conflict'), l10n.fabConflict);
      expect(
        fabErrorMessage(l10n, 'unsupported_restored_draft'),
        l10n.fabUnsupportedRestoredDraft,
      );
      expect(
        fabErrorMessage(l10n, 'invalid_planned_end'),
        l10n.fabInvalidPlannedEnd,
      );
      expect(fabErrorMessage(l10n, 'invalid_rrule'), l10n.fabInvalidRrule);
      expect(fabErrorMessage(l10n, 'save_failed'), l10n.fabSaveFailed);
    });

    test('falls back to save failed for unknown or null', () async {
      final l10n = await _l10n();
      expect(fabErrorMessage(l10n, null), l10n.fabSaveFailed);
      expect(fabErrorMessage(l10n, 'something_else'), l10n.fabSaveFailed);
    });

    test('known codes do not fall back to generic save failed', () async {
      final l10n = await _l10n();
      final saveFailed = l10n.fabSaveFailed;
      for (final code in const <String>[
        'no_calendar',
        'move_failed',
        'read_only',
        'conflict',
        'unsupported_restored_draft',
        'invalid_planned_end',
        'invalid_rrule',
      ]) {
        expect(fabErrorMessage(l10n, code), isNot(saveFailed), reason: code);
      }
    });
  });

  group('QuickAddController.setScope', () {
    test('updates state scope', () {
      final container = ProviderContainer(
        overrides: [quickAddClockProvider.overrideWithValue(() => _fixedNow)],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(quickAddControllerProvider.notifier);

      expect(container.read(quickAddControllerProvider).scope, isNull);
      ctrl.setScope(EditScope.single);
      expect(
        container.read(quickAddControllerProvider).scope,
        EditScope.single,
      );
      ctrl.setScope(EditScope.all);
      expect(container.read(quickAddControllerProvider).scope, EditScope.all);
      ctrl.setScope(null);
      expect(container.read(quickAddControllerProvider).scope, isNull);
    });
  });
}
