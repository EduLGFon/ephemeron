import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/auth/application/auth_providers.dart';
import 'package:ephemeron/features/auth/data/backend_auth.dart';
import 'package:ephemeron/features/auth/presentation/account_health_dot.dart';
import 'package:ephemeron/features/auth/presentation/auth_screen.dart';
import 'package:ephemeron/features/sync/application/sync_providers.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

import 'backend_auth_case.dart' show FakeBackend, MemoryTokenStore;

class _MutableGoogleAccounts extends GoogleAccountsNotifier {
  _MutableGoogleAccounts(this.initial);

  final List<String> initial;

  @override
  List<String> build() => List<String>.from(initial);

  void replace(List<String> next) => state = List<String>.from(next);
}

class _MutableMicrosoftAccounts extends MicrosoftAccountsNotifier {
  _MutableMicrosoftAccounts(this.initial);

  final List<String> initial;

  @override
  List<String> build() => List<String>.from(initial);

  void replace(List<String> next) => state = List<String>.from(next);
}

class _MutableMicrosoftReconnectAccounts
    extends MicrosoftReconnectAccountsNotifier {
  _MutableMicrosoftReconnectAccounts(this.initial);

  final List<String> initial;

  @override
  List<String> build() => List<String>.from(initial);
}

class _MutableGoogleReconsent extends GoogleReconsentAccounts {
  _MutableGoogleReconsent(this.initial);

  final List<String> initial;

  @override
  List<String> build() => List<String>.from(initial);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('backend sign-in shows sync controls', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final auth = BackendAuth(
      client: FakeBackend(),
      tokenStore: MemoryTokenStore(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(auth),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await tester.pump();
    expect(find.text('Create account'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'user@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password (8+ characters)'),
      'password123',
    );
    await tester.ensureVisible(find.text('Sign in'));
    await tester.pump();
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Sync now'), findsOneWidget);
    // Close the db and unmount inside the test body so Drift's
    // stream-close timer fires before the pending-timer check.
    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('account rows are keyed by id and buttons keep one handler', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final auth = BackendAuth(
      client: FakeBackend(),
      tokenStore: MemoryTokenStore(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(auth),
          googleAccountsProvider.overrideWith(
            () => _MutableGoogleAccounts(const <String>['user@example.com']),
          ),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    expect(
      find.byKey(const ValueKey('google-account-user@example.com')),
      findsOneWidget,
    );
    final section = find.byKey(const ValueKey('google-section'));
    expect(
      tester.widget<AppAnimatedSwitcher>(section).child.key,
      const ValueKey('google-user@example.com'),
    );
    final button = find.widgetWithText(FilledButton, 'Add account');
    final pressable = find.ancestor(
      of: button,
      matching: find.byType(PressableScale),
    );
    expect(pressable, findsOneWidget);
    expect(tester.widget<PressableScale>(pressable).onTap, isNull);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('auth motion is instant under reduced motion', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final auth = BackendAuth(
      client: FakeBackend(),
      tokenStore: MemoryTokenStore(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(auth),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const AuthScreen(),
        ),
      ),
    );
    await tester.pump();

    // Zero-duration switchers settle on the first frame; assert before any
    // extra settle so a queued animation cannot hide behind extra pumps.
    expect(find.byType(AppAnimatedSwitcher), findsNWidgets(3));
    expect(tester.binding.transientCallbackCount, 0);
    await settle(tester);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('google account add and remove cross-fades the collection', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        backendAuthProvider.overrideWithValue(
          BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
        ),
        googleAccountsProvider.overrideWith(
          () => _MutableGoogleAccounts(const <String>[
            'b@example.com',
            'a@example.com',
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    final section = find.byKey(const ValueKey('google-section'));
    expect(
      tester.widget<AppAnimatedSwitcher>(section).child.key,
      const ValueKey('google-a@example.com|b@example.com'),
    );
    expect(
      find.byKey(const ValueKey('google-account-a@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('google-account-b@example.com')),
      findsOneWidget,
    );

    // Remove one account and add another while a third stays present.
    (container.read(googleAccountsProvider.notifier) as _MutableGoogleAccounts)
        .replace(const <String>['a@example.com', 'c@example.com']);
    await tester.pump();
    expect(
      tester.widget<AppAnimatedSwitcher>(section).child.key,
      const ValueKey('google-a@example.com|c@example.com'),
    );
    // Sample the in-flight cross-fade: the outgoing collection is still
    // mounted next to the incoming one while the 180 ms fade runs.
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.byKey(const ValueKey('google-account-b@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('google-account-c@example.com')),
      findsOneWidget,
    );
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('google-account-a@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('google-account-c@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('google-account-b@example.com')),
      findsNothing,
    );
    expect(tester.binding.transientCallbackCount, 0);
    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('microsoft account add and remove cross-fades the collection', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        backendAuthProvider.overrideWithValue(
          BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
        ),
        microsoftAccountsProvider.overrideWith(
          () => _MutableMicrosoftAccounts(const <String>[
            'b@example.com',
            'a@example.com',
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    final section = find.byKey(const ValueKey('microsoft-section'));
    expect(
      tester.widget<AppAnimatedSwitcher>(section).child.key,
      const ValueKey('microsoft-a@example.com|b@example.com'),
    );
    expect(
      find.byKey(const ValueKey('microsoft-account-a@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('microsoft-account-b@example.com')),
      findsOneWidget,
    );

    (container.read(microsoftAccountsProvider.notifier)
            as _MutableMicrosoftAccounts)
        .replace(const <String>['a@example.com', 'c@example.com']);
    await tester.pump();
    expect(
      tester.widget<AppAnimatedSwitcher>(section).child.key,
      const ValueKey('microsoft-a@example.com|c@example.com'),
    );
    // Sample the in-flight cross-fade before settling the collection.
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      find.byKey(const ValueKey('microsoft-account-b@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('microsoft-account-c@example.com')),
      findsOneWidget,
    );
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('microsoft-account-a@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('microsoft-account-c@example.com')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('microsoft-account-b@example.com')),
      findsNothing,
    );
    expect(tester.binding.transientCallbackCount, 0);
    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'account collection transitions are instant under reduced motion',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(
            BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
          ),
          googleAccountsProvider.overrideWith(
            () => _MutableGoogleAccounts(const <String>[
              'b@example.com',
              'a@example.com',
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child ?? const SizedBox.shrink(),
            ),
            home: const AuthScreen(),
          ),
        ),
      );
      await settle(tester);

      (container.read(googleAccountsProvider.notifier)
              as _MutableGoogleAccounts)
          .replace(const <String>['a@example.com', 'c@example.com']);
      await tester.pump();
      final section = find.byKey(const ValueKey('google-section'));
      expect(
        tester.widget<AppAnimatedSwitcher>(section).child.key,
        const ValueKey('google-a@example.com|c@example.com'),
      );
      expect(
        find.byKey(const ValueKey('google-account-c@example.com')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('google-account-b@example.com')),
        findsNothing,
      );
      await settle(tester);
      expect(tester.binding.transientCallbackCount, 0);
      await db.close();
      await tester.pumpWidget(Container());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('microsoft account needing reconnect shows a reconnect action', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        backendAuthProvider.overrideWithValue(
          BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
        ),
        microsoftAccountsProvider.overrideWith(
          () => _MutableMicrosoftAccounts(const <String>['user@example.com']),
        ),
        microsoftReconnectAccountsProvider.overrideWith(
          () => _MutableMicrosoftReconnectAccounts(const <String>[
            'user@example.com',
          ]),
        ),
        accountHealthProvider.overrideWith(
          (ref) async => const AccountHealthSnapshot(<AccountHealthEntry>[]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    expect(
      find.byKey(const ValueKey('microsoft-account-user@example.com')),
      findsOneWidget,
    );
    expect(find.text('Reconnect required'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
    final dot = tester.widget<AccountHealthDot>(
      find.byKey(const ValueKey('microsoft-account-health-user@example.com')),
    );
    expect(dot.health, AccountHealth.needsReconnect);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });
  testWidgets('healthy account shows a healthy dot and no reconnect action', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(
            BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
          ),
          googleAccountsProvider.overrideWith(
            () => _MutableGoogleAccounts(const <String>['ok@example.com']),
          ),
          accountHealthProvider.overrideWith(
            (ref) async => const AccountHealthSnapshot(<AccountHealthEntry>[
              AccountHealthEntry(
                provider: CloudProvider.google,
                account: 'ok@example.com',
                health: AccountHealth.healthy,
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    final dot = tester.widget<AccountHealthDot>(
      find.byKey(const ValueKey('google-account-health-ok@example.com')),
    );
    expect(dot.health, AccountHealth.healthy);
    expect(find.text('Reconnect required'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsNothing);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });

  testWidgets('Google account needing reconsent shows a dot and reconnect', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backendAuthProvider.overrideWithValue(
            BackendAuth(client: FakeBackend(), tokenStore: MemoryTokenStore()),
          ),
          googleAccountsProvider.overrideWith(
            () => _MutableGoogleAccounts(const <String>['stale@example.com']),
          ),
          googleReconsentAccountsProvider.overrideWith(
            () => _MutableGoogleReconsent(const <String>['stale@example.com']),
          ),
          accountHealthProvider.overrideWith(
            (ref) async => const AccountHealthSnapshot(<AccountHealthEntry>[
              AccountHealthEntry(
                provider: CloudProvider.google,
                account: 'stale@example.com',
                health: AccountHealth.needsReconnect,
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    expect(find.text('Reconnect required'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Reconnect'), findsOneWidget);
    final dot = tester.widget<AccountHealthDot>(
      find.byKey(const ValueKey('google-account-health-stale@example.com')),
    );
    expect(dot.health, AccountHealth.needsReconnect);

    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });
}
