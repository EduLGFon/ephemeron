import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/time_columns.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const List<WheelEntry> _days = <WheelEntry>[
  WheelEntry(label: 'Monday'),
  WheelEntry(label: 'Tuesday'),
  WheelEntry(label: 'Wednesday'),
  WheelEntry(label: 'Thursday'),
  WheelEntry(label: 'Friday'),
];

const List<WheelEntry> _times = <WheelEntry>[
  WheelEntry(label: '09:00'),
  WheelEntry(label: '09:05'),
  WheelEntry(label: '09:10'),
  WheelEntry(label: '09:15'),
  WheelEntry(label: '09:20'),
];

const List<WheelEntry> _hours = <WheelEntry>[
  WheelEntry(label: 'H10'),
  WheelEntry(label: 'H11'),
  WheelEntry(label: 'H12'),
  WheelEntry(label: 'H13'),
  WheelEntry(label: 'H14'),
];

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

class _RowHarness extends StatefulWidget {
  const _RowHarness();

  @override
  State<_RowHarness> createState() => _RowHarnessState();
}

class _RowHarnessState extends State<_RowHarness> {
  final List<int> dateCalls = <int>[];
  final List<int> timeCalls = <int>[];
  int date = 1;
  int time = 0;
  int? tappedColumn;

  void selectDate(int index) {
    setState(() => date = index);
  }

  @override
  Widget build(BuildContext context) {
    return SharedBandWheelRow(
      onTapColumn: (index) => setState(() => tappedColumn = index),
      columns: <WheelColumnSpec>[
        WheelColumnSpec(
          label: 'Date',
          entries: _days,
          selectedIndex: date,
          onSelected: (index) {
            dateCalls.add(index);
            setState(() => date = index);
          },
        ),
        WheelColumnSpec(
          label: 'Start',
          entries: _times,
          selectedIndex: time,
          accentIndex: time,
          loop: true,
          onSelected: (index) {
            timeCalls.add(index);
            setState(() => time = index);
          },
        ),
      ],
    );
  }
}

void main() {
  testWidgets(
    'one band, small labels, selected value and adjustable semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(const _RowHarness()));

      expect(find.text('DATE'), findsOneWidget);
      expect(find.text('START'), findsOneWidget);
      expect(find.byKey(kSharedWheelBandKey), findsOneWidget);
      final rowWidth = tester.getSize(find.byType(SharedBandWheelRow)).width;
      final band = tester.getSize(find.byKey(kSharedWheelBandKey));
      expect(band.width, rowWidth);
      expect(band.height, 132 / 3);

      final data = tester
          .getSemantics(find.byKey(sharedWheelColumnKey(0)))
          .getSemanticsData();
      expect(data.label, 'Date');
      expect(data.value, 'Tuesday');
      expect(data.increasedValue, 'Wednesday');
      expect(data.decreasedValue, 'Monday');
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);

      final scheme = Theme.of(tester.element(find.byType(SharedBandWheelRow)))
          .colorScheme;
      expect(
        tester.widget<Text>(find.text('Tuesday')).style?.color,
        scheme.primary,
      );
      expect(
        tester.widget<Text>(find.text('Monday')).style?.color,
        scheme.onSurfaceVariant,
      );

      await tester.tap(find.text('Wednesday'));
      await tester.pumpAndSettle();

      final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));
      expect(harness.dateCalls, <int>[2]);
      expect(harness.date, 2);
      expect(
        harness.tappedColumn,
        isNull,
        reason: 'tapping a wheel entry must not open the alternative',
      );
      expect(
        tester
            .getSemantics(find.byKey(sharedWheelColumnKey(0)))
            .getSemanticsData()
            .value,
        'Wednesday',
      );
      semantics.dispose();
    },
  );

  test('time wheel columns are narrower than a default column', () {
    final defaultColumn = WheelColumnSpec(
      label: 'Default',
      entries: const <WheelEntry>[],
      selectedIndex: 0,
      onSelected: (_) {},
    );
    expect(defaultColumn.flex, kWheelDefaultFlex);

    final columns = timeWheelColumns(
      label: 'Start',
      minuteOfDay: 9 * 60 + 30,
      onChanged: (_) {},
    );
    expect(columns, hasLength(2));
    expect(columns[0].flex, lessThan(kWheelDefaultFlex));
    expect(columns[1].flex, columns[0].flex);
  });

  testWidgets('row renders at 200 percent text scale', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Center(child: _RowHarness())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('DATE'), findsOneWidget);
  });

  testWidgets('external selection scrolls without reporting a change', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _RowHarness()));
    final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));

    harness.selectDate(4);
    await tester.pumpAndSettle();

    expect(harness.dateCalls, isEmpty);
    expect(harness.date, 4);
    expect(find.text('Friday'), findsOneWidget);
  });

  testWidgets('arrow keys and the centred tap drive the wheel row', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _RowHarness()));
    final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));

    // Tapping the centred value focuses the wheel, opens that column's
    // alternative and does not report a new selection.
    await tester.tap(find.byKey(sharedWheelColumnKey(0)));
    await tester.pump();
    expect(harness.tappedColumn, 0);
    expect(
      harness.dateCalls,
      isEmpty,
      reason: 'tapping the centred value must not change the selection',
    );
    harness.tappedColumn = null;

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(harness.dateCalls, <int>[2]);
    expect(harness.date, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(harness.dateCalls, <int>[2, 1]);
    expect(harness.date, 1);

    await tester.tap(find.byKey(sharedWheelColumnKey(1)));
    await tester.pump();
    expect(harness.tappedColumn, 1);

    await tester.tap(find.text('09:00'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(harness.timeCalls, <int>[4]);
    expect(harness.time, 4);
  });

  testWidgets('column titles never open the alternative', (tester) async {
    await tester.pumpWidget(_app(const _RowHarness()));
    final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));

    await tester.tap(find.text('DATE'));
    await tester.pump();
    expect(harness.tappedColumn, isNull);
    expect(harness.dateCalls, isEmpty);

    await tester.tap(find.text('START'));
    await tester.pump();
    expect(harness.tappedColumn, isNull);
    expect(harness.timeCalls, isEmpty);
  });

  testWidgets('mouse drag scrolls and snaps the column', (tester) async {
    await tester.pumpWidget(_app(const _RowHarness()));
    final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));
    final center = tester.getCenter(find.byKey(sharedWheelColumnKey(0)));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(center);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.dateCalls, contains(2));
    expect(harness.date, 2);
  });

  testWidgets('mouse wheel scroll moves the column', (tester) async {
    await tester.pumpWidget(_app(const _RowHarness()));
    final harness = tester.state<_RowHarnessState>(find.byType(_RowHarness));
    final center = tester.getCenter(find.byKey(sharedWheelColumnKey(0)));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 44)));
    await tester.pumpAndSettle();
    expect(harness.dateCalls, isNotEmpty);
    expect(harness.date, isNot(1));
  });

  testWidgets('selection haptics run only on mobile targets', (tester) async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final original = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = original);

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    wheelSelectionHaptic();
    await tester.pump();
    expect(calls, isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    wheelSelectionHaptic();
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'HapticFeedback.vibrate'),
      hasLength(1),
    );
  });

  testWidgets('big wheel overlay writes live and closes outside or on back', (
    tester,
  ) async {
    _setSize(tester, const Size(500, 900));
    var first = 1;
    var second = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () {
                  showBigWheelOverlay<void>(
                    context,
                    title: 'Start',
                    entries: _hours,
                    selectedIndex: first,
                    onSelected: (index) => first = index,
                    dualTime: true,
                    secondSelectedIndex: second,
                    onSecondSelected: (index) => second = index,
                    stepMinutes: 5,
                    presets: const <Widget>[Text('Now'), Text('Tonight')],
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(find.byKey(kBigWheelBandKey), findsOneWidget);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    final wheels = find.byType(ListWheelScrollView);
    expect(wheels, findsNWidgets(2));
    expect(tester.getSize(wheels.first).height, DsSpace.x48 * 5);

    // Dual-time overlay offers minute step chips that rebuild the minute wheel.
    expect(find.text('1m'), findsOneWidget);
    expect(find.text('5m'), findsOneWidget);
    expect(find.text('15m'), findsOneWidget);
    expect(find.text('30m'), findsOneWidget);

    await tester.tap(find.text('H14'));
    await tester.pumpAndSettle();
    expect(first, 4);

    await tester.tap(find.text('05'));
    await tester.pumpAndSettle();
    expect(second, 5);

    // Switching the step regenerates the minute wheel on the new grid.
    await tester.tap(find.text('15m'));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(second, 0, reason: 'step change rounds the selected minute');
    expect(find.text('05'), findsNothing);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsNothing);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsNothing);
  });

  testWidgets('non-zero initial minute opens on the correct row for any step', (
    tester,
  ) async {
    _setSize(tester, const Size(500, 900));
    // (initialMinute, stepMinutes, expectedMinute)
    const cases = <List<int>>[
      <int>[7, 5, 5],
      <int>[20, 15, 15],
      <int>[20, 30, 30],
      <int>[7, 15, 0],
    ];
    for (final entry in cases) {
      final minute = entry[0];
      final step = entry[1];
      final expected = entry[2];
      var reported = -1;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () {
                    showBigWheelOverlay<void>(
                      context,
                      title: 'Start',
                      entries: _hours,
                      selectedIndex: 0,
                      onSelected: (_) {},
                      dualTime: true,
                      secondSelectedIndex: minute,
                      onSecondSelected: (value) => reported = value,
                      stepMinutes: step.toDouble(),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
      final wheel = tester.widget<BandWheel>(
        find.byKey(const ValueKey<String>('big-wheel-second')),
      );
      expect(
        wheel.selectedIndex * step,
        expected,
        reason: 'minute $minute at step $step opens on $expected',
      );
      expect(
        wheel.entries[wheel.selectedIndex].label,
        expected.toString().padLeft(2, '0'),
      );
      expect(
        reported,
        -1,
        reason: 'opening the overlay must not report a selection',
      );

      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(kBigWheelOverlayKey), findsNothing);
    }
  });

  testWidgets('non dual-time overlay renders one wheel with unique labels', (
    tester,
  ) async {
    _setSize(tester, const Size(500, 900));
    var first = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () {
                  showBigWheelOverlay<void>(
                    context,
                    title: 'Start',
                    entries: _hours,
                    selectedIndex: first,
                    onSelected: (index) => first = index,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsOneWidget);
    expect(
      find.byType(ListWheelScrollView),
      findsOneWidget,
      reason: 'only a dual-time overlay gets a second wheel',
    );
    expect(find.text('1m'), findsNothing);
    expect(find.text('5m'), findsNothing);

    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .whereType<String>()
        .where((label) => label.startsWith('H'))
        .toList();
    expect(labels, isNotEmpty);
    expect(
      labels.toSet().length,
      labels.length,
      reason: 'a looping single wheel must not duplicate entry labels',
    );

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byKey(kBigWheelOverlayKey), findsNothing);
  });
}
