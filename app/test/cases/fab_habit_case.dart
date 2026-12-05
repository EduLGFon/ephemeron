import 'package:ephemeron/core/design/theme.dart';
import 'package:ephemeron/data/drift/app_database.dart' show HabitSection;
import 'package:ephemeron/features/habits/application/habits_providers.dart'
    show habitSectionsProvider;
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/maximized/maximized_habit.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _fixedNow),
      habitSectionsProvider.overrideWith((ref) => Stream.value(_sections)),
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
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final container = _container();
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

Future<void> _closeOverlay(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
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

    await tester.longPress(find.byKey(sharedWheelColumnKey(1)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text(l10n.fabTime),
      ),
    );
    await tester.pumpAndSettle();
    expect(_habit(container).goalType, 'time');
    await _closeOverlay(tester);

    await tester.longPress(find.byKey(sharedWheelColumnKey(2)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text('2'),
      ),
    );
    await tester.pumpAndSettle();
    for (var step = 0; step < 5; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(_habit(container).goalAmount, 7);
    await _closeOverlay(tester);

    await tester.longPress(find.byKey(sharedWheelColumnKey(3)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(kBigWheelOverlayKey),
        matching: find.text('05:05'),
      ),
    );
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
}
