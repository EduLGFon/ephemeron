import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/presentation/open_quick_add.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart'
    show quickCreateRequestProvider;
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart'
    show QuickCreateMode, QuickCreateRequest;
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_countdown.dart';
import 'package:ephemeron/features/quick_add/presentation/countdown_edit/countdown_link_options.dart'
    show countdownLinkEventsProvider;
import 'package:ephemeron/features/quick_add/presentation/widgets/shared_band_wheel_row.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';
import '../support/fab_contracts_support.dart';

final _fixedNow = DateTime(2026, 3, 4, 9, 20);

Widget _app(
  WidgetTester tester, {
  Size? size,
  bool maximized = false,
  List<Override> overrides = const <Override>[],
}) {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  return ProviderScope(
    overrides: <Override>[
      quickAddClockProvider.overrideWithValue(() => _fixedNow),
      quickAddLocaleProvider.overrideWithValue('en'),
      ...overrides,
    ],
    child: MaterialApp(
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CountdownQuickAddLayout(maximized: maximized),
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
    final semantics = tester.ensureSemantics();

    // Initial draft date is valid.
    var draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate.year, _fixedNow.year);
    expect(draft.targetDate.month, _fixedNow.month);
    expect(draft.targetDate.day, _fixedNow.day);

    // Month wheel: March -> February.
    var node = tester.semantics.find(find.byKey(sharedWheelColumnKey(1)));
    node.owner!.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();

    // Day wheel: climb to 31, clamped to February's last day.
    for (var i = 0; i < 27; i++) {
      node = tester.semantics.find(find.byKey(sharedWheelColumnKey(0)));
      node.owner!.performAction(node.id, SemanticsAction.increase);
      await tester.pump();
    }

    // Year wheel: +1 year.
    node = tester.semantics.find(find.byKey(sharedWheelColumnKey(2)));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await tester.pump();

    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate.month, 2);
    expect(draft.targetDate.day, lessThanOrEqualTo(29));
    expect(draft.targetDate.year, _fixedNow.year + 1);

    semantics.dispose();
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

  testWidgets('notes field updates draft', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);
    await tester.enterText(find.byType(TextField).last, 'hello notes');
    await tester.pump();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.notes, 'hello notes');
  });

  testWidgets('alert time change updates draft', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    await tester.ensureVisible(find.text('Alert time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alert time'));
    await tester.pumpAndSettle();
    final node = tester.semantics.find(
      find.byKey(const ValueKey<String>('big-wheel-first')),
    );
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.alertTimeMinute, 10 * 60);
  });

  testWidgets('now preset jumps the alert time overlay to current time', (
    tester,
  ) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    await tester.ensureVisible(find.text('Alert time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alert time'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('big-wheel-overlay')),
      findsOneWidget,
    );
    await tester.tap(find.text('Now'));
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.alertTimeMinute, _fixedNow.hour * 60 + _fixedNow.minute);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  });

  testWidgets('alarm preset picker changes draft', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    await _openCountdown(tester);
    await tester.ensureVisible(find.text('Alarm style'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alarm style'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full screen - short sound').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply').first);
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.alarmPreset.id, 'full_short');
  });

  testWidgets('presets apply and undo', (tester) async {
    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);

    final initialDraft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    final initialDate = initialDraft.targetDate;
    final initialRepeat = initialDraft.yearlyRepeat;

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
    expect(draft.targetDate, dateOnly(_fixedNow).add(const Duration(days: 30)));
    await tester.tap(find.text('+30 days'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate, initialDate);
    expect(draft.yearlyRepeat, initialRepeat);

    await tester.tap(find.text('+100 days'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(
      draft.targetDate,
      dateOnly(_fixedNow).add(const Duration(days: 100)),
    );
    await tester.tap(find.text('+100 days'));
    await tester.pump();
    draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.targetDate, initialDate);
    expect(draft.yearlyRepeat, initialRepeat);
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
    await tester.ensureVisible(find.text('Linked to'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linked to'));
    await tester.pumpAndSettle();
    expect(find.text('Task'), findsWidgets);
    await tester.tap(find.text('Task').first);
    await tester.pump();
    await tester.tap(find.text('Apply').first);
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.linkedType, isNull);
    expect(draft.linkedId, isNull);
  });

  testWidgets('linked to dialog sets linked id for a task', (tester) async {
    final task = Task(
      id: 't1',
      title: 'My Task',
      priority: 0,
      pinned: false,
      wontDo: false,
      sortOrder: 0,
      createdAt: 0,
      updatedAt: 0,
      dirty: true,
    );
    await tester.pumpWidget(
      _app(
        tester,
        maximized: true,
        overrides: <Override>[
          openTasksProvider(null)
              .overrideWith((ref) => Stream.value(<Task>[task])),
        ],
      ),
    );
    await _openCountdown(tester);
    await tester.ensureVisible(find.text('Linked to'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linked to'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Task').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My Task').first);
    await tester.pump();
    await tester.tap(find.text('Apply').first);
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.linkedType, 'task');
    expect(draft.linkedId, 't1');
  });

  testWidgets('edit mode loads countdown fields and writes back', (
    tester,
  ) async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = CountdownRepository(db);
    final id = await repo.createCountdown(
      title: 'Birthday',
      targetDate: '2026-05-01',
      yearlyRepeat: true,
      showAge: true,
      notes: 'party',
      alertOffsetDays: 7,
      alertTimeMin: 8 * 60,
      linkedType: 'habit',
      linkedId: 'h1',
    );
    await tester.pumpWidget(
      _app(
        tester,
        maximized: true,
        overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
      ),
    );
    final container = _container(tester);
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.countdown,
            entityId: id,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pumpAndSettle();

    var draft =
        container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(draft.title, 'Birthday');
    expect(draft.notes, 'party');
    expect(draft.targetDate, DateTime(2026, 5, 1));
    expect(draft.yearlyRepeat, isTrue);
    expect(draft.showAge, isTrue);
    expect(draft.alertOffsetDays, 7);
    expect(draft.alertTimeMinute, 8 * 60);
    expect(draft.linkedType, 'habit');
    expect(draft.linkedId, 'h1');
    expect(find.text('Repeat yearly'), findsOneWidget);
    expect(find.text('Show age'), findsOneWidget);
    expect(find.text('Habit'), findsOneWidget);

    final notifier = container.read(quickAddControllerProvider.notifier);
    notifier.setPlainTitle('Birthday edit');
    notifier.updateDraft(
      (current) => (current as CountdownDraft).copyWith(
        alertOffsetDays: 1,
        showAge: false,
      ),
    );
    expect(await notifier.submit(), isTrue);
    final rows = await db.select(db.countdowns).get();
    expect(rows.single.title, 'Birthday edit');
    expect(rows.single.alertOffsetDays, 1);
    expect(rows.single.showAge, isFalse);
    expect(rows.single.linkedType, 'habit');
    expect(rows.single.linkedId, 'h1');
  });

  testWidgets('typed request preseeds title date and link', (tester) async {
    await tester.pumpWidget(_app(tester, maximized: true));
    final container = _container(tester);
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.countdown,
            initialTitle: 'Launch day',
            initialDate: DateTime(2026, 12, 31),
            linkedType: 'event',
            linkedId: 'e1',
          ),
        );
    await tester.pumpAndSettle();
    final draft =
        container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(draft.title, 'Launch day');
    expect(draft.targetDate, DateTime(2026, 12, 31));
    expect(draft.linkedType, 'event');
    expect(draft.linkedId, 'e1');
    expect(find.text('Event'), findsOneWidget);
  });

  testWidgets('link picker includes events and applies the selected event', (
    tester,
  ) async {
    final occurrence = OccurrenceCacheData(
      id: 'occ1',
      eventId: 'e1',
      title: 'Concert',
      startUtc: 0,
      endUtc: 0,
      dayKey: '2026-03-04',
      sourceType: 'local',
    );
    await tester.pumpWidget(
      _app(
        tester,
        maximized: true,
        overrides: <Override>[
          countdownLinkEventsProvider.overrideWith(
            (ref) => Stream.value(<OccurrenceCacheData>[occurrence]),
          ),
        ],
      ),
    );
    await _openCountdown(tester);
    await tester.ensureVisible(find.text('Linked to'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linked to'));
    await tester.pumpAndSettle();
    expect(find.text('Event'), findsWidgets);
    await tester.tap(find.text('Event').first);
    await tester.pumpAndSettle();
    expect(find.text('Concert'), findsOneWidget);

    await tester.tap(find.text('Concert'));
    await tester.tap(find.text('Apply').first);
    await tester.pumpAndSettle();
    final draft =
        _container(tester).read(quickAddControllerProvider).draft
            as CountdownDraft;
    expect(draft.linkedType, 'event');
    expect(draft.linkedId, 'e1');
  });

  testWidgets('compact countdown fits 320dp at 2x text in edit mode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(_app(tester));
    await _openCountdown(tester);
    _container(tester)
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (draft) => (draft as CountdownDraft).copyWith(
            linkedType: 'task',
            linkedId: 't1',
          ),
        );
    await tester.pump();
    final state = _container(tester).read(quickAddControllerProvider);
    expect(state.isEdit, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp no overflow', (tester) async {
    await tester.pumpWidget(_app(tester, size: const Size(320, 700)));
    await _openCountdown(tester);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'openQuickAddCountdownEditContext sets a countdown edit request',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  openQuickAddCountdownEditContext(
                    context,
                    countdownId: 'c-42',
                  );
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
      expect(req?.kind, QuickAddKind.countdown);
      expect(req?.entityId, 'c-42');
      expect(req?.mode, QuickCreateMode.edit);
    },
  );

  test('legacy restoredDraft create applies all countdown keys', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        restoredDraft: <String, dynamic>{
          'title': 'Stale cd',
          'notes': 'n',
          'date': '2026-04-02',
          'yearlyRepeat': true,
          'showAge': true,
          'alertOffsetDays': 7,
          'alertHour': 8,
          'alertMinute': 15,
          'alarmPreset': 'full_short',
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(draft.title, 'Stale cd');
    expect(draft.notes, 'n');
    expect(draft.targetDate, DateTime(2026, 4, 2));
    expect(draft.yearlyRepeat, isTrue);
    expect(draft.showAge, isTrue);
    expect(draft.alertOffsetDays, 7);
    expect(draft.alertTimeMinute, 8 * 60 + 15);
    expect(draft.alarmPreset.id, 'full_short');
  });

  test('countdown edit overlays restoredDraft on the loaded entity', () async {
    final h = newFabContractHarness();
    final repo = CountdownRepository(h.db);
    final id = await repo.createCountdown(
      title: 'Real cd',
      targetDate: '2026-03-01',
      yearlyRepeat: false,
      showAge: false,
      notes: 'real notes',
      alertOffsetDays: 3,
      alertTimeMin: 9 * 60,
      alarmPreset: 'notification',
    );
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        entityId: id,
        mode: QuickCreateMode.edit,
        restoredDraft: <String, dynamic>{
          'title': 'Stale cd',
          'yearlyRepeat': true,
          'alertOffsetDays': 1,
        },
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(draft.title, 'Stale cd');
    expect(draft.yearlyRepeat, isTrue);
    expect(draft.alertOffsetDays, 1);
    // entity-only preserved
    expect(draft.notes, 'real notes');
    expect(draft.targetDate, DateTime(2026, 3, 1));
  });

  test('countdown linked event create preseed', () async {
    final h = newFabContractHarness();
    await h.ctrl.open(
      QuickCreateRequest(
        kind: QuickAddKind.countdown,
        initialTitle: 'Birthday',
        initialDate: DateTime(2026, 5, 1),
        linkedType: 'event',
        linkedId: 'e-1',
        mode: QuickCreateMode.create,
      ),
    );
    final draft =
        h.container.read(quickAddControllerProvider).draft as CountdownDraft;
    expect(draft.title, 'Birthday');
    expect(draft.targetDate, DateTime(2026, 5, 1));
    expect(draft.linkedType, 'event');
    expect(draft.linkedId, 'e-1');
  });
}
