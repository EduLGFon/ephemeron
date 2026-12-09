import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/data/drift/app_database.dart'
    show AppDatabase, HabitLog, HabitSection;
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart'
    show QuickCreateMode, QuickCreateRequest;
import 'package:ephemeron/features/habits/application/habits_providers.dart'
    show habitByIdProvider, habitLogsProvider, habitSectionsProvider;
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/open_quick_add.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart'
    show quickCreateRequestProvider;
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/domain/habits/date_key.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/detail/habit_detail_pane.dart';
import 'package:ephemeron/features/quick_add/presentation/habit_edit/habit_delete.dart'
    show kHabitDeleteKey;
import 'package:ephemeron/features/quick_add/presentation/habit_edit/habit_parity.dart'
    show kHabitFreeAmountKey, kHabitNewSectionKey;
import 'package:ephemeron/features/quick_add/presentation/maximized/maximized_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_fixtures.dart';
import '../support/fab_contracts_support.dart';

final DateTime _fixedNow = DateTime(2026, 3, 4, 9, 20);

const List<HabitSection> _sections = <HabitSection>[
  HabitSection(
    id: 's1',
    name: 'Health',
    sortOrder: 0,
    createdAt: 0,
    updatedAt: 0,
  ),
  HabitSection(
    id: 's2',
    name: 'Study',
    sortOrder: 1,
    createdAt: 0,
    updatedAt: 0,
  ),
];

ThemeData _theme() =>
    EphemeronTheme.build(mode: 'light', platformBrightness: Brightness.light);

ProviderContainer _container({List<Override> overrides = const <Override>[]}) {
  final container = ProviderContainer(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _fixedNow),
      habitSectionsProvider.overrideWith((ref) => Stream.value(_sections)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  container
      .read(quickAddControllerProvider.notifier)
      .setKind(QuickAddKind.habit);
  return container;
}

Future<(ProviderContainer, AppLocalizations)> _pump(
  WidgetTester tester, {
  bool maximized = false,
  Size? size,
  void Function(QuickAddController controller)? configure,
  List<Override> overrides = const <Override>[],
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final container = _container(overrides: overrides);
  if (configure != null) {
    configure(container.read(quickAddControllerProvider.notifier));
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: _theme(),
        locale: const Locale('en'),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: HabitQuickAddLayout(maximized: maximized),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final l10n = AppLocalizations.of(
    tester.element(find.byType(HabitQuickAddLayout)),
  );
  return (container, l10n);
}

HabitDraft _habit(ProviderContainer container) =>
    container.read(quickAddControllerProvider).draft as HabitDraft;

Future<void> _tapPreset(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(kHabitPresetsKey),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

/// Taps the centred value of wheel [column], which opens its alternative.
Future<void> _tapWheelColumn(WidgetTester tester, int column) async {
  await tester.tap(find.byKey(sharedWheelColumnKey(column)));
  await tester.pumpAndSettle();
}

Future<void> _closeOverlay(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
}

Future<void> _tapTile(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _tapOverlayEntry(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(kBigWheelOverlayKey),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('title and section chip pick a habit section', (tester) async {
    final (container, l10n) = await _pump(tester);
    expect(find.text(l10n.fabTitleHint), findsOneWidget);
    expect(find.byKey(kHabitSectionChipKey), findsOneWidget);

    await tester.tap(find.byKey(kHabitSectionChipKey));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text('Health'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_habit(container).sectionId, 's1');
  });

  testWidgets('weekday preset applies, masks and undoes', (tester) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await _tapPreset(tester, l10n.fabWeekdaysPreset);
    expect(_habit(container).frequency, 'weekdays');
    expect(find.byKey(kHabitMaxWeekdayMask), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(kHabitMaxWeekdayMask),
        matching: find.byKey(const ValueKey<int>(0)),
      ),
    );
    await tester.pumpAndSettle();
    expect(_habit(container).weekdaysMask, 1);

    await _tapPreset(tester, l10n.fabWeekdaysPreset);
    expect(_habit(container).frequency, 'daily');
    expect(find.byKey(kHabitMaxWeekdayMask), findsNothing);
  });

  testWidgets('three-per-week preset sets and clears weekly target', (
    tester,
  ) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await _tapPreset(tester, l10n.fabThreePerWeek);
    expect(_habit(container).frequency, 'weekly');
    expect(_habit(container).weeklyTarget, 3);
    expect(find.byKey(kHabitMaxWeeklyTarget), findsOneWidget);

    await _tapPreset(tester, l10n.fabThreePerWeek);
    expect(_habit(container).weeklyTarget, isNull);
  });

  testWidgets('every-two-days preset sets and clears interval', (tester) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await _tapPreset(tester, l10n.fabEvery2Days);
    expect(_habit(container).frequency, 'interval');
    expect(_habit(container).intervalDays, 2);
    expect(find.byKey(kHabitMaxInterval), findsOneWidget);

    await _tapPreset(tester, l10n.fabEvery2Days);
    expect(_habit(container).intervalDays, isNull);
  });

  testWidgets('daily preset is active by default and can be re-applied', (
    tester,
  ) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    expect(_habit(container).frequency, 'daily');
    await _tapPreset(tester, l10n.fabDailyPreset);
    expect(_habit(container).frequency, 'daily');
    expect(find.byKey(kHabitMaxWeekdayMask), findsNothing);
  });

  testWidgets('goal, amount and reminder wheels write through', (tester) async {
    final (container, l10n) = await _pump(tester);

    // Columns: 0 repeat, 1 goal, 2 amount, 3 hour, 4 minute.
    await _tapWheelColumn(tester, 1);
    await tester.tap(find.text(l10n.fabTime).last);
    await tester.pumpAndSettle();
    expect(_habit(container).goalType, 'time');

    await _tapWheelColumn(tester, 2);
    await tester.enterText(find.byType(TextField).last, '7');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, 7);

    await _tapWheelColumn(tester, 3);
    await tester.enterText(find.byType(TextField).last, '05:05');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(_habit(container).reminderMinute, 305);
  });

  testWidgets('conditional fields follow frequency', (tester) async {
    final (container, _) = await _pump(
      tester,
      maximized: true,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(
          frequency: 'weekly',
          weeklyTarget: 1,
        ),
      ),
    );
    expect(find.byKey(kHabitMaxWeeklyTarget), findsOneWidget);
    expect(find.byKey(kHabitMaxInterval), findsNothing);
    expect(find.byKey(kHabitMaxWeekdayMask), findsNothing);

    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (draft) => (draft as HabitDraft).copyWith(
            frequency: 'interval',
            intervalDays: 2,
          ),
        );
    await tester.pumpAndSettle();
    expect(find.byKey(kHabitMaxInterval), findsOneWidget);
    expect(find.byKey(kHabitMaxWeeklyTarget), findsNothing);
    expect(find.byKey(kHabitMaxWeekdayMask), findsNothing);

    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (draft) => (draft as HabitDraft).copyWith(frequency: 'weekdays'),
        );
    await tester.pumpAndSettle();
    expect(find.byKey(kHabitMaxWeekdayMask), findsOneWidget);
    expect(find.byKey(kHabitMaxInterval), findsNothing);
    expect(find.byKey(kHabitMaxWeeklyTarget), findsNothing);
  });

  testWidgets('maximized adds habit settings without a description or create', (
    tester,
  ) async {
    final (_, l10n) = await _pump(tester, maximized: true);
    for (final key in <Key>[
      kHabitMaxIncrement,
      kHabitMaxStartDate,
      kHabitMaxDuration,
      kHabitMaxGoalType,
      kHabitMaxUnit,
      kHabitMaxAmount,
      kHabitMaxReminder,
      kHabitMaxAlarmStyle,
    ]) {
      expect(find.byKey(key), findsOneWidget);
    }
    expect(find.text(l10n.fabCreateHabit), findsNothing);
    expect(find.text(l10n.fabDescriptionHint), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('maximized reminder and alarm tiles write through', (
    tester,
  ) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await tester.ensureVisible(find.byKey(kHabitMaxReminder));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(kHabitMaxReminder));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text('05:05'),
      ),
    );
    await tester.pumpAndSettle();
    for (var step = 0; step < 17; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(_habit(container).reminderMinute, 390);
    await _closeOverlay(tester);

    await tester.ensureVisible(find.byKey(kHabitMaxAlarmStyle));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(kHabitMaxAlarmStyle));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text(l10n.fabAlert),
      ),
    );
    await tester.pumpAndSettle();
    expect(_habit(container).alarmPreset.id, 'full_short');
  });

  testWidgets('compact layout fits a 320dp viewport', (tester) async {
    final (_, _) = await _pump(tester, size: const Size(320, 800));
    expect(tester.takeException(), isNull);
    expect(find.byKey(kSharedWheelBandKey), findsOneWidget);
    expect(find.byKey(kHabitSectionChipKey), findsOneWidget);
    expect(find.byKey(kHabitPresetsKey), findsOneWidget);
    expect(find.byKey(kHabitMaxStartDate), findsNothing);
  });

  testWidgets('reminder wheel reads back 05:00 and clearing writes null', (
    tester,
  ) async {
    final (container, _) = await _pump(
      tester,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(reminderMinute: 5 * 60),
      ),
    );
    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(find.byKey(sharedWheelColumnKey(3)))
          .getSemanticsData()
          .value,
      '05',
    );
    expect(
      tester
          .getSemantics(find.byKey(sharedWheelColumnKey(4)))
          .getSemanticsData()
          .value,
      '00',
    );
    semantics.dispose();

    await _tapWheelColumn(tester, 3);
    await tester.enterText(find.byType(TextField).last, '');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(_habit(container).reminderMinute, isNull);
  });

  testWidgets('unit dialog saves and clears the draft', (tester) async {
    final (container, _) = await _pump(tester, maximized: true);
    final fieldFinder = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    String saveLabel() =>
        MaterialLocalizations.of(find.byType(AlertDialog).evaluate().single)
            .saveButtonLabel;

    await _tapTile(tester, kHabitMaxUnit);
    await tester.enterText(fieldFinder, 'pages');
    await tester.tap(find.text(saveLabel()));
    await tester.pumpAndSettle();
    expect(_habit(container).unit, 'pages');

    await _tapTile(tester, kHabitMaxUnit);
    await tester.enterText(fieldFinder, '');
    await tester.tap(find.text(saveLabel()));
    await tester.pumpAndSettle();
    expect(_habit(container).unit, isNull);
  });

  testWidgets('increment overlay writes the selected step', (tester) async {
    final (container, _) = await _pump(tester, maximized: true);
    await _tapTile(tester, kHabitMaxIncrement);
    await _tapOverlayEntry(tester, '5.0');
    expect(_habit(container).increment, 5.0);
  });

  testWidgets('start date picker writes the chosen day', (tester) async {
    final (container, _) = await _pump(tester, maximized: true);
    await _tapTile(tester, kHabitMaxStartDate);
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('10'),
      ),
    );
    await tester.tap(
      find.text(
        MaterialLocalizations.of(
          find.byType(DatePickerDialog).evaluate().single,
        ).okButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
    expect(_habit(container).startDate, DateTime(2026, 3, 10));
  });

  testWidgets('duration tile sets days and clears back to no end', (
    tester,
  ) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await _tapTile(tester, kHabitMaxDuration);
    await _tapOverlayEntry(tester, '30 ${l10n.fabDays}');
    expect(_habit(container).goalDurationDays, 30);

    await _closeOverlay(tester);
    await _tapTile(tester, kHabitMaxDuration);
    await _tapOverlayEntry(tester, l10n.fabNoEnd);
    expect(_habit(container).goalDurationDays, isNull);
  });

  testWidgets('goal type and amount tiles write the draft', (tester) async {
    final (container, l10n) = await _pump(tester, maximized: true);
    await _tapTile(tester, kHabitMaxGoalType);
    await _tapOverlayEntry(tester, l10n.fabTime);
    expect(_habit(container).goalType, 'time');

    await _closeOverlay(tester);
    await _tapTile(tester, kHabitMaxAmount);
    await _tapOverlayEntry(tester, '2');
    expect(_habit(container).goalAmount, 2.0);
  });

  testWidgets('generic interval wheel choice sets a two-day interval', (
    tester,
  ) async {
    final (container, l10n) = await _pump(
      tester,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(
          frequency: 'weekdays',
          weekdaysMask: 1,
        ),
      ),
    );
    await _tapWheelColumn(tester, 0);
    await tester.tap(find.text(l10n.fabEvery2Days).last);
    await tester.pumpAndSettle();
    expect(_habit(container).frequency, 'interval');
    expect(_habit(container).intervalDays, 2);
  });

  testWidgets('every N days option applies after dialog dismissal', (
    tester,
  ) async {
    final (container, l10n) = await _pump(tester);
    await _tapWheelColumn(tester, 0);
    await tester.tap(find.text(l10n.fabEveryNDays).last);
    await tester.pumpAndSettle();
    expect(_habit(container).frequency, 'interval');
    expect(_habit(container).intervalDays, 2);
  });

  testWidgets('frequency changes clear fields of other modes', (tester) async {
    final (container, l10n) = await _pump(
      tester,
      maximized: true,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(
          frequency: 'weekdays',
          weekdaysMask: 1,
          weeklyTarget: 5,
          intervalDays: 7,
        ),
      ),
    );
    await _tapPreset(tester, l10n.fabDailyPreset);
    var draft = _habit(container);
    expect(draft.weekdaysMask, 0);
    expect(draft.weeklyTarget, isNull);
    expect(draft.intervalDays, isNull);

    await _tapPreset(tester, l10n.fabThreePerWeek);
    draft = _habit(container);
    expect(draft.weeklyTarget, 3);
    expect(draft.weekdaysMask, 0);
    expect(draft.intervalDays, isNull);

    await _tapPreset(tester, l10n.fabEvery2Days);
    draft = _habit(container);
    expect(draft.intervalDays, 2);
    expect(draft.weeklyTarget, isNull);
    expect(draft.weekdaysMask, 0);
  });

  testWidgets('edit mode delete confirms and schedules an undoable delete', (
    tester,
  ) async {
    final AppDatabase db = newTestDb();
    addTearDown(db.close);
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Read',
      frequency: 'daily',
      startDate: '2026-03-01',
    );
    final container = _container(
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.habit,
            entityId: id,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _theme(),
          locale: const Locale('en'),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: HabitQuickAddLayout(maximized: false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(kHabitDeleteKey), findsOneWidget);

    await tester.tap(find.byKey(kHabitDeleteKey));
    await tester.pumpAndSettle();
    expect(find.text('Delete habit?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Habit deleted.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    final pending = await db.select(db.pendingOperations).get();
    expect(
      pending.any(
        (op) => op.entity == 'habit' && op.entityId == id && op.op == 'delete',
      ),
      isTrue,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final afterUndo = await db.select(db.pendingOperations).get();
    expect(afterUndo, isEmpty);
    // Drain the undo-window timer owned by PendingOperations.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  testWidgets('free amount field writes decimals outside the wheel', (
    tester,
  ) async {
    final (container, _) = await _pump(tester);
    await tester.enterText(find.byKey(kHabitFreeAmountKey), '12.5');
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, 12.5);

    await tester.enterText(find.byKey(kHabitFreeAmountKey), '');
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, isNull);
  });

  testWidgets('compact amount dialog cancel keeps amount, clear nulls it', (
    tester,
  ) async {
    final (container, _) = await _pump(
      tester,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(goalAmount: 5),
      ),
    );

    await _tapWheelColumn(tester, 2);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, 5);

    await _tapWheelColumn(tester, 2);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '',
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, isNull);
  });

  testWidgets('maximized amount dialog cancel keeps amount, clear nulls it', (
    tester,
  ) async {
    final (container, _) = await _pump(
      tester,
      maximized: true,
      configure: (controller) => controller.updateDraft(
        (draft) => (draft as HabitDraft).copyWith(goalAmount: 5),
      ),
    );

    await _tapTile(tester, kHabitMaxFreeAmount);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, 5);

    await _tapTile(tester, kHabitMaxFreeAmount);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '',
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(_habit(container).goalAmount, isNull);
  });

  testWidgets('section picker creates a new section and selects it', (
    tester,
  ) async {
    final AppDatabase db = newTestDb();
    addTearDown(db.close);
    final (container, _) = await _pump(
      tester,
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    await tester.tap(find.byKey(kHabitSectionChipKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(kHabitNewSectionKey));
    await tester.pumpAndSettle();
    expect(find.text('New section'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Creativity',
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    final sections = await db.select(db.habitSections).get();
    final created = sections.firstWhere(
      (section) => section.name == 'Creativity',
    );
    expect(_habit(container).sectionId, created.id);
  });

  testWidgets('compact habit fits 320dp at 2x text with free amount', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(kHabitFreeAmountKey), findsOneWidget);
    expect(find.byKey(kHabitSectionChipKey), findsOneWidget);
  });
  testWidgets('openQuickAddHabitEditContext sets a habit edit request', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                openQuickAddHabitEditContext(context, habitId: 'h-42');
              });
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Builder)),
      listen: false,
    );
    final req = container.read(quickCreateRequestProvider);
    expect(req?.kind, QuickAddKind.habit);
    expect(req?.entityId, 'h-42');
    expect(req?.mode, QuickCreateMode.edit);
  });

  test('legacy restoredDraft create applies all habit keys', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.habit,
        restoredDraft: <String, dynamic>{
          'name': 'Stale habit',
          'amount': '2.5',
          'unit': 'min',
          'step': '0.5',
          'sectionId': 's9',
          'frequency': 'weekly',
          'weekdaysMask': 5,
          'weeklyTarget': 4,
          'intervalDays': 3,
          'startDate': '2026-04-01T00:00:00.000',
          'reminderTime': '07:30',
          'alarmPreset': 'full_short',
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as HabitDraft;
    expect(draft.name, 'Stale habit');
    expect(draft.goalAmount, 2.5);
    expect(draft.unit, 'min');
    expect(draft.increment, 0.5);
    expect(draft.sectionId, 's9');
    expect(draft.frequency, 'weekly');
    expect(draft.weekdaysMask, 5);
    expect(draft.weeklyTarget, 4);
    expect(draft.intervalDays, 3);
    expect(draft.startDate, DateTime(2026, 4, 1));
    expect(draft.reminderMinute, 7 * 60 + 30);
    expect(draft.alarmPreset.id, 'full_short');
  });

  test('habit edit overlays restoredDraft on the loaded entity', () async {
    final h = newFabContractHarness();
    final repo = HabitRepository(h.db);
    final id = await repo.createHabit(
      name: 'Real habit',
      frequency: 'daily',
      weekdaysMask: 127,
      startDate: '2026-03-01',
      unit: 'count',
      goalAmount: 1,
      increment: 1,
      alarmPreset: 'notification',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.habit,
        entityId: id,
        mode: QuickCreateMode.edit,
        restoredDraft: <String, dynamic>{
          'name': 'Stale habit',
          'frequency': 'weekly',
          'amount': '3',
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as HabitDraft;
    expect(draft.name, 'Stale habit');
    expect(draft.frequency, 'weekly');
    expect(draft.goalAmount, 3);
    // entity-only preserved
    expect(draft.unit, 'count');
    expect(draft.startDate, DateTime(2026, 3, 1));
  });

  test('note restoredDraft yields unsupported_restored_draft', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.note,
        restoredDraft: <String, dynamic>{'title': 'Stale'},
      ),
    );
    final state = h.container.read(quickAddControllerProvider);
    expect(state.error, 'unsupported_restored_draft');
  });

  testWidgets('habit detail pane marks done and opens edit', (tester) async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = HabitRepository(db);
    final id = await repo.createHabit(
      name: 'Read',
      frequency: 'daily',
      startDate: habitDateKey(DateTime.now()),
    );
    final habit = await repo.habitById(id);
    var edited = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(db),
          habitByIdProvider(id).overrideWith((ref) => Future.value(habit)),
          habitLogsProvider(id)
              .overrideWith((ref) => Stream.value(const <HabitLog>[])),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HabitDetailPane(
              habitId: id,
              onEdit: () => edited = true,
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Read'), findsOneWidget);
    await tester.tap(find.text('Mark as concluded'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final day = habitDateKey(DateTime.now());
    expect((await repo.logFor(id, day))?.done, isTrue);

    await tester.tap(find.text('Edit'));
    await tester.pump();
    expect(edited, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
