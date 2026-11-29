import 'package:drift/native.dart';
import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/auth/application/auth_providers.dart';
import 'package:ephemeron/features/auth/data/backend_auth.dart';
import 'package:ephemeron/features/auth/presentation/auth_screen.dart';
import 'package:ephemeron/core/ui/app_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

import 'backend_auth_case.dart' show FakeBackend, MemoryTokenStore;

class _FixedGoogleAccounts extends GoogleAccountsNotifier {
  @override
  List<String> build() => const <String>['user@example.com'];
}

void main() {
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
          googleAccountsProvider.overrideWith(_FixedGoogleAccounts.new),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await settle(tester);

    final switcher = find.byKey(
      const ValueKey('google-account-row-user@example.com'),
    );
    expect(switcher, findsOneWidget);
    expect(
      tester.widget<AppAnimatedSwitcher>(switcher).child.key,
      const ValueKey('google-account-user@example.com'),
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
    await settle(tester);

    // Zero-duration switchers settle on the first frame; no animations stay
    // scheduled even though the widget tree still contains the wrappers.
    expect(find.byType(AppAnimatedSwitcher), findsNWidgets(3));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
    await db.close();
    await tester.pumpWidget(Container());
    await tester.pump();
  });
}
