import 'package:ephemeron/features/stream/presentation/hints/stream_hint_host.dart';
import 'package:ephemeron/features/stream/presentation/hints/stream_hint_store.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<StreamHintStore> _store(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return StreamHintStore(await SharedPreferences.getInstance());
}

Widget _host(StreamHintStore store, [Key? key]) {
  return MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Column(
        children: [StreamHintHost(key: key, store: store)],
      ),
    ),
  );
}

Widget _hostWithAvailability(
  StreamHintStore store,
  StreamHintAvailability availability, [
  Key? key,
]) {
  return MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Column(
        children: [
          StreamHintHost(key: key, store: store, availability: availability),
        ],
      ),
    ),
  );
}

void main() {
  setUp(resetStreamHintSessionForTesting);

  test('first unseen hint in spec order is the tray hint', () async {
    final store = await _store(<String, Object>{});

    expect(
      store.firstUnseen(const StreamHintAvailability()),
      StreamHintId.tray,
    );
  });

  testWidgets('shows the first hint when nothing was dismissed', (
    tester,
  ) async {
    final store = await _store(<String, Object>{});

    await tester.pumpWidget(_host(store));
    await tester.pump();

    expect(
      find.text('Drag a tray task onto the day to schedule it.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, 'Got it'), findsOneWidget);
  });

  testWidgets('dismiss persists the hint id and hides the banner', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final store = StreamHintStore(prefs);

    await tester.pumpWidget(_host(store));
    await tester.pump();
    expect(find.byKey(const Key('streamHint_tray')), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Got it'));
    await tester.pump();

    expect(find.byKey(const Key('streamHint_tray')), findsNothing);
    expect(
      find.text('Drag a tray task onto the day to schedule it.'),
      findsNothing,
    );
    expect(prefs.getBool('stream_hints_tray'), isTrue);
    expect(store.isSeen(StreamHintId.tray), isTrue);
  });

  testWidgets('next session shows the next unseen hint', (tester) async {
    final store = await _store(<String, Object>{'stream_hints_tray': true});

    await tester.pumpWidget(_host(store));
    await tester.pump();
    expect(
      find.text('Tap any block to peek at its details and edit them.'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, 'Got it'));
    await tester.pump();
    expect(find.byKey(const Key('streamHint_peek')), findsNothing);

    // A new host (next launch) picks up after the persisted dismissals.
    resetStreamHintSessionForTesting();
    await tester.pumpWidget(_host(store, const ValueKey('session2')));
    await tester.pump();
    expect(find.byKey(const Key('streamHint_slipped')), findsOneWidget);
  });

  testWidgets('renders nothing when every hint was seen', (tester) async {
    final store = await _store(<String, Object>{
      for (final id in StreamHintId.values) StreamHintStore.keyFor(id): true,
    });

    await tester.pumpWidget(_host(store));
    await tester.pump();

    expect(find.byType(Card), findsNothing);
    expect(find.widgetWithText(TextButton, 'Got it'), findsNothing);
  });

  testWidgets('unavailable surfaces are skipped without being marked', (
    tester,
  ) async {
    // Tray, peek, slipped and focus dismissed; the habit gutter and
    // countdown landmarks are absent (no day-surface controller), so with
    // only unavailable surfaces left the host renders nothing.
    final store = await _store(<String, Object>{
      'stream_hints_tray': true,
      'stream_hints_peek': true,
      'stream_hints_slipped': true,
      'stream_hints_focus': true,
    });
    const unavailable = StreamHintAvailability(habit: false, countdown: false);

    await tester.pumpWidget(_hostWithAvailability(store, unavailable));
    await tester.pump();

    expect(find.byType(Card), findsNothing);
    expect(store.isSeen(StreamHintId.habit), isFalse);
    expect(store.isSeen(StreamHintId.countdown), isFalse);

    // The same dismissal state with the surfaces present shows habit next.
    resetStreamHintSessionForTesting();
    await tester.pumpWidget(
      _hostWithAvailability(
        store,
        const StreamHintAvailability(),
        const ValueKey('surfaces-present'),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('streamHint_habit')), findsOneWidget);
  });

  testWidgets('at most one hint per app session', (tester) async {
    final store = await _store(<String, Object>{});

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              StreamHintHost(store: store),
              StreamHintHost(store: store),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('streamHint_tray')), findsOneWidget);
  });
}
