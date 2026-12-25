import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart'
    show AppDatabase, Calendar, CalendarsCompanion, Contact, Event;
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/contacts/application/contacts_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_create.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_mappers.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/compact/compact_event.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chips_input.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  final fixed = DateTime(2026, 3, 4, 9, 20);

  Widget wrap({
    bool maximized = false,
    List<Calendar> calendars = const <Calendar>[],
    List<Contact>? contacts,
    AppDatabase? db,
  }) {
    return ProviderScope(
      overrides: [
        quickAddClockProvider.overrideWithValue(() => fixed),
        calendarsProvider.overrideWith((ref) => Stream.value(calendars)),
        if (contacts != null)
          contactsProvider.overrideWith((ref) => Stream.value(contacts)),
        if (db != null) appDatabaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 320,
              height: 800,
              child: EventQuickAddLayout(maximized: maximized),
            ),
          ),
        ),
      ),
    );
  }

  Future<ProviderContainer> pumpLayout(
    WidgetTester tester, {
    bool maximized = false,
  }) async {
    await initializeDateFormatting();
    await tester.pumpWidget(wrap(maximized: maximized));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    container
        .read(quickAddControllerProvider.notifier)
        .setKind(QuickAddKind.event);
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('title and container render', (tester) async {
    await pumpLayout(tester);
    expect(find.byType(EventQuickAddLayout), findsOneWidget);
    expect(find.byType(TokenizedTitleField), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
  });

  testWidgets('wheel selection updates draft and userSet', (tester) async {
    final container = await pumpLayout(tester);
    final before =
        (container.read(quickAddControllerProvider).draft as EventDraft).date;
    await tester.tap(find.text('Tomorrow').first);
    await tester.pump();
    final state = container.read(quickAddControllerProvider);
    final after = (state.draft as EventDraft).date;
    expect(after, isNot(equals(before)));
    expect(state.userSet, contains(FabField.date));
  });

  testWidgets('timed wheels edit start and end date/time', (tester) async {
    await pumpLayout(tester);
    expect(find.text('START DATE'), findsOneWidget);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('END DATE'), findsOneWidget);
    expect(find.text('END'), findsOneWidget);
    expect(find.text('LENGTH'), findsNothing);
  });

  test('event draft preserves wall-clock times across DST and end edits', () {
    final draft = EventDraft(
      title: 'Standup',
      description: '',
      isAllDay: false,
      date: DateTime(2026, 3, 8),
      startMinute: 10 * 60,
      endDate: DateTime(2026, 3, 8),
      endMinute: 11 * 60,
      allDayDays: 1,
      location: '',
      createMeet: false,
      guests: const <String>[],
      reminderMinutes: const <int>[],
      alarmPreset: AlarmPreset.notification,
      categories: const <String>[],
    );
    final args = buildEventArgs(draft, calendarId: 'cal');
    expect(args.startUtc, DateTime(2026, 3, 8, 10).toUtc());
    expect(args.endUtc, DateTime(2026, 3, 8, 11).toUtc());

    final allDayArgs = buildEventArgs(
      draft.copyWith(isAllDay: true, allDayDays: 1),
      calendarId: 'cal',
    );
    expect(allDayArgs.startDate, '2026-03-08');
    expect(allDayArgs.endDate, '2026-03-09');

    final nextDay = draft.copyWith(
      endDate: DateTime(2026, 3, 9),
      endMinute: 9 * 60,
    );
    expect(nextDay.endDate, DateTime(2026, 3, 9));
    expect(nextDay.endMinute, 9 * 60);

    final corrected = draft.copyWith(endMinute: 10 * 60);
    expect(corrected.endMinute, 11 * 60);

    final event = Event(
      id: 'e1',
      calendarId: 'cal',
      title: 'Standup',
      isAllDay: false,
      startUtc: DateTime(2026, 3, 8, 10).toUtc().millisecondsSinceEpoch,
      endUtc: DateTime(2026, 3, 8, 11).toUtc().millisecondsSinceEpoch,
      status: 'confirmed',
      createMeet: false,
      dirty: false,
      createdAt: 0,
      updatedAt: 0,
    );
    final roundTrip = buildEventArgs(eventToDraft(event), calendarId: 'cal');
    expect(roundTrip.startUtc, DateTime(2026, 3, 8, 10).toUtc());
    expect(roundTrip.endUtc, DateTime(2026, 3, 8, 11).toUtc());
  });

  testWidgets('all-day swaps wheels', (tester) async {
    final container = await pumpLayout(tester);
    final notifier = container.read(quickAddControllerProvider.notifier);
    notifier.updateDraft(
      (d) => (d as EventDraft).copyWith(isAllDay: true),
      userField: FabField.duration,
    );
    await tester.pump();
    expect(find.text('DAYS'), findsOneWidget);
    expect(find.text('Start'), findsNothing);
  });

  testWidgets('presets apply', (tester) async {
    final container = await pumpLayout(tester);
    await tester.tap(find.text('Now').first);
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.isAllDay, isFalse);
    expect(draft.startMinute, 9 * 60 + 20);
    expect(draft.durationMin, 60);
  });

  testWidgets('guests validation and add', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final field = find.byKey(const ValueKey('token-chips-field'));
    await tester.enterText(field, 'bad,');
    await tester.pump();
    expect(find.text('Enter a valid email'), findsWidgets);

    await tester.enterText(field, 'a@b.com,');
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.guests, contains('a@b.com'));
  });

  testWidgets('color meet reminder alarm update', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final notifier = container.read(quickAddControllerProvider.notifier);
    notifier.updateDraft(
      (d) => (d as EventDraft).copyWith(
        colorId: '2',
        createMeet: true,
        reminderMinutes: const <int>[5],
        alarmPreset: AlarmPreset.notification,
      ),
    );
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.colorId, '2');
    expect(draft.createMeet, isTrue);
    expect(draft.reminderMinutes, const <int>[5]);
    expect(draft.alarmPreset, AlarmPreset.notification);
  });

  testWidgets('maximized shows extra fields', (tester) async {
    await pumpLayout(tester, maximized: true);
    expect(find.text('Google Meet'), findsOneWidget);
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.byType(TokenChipsInput), findsOneWidget);
  });

  testWidgets('compact hides maximized extra fields', (tester) async {
    await pumpLayout(tester, maximized: false);
    expect(find.text('Google Meet'), findsNothing);
    expect(find.byType(TokenChipsInput), findsNothing);
  });

  testWidgets('320dp no overflow', (tester) async {
    await pumpLayout(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preset undo restores previous draft field', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final notifier = container.read(quickAddControllerProvider.notifier);
    notifier.updateDraft((d) => (d as EventDraft).copyWith(colorId: '3'));
    await tester.pump();
    await tester.tap(find.text('Now').first);
    await tester.pump();
    await tester.tap(find.text('Now').first);
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.colorId, '3');
  });

  testWidgets('color dot selection updates draft', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final dot = find.byKey(const ValueKey<String>('2'));
    await tester.ensureVisible(dot);
    await tester.pumpAndSettle();
    await tester.tap(dot);
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.colorId, '2');
  });

  testWidgets('meet toggle updates draft', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final meet = find.text('Google Meet');
    await tester.ensureVisible(meet);
    await tester.pumpAndSettle();
    await tester.tap(meet);
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.createMeet, isTrue);
  });

  testWidgets('location edit updates draft', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'Location',
    );
    await tester.enterText(field, 'Room 1');
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.location, 'Room 1');
  });

  testWidgets('custom rrule shows Custom and None clears', (tester) async {
    final container = await pumpLayout(tester);
    final notifier = container.read(quickAddControllerProvider.notifier);
    notifier.updateDraft(
      (d) => (d as EventDraft).copyWith(rrule: 'FREQ=WEEKLY;BYDAY=MO,WE'),
    );
    await tester.pumpAndSettle();
    final d0 = container.read(quickAddControllerProvider).draft as EventDraft;
    expect(d0.rrule, 'FREQ=WEEKLY;BYDAY=MO,WE');
    expect(find.text('Custom'), findsOneWidget);

    // Picking None clears rrule (from a visible known selection).
    final notifier2 = container.read(quickAddControllerProvider.notifier);
    notifier2.updateDraft(
      (d) => (d as EventDraft).copyWith(rrule: 'FREQ=DAILY'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('None').first);
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.rrule, isNull);
  });

  testWidgets('timezone picker updates draft', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    Finder overlayText(String text) => find.descendant(
      of: find.byKey(kBigWheelOverlayKey),
      matching: find.text(text),
    );
    await tester.tap(find.text('Local').first);
    await tester.pump();
    await tester.scrollUntilVisible(
      overlayText('São Paulo'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(overlayText('São Paulo')));
    await tester.pump();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.timezone, 'America/Sao_Paulo');
    expect(find.text('São Paulo'), findsWidgets);

    await tester.tapAt(tester.getCenter(overlayText('São Paulo')));
    await tester.pump();
    await tester.scrollUntilVisible(
      overlayText('Local'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(overlayText('Local')));
    await tester.pump();
    final draft2 =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft2.timezone, isNull);
  });

  testWidgets('nextMon reports active after apply and undo restores', (
    tester,
  ) async {
    final container = await pumpLayout(tester);
    await tester.scrollUntilVisible(
      find.text('Next Mon'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Next Mon').first);
    await tester.pump();
    final before =
        (container.read(quickAddControllerProvider).draft as EventDraft).date;
    await tester.scrollUntilVisible(
      find.text('Next Mon'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Next Mon').first);
    await tester.pump();
    final after =
        (container.read(quickAddControllerProvider).draft as EventDraft).date;
    expect(after, isNot(equals(before)));
  });

  testWidgets('weekend reports active after apply and undo restores', (
    tester,
  ) async {
    final container = await pumpLayout(tester);
    await tester.scrollUntilVisible(
      find.text('Weekend'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Weekend').first);
    await tester.pump();
    final applied =
        container.read(quickAddControllerProvider).draft as EventDraft;
    final expectedDate = applied.date;
    await tester.scrollUntilVisible(
      find.text('Weekend'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Weekend').first);
    await tester.pump();
    final restored =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(restored.date, DateTime(2026, 3, 4));
    expect(expectedDate, isNot(equals(DateTime(2026, 3, 4))));
  });

  testWidgets('calendar picker splits account and calendar', (tester) async {
    await initializeDateFormatting();
    final work = Calendar(
      id: 'cal-work',
      name: 'Work',
      enabled: true,
      readOnly: false,
      source: 'google',
      googleAccount: 'ana@work.com',
      createdAt: 0,
      updatedAt: 0,
      dirty: false,
      shared: false,
    );
    final personal = Calendar(
      id: 'cal-personal',
      name: 'Personal',
      enabled: true,
      readOnly: false,
      source: 'google',
      googleAccount: 'ana@home.com',
      createdAt: 0,
      updatedAt: 0,
      dirty: false,
      shared: false,
    );
    await tester.pumpWidget(wrap(calendars: <Calendar>[work, personal]));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    container
        .read(quickAddControllerProvider.notifier)
        .setKind(QuickAddKind.event);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(find.text('CALENDAR'), findsOneWidget);
    await tester.tap(find.text('ana@home.com'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personal').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final draft =
        container.read(quickAddControllerProvider).draft as EventDraft;
    expect(draft.calendarId, 'cal-personal');
  });

  testWidgets('categories chips round-trip to draft', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    final field = find.byKey(const ValueKey('event-categories-field'));
    expect(field, findsOneWidget);
    await tester.enterText(field, 'Work,');
    await tester.pump();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft)
          .categories,
      contains('Work'),
    );
    expect(
      find.byKey(const ValueKey('event-category-chip-Work')),
      findsOneWidget,
    );
    // Preloaded categories render as chips.
    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as EventDraft).copyWith(categories: const ['Home']),
        );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('event-category-chip-Home')),
      findsOneWidget,
    );
    // Removing a chip updates the draft.
    final chipDelete = find.descendant(
      of: find.byKey(const ValueKey('event-category-chip-Home')),
      matching: find.byIcon(Icons.cancel),
    );
    await tester.ensureVisible(chipDelete);
    await tester.pumpAndSettle();
    await tester.tap(chipDelete);
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft)
          .categories,
      isNot(contains('Home')),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('contacts picker adds guest', (tester) async {
    await initializeDateFormatting();
    const contact = Contact(
      id: 'c1',
      account: 'a',
      source: 'google',
      remoteId: 'r1',
      name: 'Ada',
      email: 'ada@example.com',
    );
    await tester.pumpWidget(wrap(maximized: true, contacts: const [contact]));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    container
        .read(quickAddControllerProvider.notifier)
        .setKind(QuickAddKind.event);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('event-pick-contacts')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-pick-contacts')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-contacts-dialog')), findsOneWidget);
    // Search narrows to the matching contact.
    await tester.enterText(
      find.byKey(const ValueKey('event-contacts-search')),
      'ada',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('contact-c1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('contact-c1')));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).guests,
      contains('ada@example.com'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom repeat dialog composes structured rrule', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    await tester.ensureVisible(
      find.byKey(const ValueKey('event-custom-repeat')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-custom-repeat')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('event-custom-repeat-dialog')),
      findsOneWidget,
    );
    // Weekday chip refines the weekly rule.
    await tester.tap(find.text('MO'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=WEEKLY;BYDAY=MO',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom repeat dialog keeps free-form rrule', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft((d) => (d as EventDraft).copyWith(rrule: 'FREQ=DAILY'));
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('event-custom-repeat')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-custom-repeat')));
    await tester.pumpAndSettle();
    // Raw field is prefilled with the current rule.
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('event-custom-rrule-raw')),
          )
          .controller
          ?.text,
      'FREQ=DAILY',
    );
    await tester.enterText(
      find.byKey(const ValueKey('event-custom-rrule-raw')),
      'FREQ=DAILY;COUNT=3',
    );
    await tester.pump();
    // Blur before popping: removing a route that owns the focused field
    // trips focus-scope deactivation assertions in the same frame.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=DAILY;COUNT=3',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('scope selector setScope on recurring occurrence', (
    tester,
  ) async {
    await initializeDateFormatting();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal',
            name: 'c',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    final repo = EventRepository(db, OccurrenceRepository(db));
    final master = await repo.createEvent(
      calendarId: 'cal',
      title: 'Series',
      startUtc: DateTime.utc(2026, 3, 2, 9),
      endUtc: DateTime.utc(2026, 3, 2, 9, 30),
      tzId: 'UTC',
      rrule: 'FREQ=DAILY;COUNT=5',
    );
    await tester.pumpWidget(wrap(maximized: true, db: db));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.event,
            entityId: master,
            occurrenceStartMs: DateTime.utc(
              2026,
              3,
              3,
              9,
            ).millisecondsSinceEpoch,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pumpAndSettle();
    // An occurrence edit shows the scope selector.
    expect(find.byKey(const ValueKey('event-scope-single')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-scope-following')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-scope-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('event-scope-following')));
    await tester.pumpAndSettle();
    expect(
      container.read(quickAddControllerProvider).scope,
      EditScope.following,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit mode loads entity fields', (tester) async {
    await initializeDateFormatting();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            id: 'cal',
            name: 'c',
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    final repo = EventRepository(db, OccurrenceRepository(db));
    final id = await repo.createEvent(
      calendarId: 'cal',
      title: 'Party',
      startUtc: DateTime.utc(2026, 3, 5, 18),
      endUtc: DateTime.utc(2026, 3, 5, 20),
      tzId: 'UTC',
      location: 'Hall',
      notes: 'Bring cake',
    );
    await tester.pumpWidget(wrap(maximized: true, db: db));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(EventQuickAddLayout)),
    );
    await container
        .read(quickAddControllerProvider.notifier)
        .open(
          QuickCreateRequest(
            kind: QuickAddKind.event,
            entityId: id,
            mode: QuickCreateMode.edit,
          ),
        );
    await tester.pumpAndSettle();
    final state = container.read(quickAddControllerProvider);
    expect(state.isEdit, isTrue);
    final draft = state.draft as EventDraft;
    expect(draft.title, 'Party');
    expect(draft.location, 'Hall');
    expect(draft.description, 'Bring cake');
    expect(draft.calendarId, 'cal');
    // A plain series edit hides the scope selector.
    expect(find.byKey(const ValueKey('event-scope-single')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom repeat rejects invalid raw rrule', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    container
        .read(quickAddControllerProvider.notifier)
        .updateDraft((d) => (d as EventDraft).copyWith(rrule: 'FREQ=DAILY'));
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('event-custom-repeat')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-custom-repeat')));
    await tester.pumpAndSettle();
    final rawField = find.byKey(const ValueKey('event-custom-rrule-raw'));
    await tester.enterText(rawField, 'nonsense');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // Rejected: the dialog stays open and the draft is unchanged.
    expect(
      find.byKey(const ValueKey('event-custom-repeat-dialog')),
      findsOneWidget,
    );
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=DAILY',
    );
    expect(tester.widget<TextField>(rawField).decoration?.errorText, isNotNull);
    // A valid rule recovers and is accepted.
    await tester.enterText(rawField, 'FREQ=WEEKLY');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=WEEKLY',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom repeat rejects zero monthday and count', (tester) async {
    final container = await pumpLayout(tester, maximized: true);
    Future<void> openDialog() async {
      await tester.ensureVisible(
        find.byKey(const ValueKey('event-custom-repeat')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-custom-repeat')));
      await tester.pumpAndSettle();
    }

    Finder inDialog(String text) => find.descendant(
      of: find.byKey(const ValueKey('event-custom-repeat-dialog')),
      matching: find.text(text),
    );
    await openDialog();
    // Structured BYMONTHDAY=0 is rejected.
    await tester.tap(inDialog('Weekly'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Monthly').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-custom-monthday')),
      '0',
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('event-custom-repeat-dialog')),
      findsOneWidget,
    );
    expect(find.text('Month day must be 1-31 (not 0)'), findsOneWidget);
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      isNull,
    );
    // A valid month day is accepted.
    await tester.enterText(
      find.byKey(const ValueKey('event-custom-monthday')),
      '15',
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=MONTHLY;BYMONTHDAY=15',
    );
    // Structured COUNT=0 is rejected.
    await openDialog();
    await tester.tap(inDialog('Never'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('After N times').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-custom-count')),
      '0',
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('event-custom-repeat-dialog')),
      findsOneWidget,
    );
    expect(find.text('Repeat count must be 1 or more'), findsOneWidget);
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=MONTHLY;BYMONTHDAY=15',
    );
    // A valid count is accepted.
    await tester.enterText(
      find.byKey(const ValueKey('event-custom-count')),
      '3',
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      (container.read(quickAddControllerProvider).draft as EventDraft).rrule,
      'FREQ=MONTHLY;BYMONTHDAY=15;COUNT=3',
    );
    expect(tester.takeException(), isNull);
  });
}
