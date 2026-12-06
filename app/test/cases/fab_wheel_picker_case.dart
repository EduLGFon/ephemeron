import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/core/design/components/wheel_picker.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<ProviderContainer> _pumpPill(
  WidgetTester tester, {
  Size size = const Size(500, 900),
  List<TaskList> lists = const <TaskList>[],
}) async {
  _setSize(tester, size);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      taskListsProvider.overrideWith((ref) => Stream.value(lists)),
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
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: QuickAddPill())),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return container;
}

TaskList _list(String id, String name) => TaskList(
  id: id,
  name: name,
  sortOrder: 0,
  createdAt: 0,
  updatedAt: 0,
  dirty: false,
);

Future<void> _openPill(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('quick-create-pill')));
  await tester.pumpAndSettle();
}

Future<void> _jumpWheel(WidgetTester tester, String wheelKey, int index) async {
  final wheel = tester.widget<ListWheelScrollView>(
    find.descendant(
      of: find.byKey(ValueKey<String>(wheelKey)),
      matching: find.byType(ListWheelScrollView),
    ),
  );
  (wheel.controller! as FixedExtentScrollController).jumpToItem(index);
  await tester.pumpAndSettle();
}

T? _wheelValue<T>(WidgetTester tester, String wheelKey) =>
    tester.widget<WheelPicker<T>>(find.byKey(ValueKey<String>(wheelKey))).value;

String _header(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey<String>(key))).data!;

void main() {
  testWidgets('entity wheel scroll changes kind and hint without modal', (
    tester,
  ) async {
    await _pumpPill(tester);
    await _openPill(tester);

    await _jumpWheel(tester, 'quick-create-kind-wheel', 2);
    expect(find.byType(BottomSheet), findsNothing);

    expect(_header(tester, 'quick-create-kind-label'), 'Type');
    expect(
      _wheelValue<QuickAddKind>(tester, 'quick-create-kind-wheel'),
      QuickAddKind.habit,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('quick-create-input')),
          )
          .decoration
          ?.hintText,
      'Meditate every day',
    );
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-frequency-wheel')),
      findsOneWidget,
    );
  });

  testWidgets(
    'priority wheel scroll updates the wheel and typing -p2 stays source',
    (tester) async {
      await _pumpPill(tester);
      await _openPill(tester);

      await _jumpWheel(tester, 'quick-create-prio-wheel', 1);
      expect(find.byType(BottomSheet), findsNothing);

      expect(_header(tester, 'quick-create-prio-label'), 'Priority');
      expect(_wheelValue<int>(tester, 'quick-create-prio-wheel'), 1);

      await tester.enterText(
        find.byKey(const ValueKey<String>('quick-create-input')),
        'task -p2',
      );
      await tester.pumpAndSettle();

      expect(_header(tester, 'quick-create-prio-label'), 'Priority');
      expect(_wheelValue<int>(tester, 'quick-create-prio-wheel'), 2);
    },
  );

  testWidgets('list wheel scroll selects list values inline', (tester) async {
    await _pumpPill(tester, lists: <TaskList>[_list('l1', 'Work')]);
    await _openPill(tester);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('quick-create-list-wheel')),
    );
    await tester.pumpAndSettle();
    await _jumpWheel(tester, 'quick-create-list-wheel', 1);
    expect(find.byType(BottomSheet), findsNothing);
    expect(_header(tester, 'quick-create-list-label'), 'List');
    expect(_wheelValue<String?>(tester, 'quick-create-list-wheel'), 'l1');

    await _jumpWheel(tester, 'quick-create-list-wheel', 0);
    expect(_wheelValue<String?>(tester, 'quick-create-list-wheel'), isNull);
  });

  testWidgets('time wheels scroll updates time values without modal', (
    tester,
  ) async {
    await _pumpPill(tester);
    await _openPill(tester);

    expect(_header(tester, 'quick-create-time-label'), 'Time');

    await _jumpWheel(tester, 'quick-create-time-hour-wheel', 9);
    await _jumpWheel(tester, 'quick-create-time-minute-wheel', 30);
    expect(find.byType(BottomSheet), findsNothing);

    expect(_header(tester, 'quick-create-time-label'), 'Time');
    expect(_wheelValue<int>(tester, 'quick-create-time-hour-wheel'), 9);
    expect(_wheelValue<int>(tester, 'quick-create-time-minute-wheel'), 30);
  });

  testWidgets('habit frequency adds the matching detail wheel', (tester) async {
    await _pumpPill(tester);
    await _openPill(tester);

    await _jumpWheel(tester, 'quick-create-kind-wheel', 2);
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-days-wheel')),
      findsNothing,
    );

    await _jumpWheel(tester, 'quick-create-habit-frequency-wheel', 1);
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-days-wheel')),
      findsOneWidget,
    );

    await _jumpWheel(tester, 'quick-create-habit-frequency-wheel', 2);
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-target-wheel')),
      findsOneWidget,
    );

    await _jumpWheel(tester, 'quick-create-habit-frequency-wheel', 3);
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-interval-wheel')),
      findsOneWidget,
    );
  });

  testWidgets('habit frequency follows typed weekday recurrence', (
    tester,
  ) async {
    await _pumpPill(tester);
    await _openPill(tester);

    await _jumpWheel(tester, 'quick-create-kind-wheel', 2);
    await tester.enterText(
      find.byKey(const ValueKey<String>('quick-create-input')),
      'Meditate every monday',
    );
    await tester.pumpAndSettle();

    expect(
      _wheelValue<String>(tester, 'quick-create-habit-frequency-wheel'),
      'weekdays',
    );
    expect(
      find.byKey(const ValueKey<String>('quick-create-habit-days-wheel')),
      findsOneWidget,
    );
  });
}
