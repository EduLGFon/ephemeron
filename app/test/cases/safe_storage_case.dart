// SafeSecureStorage suite: token-store abstraction, Linux session-only
// memory mode, delegation to flutter_secure_storage, unchanged key format.
import 'package:ephemeron/core/config/safe_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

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
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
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

    test('memory mode does not read pre-seeded underlying values', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage()
        ..values['google.accounts'] = 'seeded@example.com'
        ..values['backend.accessToken'] = 'seeded';
      final s = SafeSecureStorage(storage: fake);

      expect(await s.googleAccounts(), isEmpty);
      expect(await s.backendAccessToken, isNull);
      expect(fake.totalCalls, 0);
    });

    test('no plaintext persistence: a fresh instance starts empty', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final fake = FakeFlutterSecureStorage();
      final first = SafeSecureStorage(storage: fake);
      await first.saveGoogleAccounts(['a@example.com']);
      await first.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'AT',
        expiryMs: 1,
      );

      final second = SafeSecureStorage(storage: fake);
      expect(await second.googleAccounts(), isEmpty);
      expect(await second.googleAccessTokenFor('a@example.com'), isNull);
      expect(fake.totalCalls, 0);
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
      expect(fake.readLog, contains('google.accounts'));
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
}
