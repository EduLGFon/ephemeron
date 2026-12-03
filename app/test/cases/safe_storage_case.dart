// SafeSecureStorage suite: token-store abstraction, Linux session-only
// memory mode, delegation to flutter_secure_storage, unchanged key format.
import 'dart:async';

import 'package:ephemeron/core/config/safe_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake FlutterSecureStorage recording every call; never touches a platform.
class FakeFlutterSecureStorage extends FlutterSecureStorage {
  FakeFlutterSecureStorage();

  final Map<String, String> values = <String, String>{};
  final List<String> readLog = <String>[];
  final List<({String key, String? value})> writeLog =
      <({String key, String? value})>[];
  final List<String> deleteLog = <String>[];

  int get totalCalls => readLog.length + writeLog.length + deleteLog.length;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readLog.add(key);
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writeLog.add((key: key, value: value));
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deleteLog.add(key);
    values.remove(key);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    SafeSecureStorage.debugResetBackend();
  });

  group('Linux desktop memory-only mode', () {
    test('auto-detected on Linux: zero underlying calls, empty/null reads, '
        'isPersistent false, never persists', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      expect(s.isPersistent, isFalse);

      // Fresh reads return empty/null.
      expect(await s.googleAccounts(), isEmpty);
      expect(await s.googleAccessTokenFor('a@example.com'), isNull);
      expect(await s.googleRefreshTokenFor('a@example.com'), isNull);
      expect(await s.googleExpiryMsFor('a@example.com'), isNull);
      expect(await s.googleUserIdFor('a@example.com'), isNull);
      expect(await s.googleEmail, isNull);
      expect(await s.googleAccessToken, isNull);
      expect(await s.googleRefreshToken, isNull);
      expect(await s.googleExpiryMs, isNull);
      expect(await s.backendAccessToken, isNull);
      expect(await s.backendRefreshToken, isNull);
      expect(await s.microsoftAccounts(), isEmpty);
      expect(await s.microsoftActiveAccount(), isNull);
      expect(await s.microsoftAccessTokenFor('a@example.com'), isNull);
      expect(await s.microsoftRefreshTokenFor('a@example.com'), isNull);
      expect(await s.microsoftExpiryMsFor('a@example.com'), isNull);

      // Writes are accepted but only update session memory.
      await s.saveGoogleAccounts(['a@example.com']);
      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 123,
      );
      await s.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');
      await s.saveBackendTokens(accessToken: 'bA', refreshToken: 'bR');
      await s.saveMicrosoftAccounts(['a@example.com']);
      await s.saveMicrosoftTokensFor(
        account: 'a@example.com',
        accessToken: 'mA',
        refreshToken: 'mR',
        expiryMs: 456,
      );

      // In-session reads see memory only.
      expect(await s.googleAccounts(), ['a@example.com']);
      expect(await s.googleAccessTokenFor('a@example.com'), 'AT');
      expect(await s.backendAccessToken, 'bA');
      expect(await s.microsoftAccounts(), ['a@example.com']);

      // Clears work on memory.
      await s.clearGoogleFor('a@example.com');
      expect(await s.googleAccessTokenFor('a@example.com'), isNull);
      await s.clearBackend();
      expect(await s.backendAccessToken, isNull);
      await s.clearMicrosoft();
      expect(await s.microsoftAccounts(), isEmpty);

      // Zero underlying calls and nothing persisted anywhere.
      expect(fake.totalCalls, 0);
      expect(fake.values, isEmpty);
      expect(fake.writeLog, isEmpty);
      expect(fake.readLog, isEmpty);
      expect(fake.deleteLog, isEmpty);
      expect(s.isPersistent, isFalse);
    });

    test('memory mode reads account-list keys from SharedPreferences but not '
        'underlying secure-storage values', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{
        'google.accounts': 'seeded@example.com',
        'microsoft.accounts': 'ms@example.com',
        'microsoft.activeAccount': 'ms@example.com',
      });
      final fake = FakeFlutterSecureStorage()
        ..values['google.accounts'] = 'stale@example.com'
        ..values['backend.accessToken'] = 'seeded'
        ..values['google.seeded@example.com.accessToken'] = 'seeded-token';
      final s = SafeSecureStorage(storage: fake);

      // Account-list keys are mirrored to SharedPreferences and survive.
      expect(await s.googleAccounts(), ['seeded@example.com']);
      expect(await s.microsoftAccounts(), ['ms@example.com']);
      expect(await s.microsoftActiveAccount(), 'ms@example.com');

      // Secrets and non-account identifiers are never read from disk.
      expect(await s.backendAccessToken, isNull);
      expect(await s.googleAccessTokenFor('seeded@example.com'), isNull);
      expect(fake.totalCalls, 0);
    });

    test('no plaintext token persistence: a fresh instance restores account '
        'lists but not tokens, expiry, or user ids', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage();
      final first = SafeSecureStorage(storage: fake);
      await first.saveGoogleAccounts(['a@example.com']);
      await first.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1,
      );
      await first.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');
      await first.saveMicrosoftAccounts(['a@example.com']);
      await first.saveMicrosoftActiveAccount('a@example.com');
      await first.saveMicrosoftTokensFor(
        account: 'a@example.com',
        accessToken: 'mA',
        refreshToken: 'mR',
        expiryMs: 2,
      );

      final second = SafeSecureStorage(storage: fake);
      // Account identifiers survive restart via SharedPreferences.
      expect(await second.googleAccounts(), ['a@example.com']);
      expect(await second.microsoftAccounts(), ['a@example.com']);
      expect(await second.microsoftActiveAccount(), 'a@example.com');

      // Secrets and user ids never survive restart.
      expect(await second.googleAccessTokenFor('a@example.com'), isNull);
      expect(await second.googleRefreshTokenFor('a@example.com'), isNull);
      expect(await second.googleExpiryMsFor('a@example.com'), isNull);
      expect(await second.googleUserIdFor('a@example.com'), isNull);
      expect(await second.microsoftAccessTokenFor('a@example.com'), isNull);
      expect(await second.microsoftRefreshTokenFor('a@example.com'), isNull);
      expect(await second.microsoftExpiryMsFor('a@example.com'), isNull);
      expect(fake.totalCalls, 0);
    });

    test('account list survives a fresh instance when SharedPreferences holds '
        'account keys (Linux memory-only)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{
        'google.accounts': 'a@example.com,b@example.com',
        'microsoft.accounts': 'ms@example.com',
        'microsoft.activeAccount': 'ms@example.com',
      });
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      expect(s.isPersistent, isFalse);
      expect(await s.googleAccounts(), ['a@example.com', 'b@example.com']);
      expect(await s.microsoftAccounts(), ['ms@example.com']);
      expect(await s.microsoftActiveAccount(), 'ms@example.com');
      expect(fake.totalCalls, 0);
      expect(fake.values, isEmpty);
    });

    test('tokens, expiry, and user ids do not survive a fresh instance in '
        'Linux memory-only mode', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage();
      final first = SafeSecureStorage(storage: fake);
      await first.saveGoogleAccounts(['a@example.com']);
      await first.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 123,
      );
      await first.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');

      // Simulate restart: new SafeSecureStorage instance, same process
      // SharedPreferences mock retains values written by account-list mirror.
      final second = SafeSecureStorage(storage: fake);
      expect(await second.googleAccounts(), ['a@example.com']);
      expect(await second.googleAccessTokenFor('a@example.com'), isNull);
      expect(await second.googleRefreshTokenFor('a@example.com'), isNull);
      expect(await second.googleExpiryMsFor('a@example.com'), isNull);
      expect(await second.googleUserIdFor('a@example.com'), isNull);
      // No token material in FlutterSecureStorage or SharedPreferences.
      expect(fake.values, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('google.a@example.com.accessToken'), isNull);
      expect(prefs.getString('google.a@example.com.refreshToken'), isNull);
      expect(prefs.getString('google.a@example.com.expiryMs'), isNull);
      expect(prefs.getString('google.a@example.com.userId'), isNull);
    });
  });

  group('forceMemory', () {
    test('forceMemory true forces memory mode on any platform', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake, forceMemory: true);

      expect(s.isPersistent, isFalse);
      await s.saveGoogleAccounts(['a@example.com']);
      expect(await s.googleAccounts(), ['a@example.com']);
      expect(fake.totalCalls, 0);
      expect(fake.values, isEmpty);
    });

    test('forceMemory false forces delegation even on Linux', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake, forceMemory: false);

      expect(s.isPersistent, isTrue);
      await s.saveGoogleAccounts(['a@example.com']);
      expect(fake.writeLog, isNotEmpty);
      expect(fake.values['google.accounts'], 'a@example.com');
      expect(await s.googleAccounts(), ['a@example.com']);
    });
  });

  group('normal delegation mode', () {
    test('non-Linux platform delegates and round-trips', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      expect(s.isPersistent, isTrue);

      await s.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      expect(await s.googleAccounts(), ['a@example.com', 'b@example.com']);

      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1234567890,
      );
      expect(await s.googleAccessTokenFor('a@example.com'), 'AT');
      expect(await s.googleRefreshTokenFor('a@example.com'), 'RT');
      expect(await s.googleExpiryMsFor('a@example.com'), 1234567890);

      await s.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');
      expect(await s.googleUserIdFor('a@example.com'), 'u1');

      await s.saveBackendTokens(accessToken: 'bA', refreshToken: 'bR');
      expect(await s.backendAccessToken, 'bA');
      expect(await s.backendRefreshToken, 'bR');
      await s.saveBackendRefresh('bR2');
      expect(await s.backendRefreshToken, 'bR2');
      await s.clearBackend();
      expect(await s.backendAccessToken, isNull);
      expect(await s.backendRefreshToken, isNull);

      await s.saveMicrosoftAccounts(['a@example.com']);
      expect(await s.microsoftAccounts(), ['a@example.com']);
      await s.saveMicrosoftActiveAccount('a@example.com');
      expect(await s.microsoftActiveAccount(), 'a@example.com');
      await s.saveMicrosoftTokensFor(
        account: 'a@example.com',
        accessToken: 'mA',
        refreshToken: 'mR',
        expiryMs: 42,
      );
      expect(await s.microsoftAccessTokenFor('a@example.com'), 'mA');
      expect(await s.microsoftRefreshTokenFor('a@example.com'), 'mR');
      expect(await s.microsoftExpiryMsFor('a@example.com'), 42);

      expect(fake.totalCalls, greaterThan(0));
    });

    test('clearGoogleAccessTokenFor keeps account and refresh token', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);
      await s.saveGoogleAccounts(['a@example.com']);
      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1,
      );
      await s.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');

      await s.clearGoogleAccessTokenFor('a@example.com');

      expect(await s.googleAccessTokenFor('a@example.com'), isNull);
      expect(await s.googleExpiryMsFor('a@example.com'), isNull);
      expect(await s.googleRefreshTokenFor('a@example.com'), 'RT');
      expect(await s.googleUserIdFor('a@example.com'), 'u1');
      expect(await s.googleAccounts(), ['a@example.com']);
    });

    test('clearGoogle removes accounts and per-account keys', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);
      await s.saveGoogleAccounts(['a@example.com']);
      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1,
      );
      await s.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');

      await s.clearGoogle();

      expect(await s.googleAccounts(), isEmpty);
      expect(fake.values, isEmpty);
    });

    test('Linux secure-storage path persists via FlutterSecureStorage and '
        'mirrors only the account list to SharedPreferences', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SafeSecureStorage.resolveBackend(
        probe: _StubProbe(LinuxSecretBackend.keyring),
      );
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      expect(s.isPersistent, isTrue);
      await s.saveGoogleAccounts(['a@example.com']);
      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1,
      );
      await s.saveGoogleUserIdFor(account: 'a@example.com', userId: 'u1');

      // All values go through FlutterSecureStorage.
      expect(fake.values['google.accounts'], 'a@example.com');
      expect(fake.values['google.a@example.com.accessToken'], 'AT');
      expect(fake.totalCalls, greaterThan(0));

      // Only the account list is mirrored to SharedPreferences on Linux.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('google.accounts'), 'a@example.com');
      expect(prefs.getString('google.a@example.com.accessToken'), isNull);
      expect(prefs.getString('google.a@example.com.refreshToken'), isNull);
      expect(prefs.getString('google.a@example.com.userId'), isNull);

      // Fresh instance reads from secure storage (fake), not SharedPreferences.
      final second = SafeSecureStorage(storage: fake);
      expect(await second.googleAccounts(), ['a@example.com']);
      expect(await second.googleAccessTokenFor('a@example.com'), 'AT');
      expect(await second.googleRefreshTokenFor('a@example.com'), 'RT');
      expect(await second.googleUserIdFor('a@example.com'), 'u1');
    });
  });

  group('key format unchanged', () {
    test('googleAccounts uses key google.accounts, comma-joined, '
        'empty entries filtered', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      await s.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      expect(fake.values['google.accounts'], 'a@example.com,b@example.com');
      expect(fake.writeLog.last.key, 'google.accounts');

      fake.readLog.clear();
      expect(await s.googleAccounts(), ['a@example.com', 'b@example.com']);
      expect(fake.readLog, contains('google.accounts'));

      fake.values['google.accounts'] = 'a@example.com,,b@example.com,';
      expect(await s.googleAccounts(), ['a@example.com', 'b@example.com']);
    });

    test('per-account Google keys are google.<account>.<field>', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);
      const acc = 'a@example.com';

      await s.saveGoogleTokensFor(
        account: acc,
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 99,
      );
      await s.saveGoogleUserIdFor(account: acc, userId: 'u1');

      expect(fake.values['google.$acc.accessToken'], 'AT');
      expect(fake.values['google.$acc.refreshToken'], 'RT');
      expect(fake.values['google.$acc.expiryMs'], '99');
      expect(fake.values['google.$acc.userId'], 'u1');

      fake.readLog.clear();
      await s.googleAccessTokenFor(acc);
      await s.googleRefreshTokenFor(acc);
      await s.googleExpiryMsFor(acc);
      await s.googleUserIdFor(acc);
      expect(fake.readLog, contains('google.$acc.accessToken'));
      expect(fake.readLog, contains('google.$acc.refreshToken'));
      expect(fake.readLog, contains('google.$acc.expiryMs'));
      expect(fake.readLog, contains('google.$acc.userId'));
    });

    test(
      'backend keys are backend.accessToken / backend.refreshToken',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final fake = FakeFlutterSecureStorage();
        final s = SafeSecureStorage(storage: fake);

        await s.saveBackendTokens(accessToken: 'bA', refreshToken: 'bR');
        expect(fake.values['backend.accessToken'], 'bA');
        expect(fake.values['backend.refreshToken'], 'bR');
      },
    );

    test('Microsoft keys mirror Google under microsoft.*', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);
      const acc = 'a@example.com';

      await s.saveMicrosoftAccounts(['a@example.com']);
      await s.saveMicrosoftActiveAccount(acc);
      await s.saveMicrosoftTokensFor(
        account: acc,
        accessToken: 'mA',
        refreshToken: 'mR',
        expiryMs: 7,
      );

      expect(fake.values['microsoft.accounts'], 'a@example.com');
      expect(fake.values['microsoft.activeAccount'], acc);
      expect(fake.values['microsoft.$acc.accessToken'], 'mA');
      expect(fake.values['microsoft.$acc.refreshToken'], 'mR');
      expect(fake.values['microsoft.$acc.expiryMs'], '7');
    });

    test('refreshToken is only written when non-null', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final fake = FakeFlutterSecureStorage();
      final s = SafeSecureStorage(storage: fake);

      await s.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        expiryMs: 1,
      );
      expect(
        fake.values.containsKey('google.a@example.com.refreshToken'),
        isFalse,
      );
      expect(await s.googleRefreshTokenFor('a@example.com'), isNull);
    });
  });

  group('Linux backend resolution', () {
    test('unresolved backend stays memory-only', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      expect(SafeSecureStorage().isPersistent, isFalse);
    });

    test(
      'keyring probe result switches new instances to persistent storage',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        await SafeSecureStorage.resolveBackend(
          probe: _StubProbe(LinuxSecretBackend.keyring),
        );
        expect(SafeSecureStorage().isPersistent, isTrue);
      },
    );

    test('memory probe result keeps memory-only storage', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await SafeSecureStorage.resolveBackend(
        probe: _StubProbe(LinuxSecretBackend.memory),
      );
      expect(SafeSecureStorage().isPersistent, isFalse);
    });

    test('probe failure falls back to memory without throwing', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await SafeSecureStorage.resolveBackend(probe: _ThrowingProbe());
      expect(SafeSecureStorage().isPersistent, isFalse);
    });

    test('the first resolution wins; later calls are ignored', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await SafeSecureStorage.resolveBackend(
        probe: _StubProbe(LinuxSecretBackend.keyring),
      );
      await SafeSecureStorage.resolveBackend(
        probe: _StubProbe(LinuxSecretBackend.memory),
      );
      expect(SafeSecureStorage().isPersistent, isTrue);
    });
  });

  group('Linux secret backend probe decision table', () {
    test('native + no service => memory, round-trip not called', () async {
      final calls = <String>[];
      final probe = _DecisionProbe(
        sandboxed: false,
        service: false,
        roundTrip: true,
        calls: calls,
      );
      expect(await probe.selectBackend(), LinuxSecretBackend.memory);
      expect(calls, ['service']);
      expect(calls.contains('roundtrip'), isFalse);
    });

    test('native + service + round-trip true => keyring', () async {
      final calls = <String>[];
      final probe = _DecisionProbe(
        sandboxed: false,
        service: true,
        roundTrip: true,
        calls: calls,
      );
      expect(await probe.selectBackend(), LinuxSecretBackend.keyring);
      expect(calls, ['service', 'roundtrip']);
    });

    test('native + service + round-trip false => memory', () async {
      final probe = _DecisionProbe(
        sandboxed: false,
        service: true,
        roundTrip: false,
        calls: <String>[],
      );
      expect(await probe.selectBackend(), LinuxSecretBackend.memory);
    });

    test('native + round-trip throws => memory', () async {
      final probe = _DecisionProbe(
        sandboxed: false,
        service: true,
        roundTrip: false,
        throwsOnRoundTrip: true,
        calls: <String>[],
      );
      expect(await probe.selectBackend(), LinuxSecretBackend.memory);
    });

    test(
      'sandboxed + service not called + round-trip true => keyring',
      () async {
        final calls = <String>[];
        final probe = _DecisionProbe(
          sandboxed: true,
          service: false,
          roundTrip: true,
          calls: calls,
        );
        expect(await probe.selectBackend(), LinuxSecretBackend.keyring);
        expect(calls, ['roundtrip']);
        expect(calls.contains('service'), isFalse);
      },
    );

    test('sandboxed + round-trip false => memory', () async {
      final probe = _DecisionProbe(
        sandboxed: true,
        service: false,
        roundTrip: false,
        calls: <String>[],
      );
      expect(await probe.selectBackend(), LinuxSecretBackend.memory);
    });
  });

  group('resolveBackend concurrency', () {
    test('second caller awaits the same future', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final completer = Completer<LinuxSecretBackend>();
      final firstProbe = _CompleterProbe(completer);
      final secondProbe = _StubProbe(LinuxSecretBackend.memory);

      var secondCompleted = false;
      final f1 = SafeSecureStorage.resolveBackend(probe: firstProbe);
      final f2 = SafeSecureStorage.resolveBackend(probe: secondProbe);
      f2.then((_) => secondCompleted = true);

      await Future<void>.microtask(() {});
      expect(secondCompleted, isFalse);

      completer.complete(LinuxSecretBackend.keyring);
      await f1;
      await f2;

      expect(SafeSecureStorage().isPersistent, isTrue);
    });
  });

  group('resolveBackend non-Linux', () {
    test('does not call probe and uses secure store', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final probe = _CountingProbe();
      await SafeSecureStorage.resolveBackend(probe: probe);
      expect(probe.calls, 0);

      final fake = FakeFlutterSecureStorage();
      expect(SafeSecureStorage(storage: fake).isPersistent, isTrue);
    });
  });

  group('account list mirror both ways', () {
    test('keyring-mode write readable by forceMemory instance', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fake = FakeFlutterSecureStorage();
      final keyring = SafeSecureStorage(storage: fake, forceMemory: false);
      await keyring.saveGoogleAccounts(['a@example.com']);
      await keyring.saveMicrosoftAccounts(['b@example.com']);
      await keyring.saveMicrosoftActiveAccount('b@example.com');
      await keyring.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        refreshToken: 'RT',
        expiryMs: 1,
      );

      final memory = SafeSecureStorage(
        storage: FakeFlutterSecureStorage(),
        forceMemory: true,
      );
      expect(await memory.googleAccounts(), ['a@example.com']);
      expect(await memory.microsoftAccounts(), ['b@example.com']);
      expect(await memory.microsoftActiveAccount(), 'b@example.com');
      expect(await memory.googleAccessTokenFor('a@example.com'), isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('google.accounts'), 'a@example.com');
      expect(prefs.getString('microsoft.accounts'), 'b@example.com');
      expect(prefs.getString('microsoft.activeAccount'), 'b@example.com');
      expect(prefs.getString('google.a@example.com.accessToken'), isNull);
      expect(prefs.getString('google.a@example.com.refreshToken'), isNull);
    });

    test('backfills SharedPreferences from inner store on read', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fake = FakeFlutterSecureStorage()
        ..values['google.accounts'] = 'inner@example.com'
        ..values['microsoft.accounts'] = 'ms@example.com'
        ..values['microsoft.activeAccount'] = 'ms@example.com';
      final s = SafeSecureStorage(storage: fake, forceMemory: false);

      expect(await s.googleAccounts(), ['inner@example.com']);
      expect(await s.microsoftAccounts(), ['ms@example.com']);
      expect(await s.microsoftActiveAccount(), 'ms@example.com');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('google.accounts'), 'inner@example.com');
      expect(prefs.getString('microsoft.accounts'), 'ms@example.com');
      expect(prefs.getString('microsoft.activeAccount'), 'ms@example.com');

      for (final key in <String>[
        'google.inner@example.com.accessToken',
        'google.inner@example.com.refreshToken',
        'google.inner@example.com.expiryMs',
        'google.inner@example.com.userId',
        'microsoft.ms@example.com.accessToken',
        'microsoft.ms@example.com.refreshToken',
        'microsoft.ms@example.com.expiryMs',
      ]) {
        expect(prefs.getString(key), isNull);
      }
    });

    test('memory-mode write readable by keyring instance', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final memory = SafeSecureStorage(forceMemory: true);
      await memory.saveGoogleAccounts(['m@example.com']);
      await memory.saveMicrosoftAccounts(['n@example.com']);
      await memory.saveMicrosoftActiveAccount('n@example.com');

      final fake = FakeFlutterSecureStorage();
      final keyring = SafeSecureStorage(storage: fake, forceMemory: false);
      expect(await keyring.googleAccounts(), ['m@example.com']);
      expect(await keyring.microsoftAccounts(), ['n@example.com']);
      expect(await keyring.microsoftActiveAccount(), 'n@example.com');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('google.accounts'), 'm@example.com');
      expect(prefs.getString('google.m@example.com.accessToken'), isNull);
    });
  });

  group('sandbox detection (FLATPAK_ID is ignored)', () {
    test('flatpak-info present => sandboxed', () {
      expect(
        LinuxSecretBackendProbe.isSandboxedFrom(
          hasFlatpakInfo: true,
          snapName: null,
        ),
        isTrue,
      );
    });

    test('snap name non-empty => sandboxed', () {
      expect(
        LinuxSecretBackendProbe.isSandboxedFrom(
          hasFlatpakInfo: false,
          snapName: 'ephemeron',
        ),
        isTrue,
      );
    });

    test('no flatpak-info and empty snap name => not sandboxed', () {
      expect(
        LinuxSecretBackendProbe.isSandboxedFrom(
          hasFlatpakInfo: false,
          snapName: '',
        ),
        isFalse,
      );
    });

    test('no flatpak-info and null snap name => not sandboxed', () {
      expect(
        LinuxSecretBackendProbe.isSandboxedFrom(
          hasFlatpakInfo: false,
          snapName: null,
        ),
        isFalse,
      );
    });

    test('FLATPAK_ID is ignored: helper takes no FLATPAK_ID input', () {
      // The helper signature has no FLATPAK_ID parameter, so a set
      // FLATPAK_ID cannot influence the result.
      expect(
        LinuxSecretBackendProbe.isSandboxedFrom(
          hasFlatpakInfo: false,
          snapName: null,
        ),
        isFalse,
      );
    });
  });

  group('account-list prefs-delete mirror', () {
    test(
      'clearGoogle/clearMicrosoft remove prefs keys and leave no token keys',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await SafeSecureStorage.resolveBackend(
          probe: _StubProbe(LinuxSecretBackend.keyring),
        );
        final fake = FakeFlutterSecureStorage();
        final s = SafeSecureStorage(storage: fake);

        await s.saveGoogleAccounts(['a@example.com']);
        await s.saveMicrosoftAccounts(['ms@example.com']);
        await s.saveMicrosoftActiveAccount('ms@example.com');

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('google.accounts'), 'a@example.com');
        expect(prefs.getString('microsoft.accounts'), 'ms@example.com');
        expect(prefs.getString('microsoft.activeAccount'), 'ms@example.com');

        await s.clearGoogle();
        await s.clearMicrosoft();

        expect(prefs.containsKey('google.accounts'), isFalse);
        expect(prefs.containsKey('microsoft.accounts'), isFalse);
        expect(prefs.containsKey('microsoft.activeAccount'), isFalse);

        for (final suffix in <String>[
          'accessToken',
          'refreshToken',
          'expiryMs',
          'userId',
        ]) {
          expect(prefs.getString('google.a@example.com.$suffix'), isNull);
          expect(prefs.getString('microsoft.ms@example.com.$suffix'), isNull);
        }
        expect(fake.values, isEmpty);
      },
    );
  });

  group('round-trip cleanup', () {
    test('mismatched read returns false and deletes probe key', () async {
      final fake = _MismatchedReadStorage();
      final probe = LinuxSecretBackendProbe(storage: fake);
      final result = await probe.keyringRoundTrip();
      expect(result, isFalse);
      expect(fake.deleteLog, contains('ephemeron.backend.probe'));
    });

    test('successful write/read/delete returns true', () async {
      final fake = FakeFlutterSecureStorage();
      final probe = LinuxSecretBackendProbe(storage: fake);
      final result = await probe.keyringRoundTrip();
      expect(result, isTrue);
      expect(fake.deleteLog, contains('ephemeron.backend.probe'));
      expect(fake.values.containsKey('ephemeron.backend.probe'), isFalse);
    });

    test('throwing read returns false', () async {
      final fake = _ThrowingReadStorage();
      final probe = LinuxSecretBackendProbe(storage: fake);
      final result = await probe.keyringRoundTrip();
      expect(result, isFalse);
      expect(fake.deleteLog, contains('ephemeron.backend.probe'));
    });
  });
}

class _StubProbe extends LinuxSecretBackendProbe {
  _StubProbe(this._result);

  final LinuxSecretBackend _result;

  @override
  Future<LinuxSecretBackend> selectBackend() async => _result;
}

class _ThrowingProbe extends LinuxSecretBackendProbe {
  @override
  Future<LinuxSecretBackend> selectBackend() async {
    throw StateError('probe failed');
  }
}

class _DecisionProbe extends LinuxSecretBackendProbe {
  _DecisionProbe({
    required this.sandboxed,
    required this.service,
    required this.roundTrip,
    required this.calls,
    this.throwsOnRoundTrip = false,
  });

  final bool sandboxed;
  final bool service;
  final bool roundTrip;
  final bool throwsOnRoundTrip;
  final List<String> calls;

  @override
  bool get isSandboxed => sandboxed;

  @override
  Future<bool> secretServiceAvailable({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    calls.add('service');
    return service;
  }

  @override
  Future<bool> keyringRoundTrip({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    calls.add('roundtrip');
    if (throwsOnRoundTrip) throw StateError('boom');
    return roundTrip;
  }
}

class _CompleterProbe extends LinuxSecretBackendProbe {
  _CompleterProbe(this.completer);

  final Completer<LinuxSecretBackend> completer;

  @override
  Future<LinuxSecretBackend> selectBackend() => completer.future;
}

class _CountingProbe extends LinuxSecretBackendProbe {
  int calls = 0;

  @override
  Future<LinuxSecretBackend> selectBackend() async {
    calls++;
    return LinuxSecretBackend.memory;
  }
}

class _MismatchedReadStorage extends FakeFlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readLog.add(key);
    return '0';
  }
}

class _ThrowingReadStorage extends FakeFlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw StateError('read boom');
  }
}
