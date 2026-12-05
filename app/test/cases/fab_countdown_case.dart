import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_countdown.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

final _fixedNow = DateTime(2026, 3, 4, 9, 20);

Widget _app(WidgetTester tester, {Size? size, bool maximized = false}) {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  return ProviderScope(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _fixedNow),
      quickAddLocaleProvider.overrideWithValue('en'),
    ],
    child: MaterialApp(
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(
        body: maximized
            ? CountdownQuickAddLayout(maximized: true)
            : SingleChildScrollView(
                child: CountdownQuickAddLayout(maximized: false),
              ),
      ),
    ),
  );
}

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(CountdownQuickAddLayout)),
);

Future<void> _openCountdown(WidgetTester tester) async {
  final container = _container(tester);
  container
      .read(quickAddControllerProvider.notifier)
      .setKind(QuickAddKind.countdown);
  await tester.pump();
}

void main() {
  testWidgets('title field and yearly chip render', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);
    expect(find.byType(CountdownQuickAddLayout), findsOneWidget);
    expect(find.byType(FilterChip), findsWidgets);
    await tester.tap(find.byType(FilterChip).first);
    await tester.pump();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.yearlyRepeat, isTrue);
  });

  testWidgets('day month year wheels produce a valid clamped date', (
    tester,
  ) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);
    await tester.tap(find.text('Feb').first);
    await tester.pump();
    await tester.tap(find.text('31').first);
    await tester.pump();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate.month, 2);
    expect(draft.targetDate.day, lessThanOrEqualTo(29));
  });

  testWidgets('alert offset wheel updates draft', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);
    await tester.tap(find.text('7d').first);
    await tester.pump();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.alertOffsetDays, 7);
  });

  testWidgets('presets apply and undo', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);

    await tester.tap(find.text('New Year'));
    await tester.pump();
    var draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.yearlyRepeat, isTrue);
    expect(draft.targetDate.month, 1);
    expect(draft.targetDate.day, 1);
    await tester.tap(find.text('New Year'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.yearlyRepeat, isFalse);

    await tester.tap(find.text('+30 days'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.yearlyRepeat, isFalse);

    await tester.tap(find.text('+100 days'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate, isNotNull);
  });

  testWidgets('maximized shows repeat-yearly and show-age toggles', (
    tester,
  ) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    expect(find.text('Repeat yearly'), findsOneWidget);
    expect(find.text('Show age'), findsOneWidget);

    await tester.tap(find.text('Repeat yearly'));
    await tester.pump();
    var draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.yearlyRepeat, isTrue);

    await tester.tap(find.text('Show age'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.showAge, isTrue);
  });

  testWidgets('alert time setting opens overlay', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    await tester.tap(find.text('Alert time'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('big-wheel-overlay')),
      findsWidgets,
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  });

  testWidgets('linked to dialog selects type', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    await tester.tap(find.text('Linked to'));
    await tester.pumpAndSettle();
    expect(find.text('Task'), findsWidgets);
    await tester.tap(find.text('Task').first);
    await tester.pump();
    await tester.tap(find.text('OK').first);
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.linkedType, 'task');
  });

  testWidgets('320dp no overflow', (tester) async {
    await tester.pumpWidget(_app(tester, size: const Size(320, 700)));
    await _openCountdown(tester);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
