// Google restore suite: cached token usability, reconnect identity, and the
// silent per-account restore path.
//
// The GoogleSignIn plugin is not available in unit tests. GoogleAuth accepts
// injected platform initialization and silent authorization so restore can be
// exercised without the plugin or any UI.
import 'dart:async';

import 'package:ephemeron/core/config/app_config.dart';
import 'package:ephemeron/core/config/safe_storage.dart';
import 'package:ephemeron/features/auth/data/google_auth.dart';
import 'package:ephemeron/features/auth/domain/account_email.dart';
import 'package:ephemeron/features/auth/domain/google_token_policy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpySaveStorage extends SafeSecureStorage {
  _SpySaveStorage() : super(forceMemory: true);

  String? lastSavedRefreshToken;
  bool saveCalled = false;

  @override
  Future<void> saveGoogleTokensFor({
    required String account,
    required String accessToken,
    String? refreshToken,
    required int expiryMs,
  }) async {
    saveCalled = true;
    lastSavedRefreshToken = refreshToken;
    await super.saveGoogleTokensFor(
      account: account,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiryMs: expiryMs,
    );
  }
}

class _ThrowingClearStorage extends SafeSecureStorage {
  _ThrowingClearStorage() : super(forceMemory: true);

  @override
  Future<void> clearGoogleFor(String account) async {
    throw Exception('clear failed');
  }
}

void main() {
  final now = DateTime.utc(2026, 11, 12, 12);

  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // The mobile token path is the one that used to prompt.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('accepts an unexpired stored access token', () {
    expect(
      isGoogleAccessTokenUsable(
        accessToken: 'token',
        expiryMs: now.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
        now: now,
      ),
      isTrue,
    );
  });

  test('rejects an expired stored access token', () {
    expect(
      isGoogleAccessTokenUsable(
        accessToken: 'token',
        expiryMs: now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
        now: now,
      ),
      isFalse,
    );
  });

  test('rejects a stored access token without expiry', () {
    expect(
      isGoogleAccessTokenUsable(accessToken: 'token', expiryMs: null, now: now),
      isFalse,
    );
  });

  test('rejects an empty access token even when unexpired', () {
    expect(
      isGoogleAccessTokenUsable(
        accessToken: '',
        expiryMs: now.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
        now: now,
      ),
      isFalse,
    );
  });

  test('normalizes and de-duplicates reconnect accounts', () {
    expect(
      normalizeAccountEmails([
        ' User@Example.com ',
        'user@example.com',
        'B@Example.com',
        '',
        '   ',
      ]),
      ['user@example.com', 'b@example.com'],
    );
  });

  test('reconnect accounts cannot be mutated by callers', () {
    final accounts = normalizeAccountEmails(['a@example.com']);
    expect(() => accounts.add('b@example.com'), throwsUnsupportedError);
  });

  test('restore refreshes every account silently without prompting', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
    await storage.saveGoogleUserIdFor(
      account: 'a@example.com',
      userId: 'user-a',
    );
    await storage.saveGoogleUserIdFor(
      account: 'b@example.com',
      userId: 'user-b',
    );
    final requests = <AuthorizationRequestDetails>[];
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async {
        requests.add(request);
        return 'token-${request.email}';
      },
    );

    expect(await auth.restore(), 'a@example.com');
    expect(auth.accounts, ['a@example.com', 'b@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
    expect(requests, hasLength(2));
    expect(requests.every((r) => !r.promptIfUnauthorized), isTrue);
    expect(requests.map((r) => r.email), ['a@example.com', 'b@example.com']);
    expect(requests.map((r) => r.userId), ['user-a', 'user-b']);
    expect(requests.first.scopes, AppConfig.googleScopes);
    expect(
      await storage.googleAccessTokenFor('b@example.com'),
      'token-b@example.com',
    );
  });

  test('restore marks only a definitive platform denial', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async {
        if (isSameAccountEmail(request.email ?? '', 'a@example.com')) {
          return 'token-a';
        }
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.userMismatch,
        );
      },
    );

    await auth.restore();
    expect(auth.accounts, ['a@example.com', 'b@example.com']);
    expect(auth.accountsNeedingReconnect, ['b@example.com']);
  });

  test('transient silent failures never request reconnect', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async {
        if (isSameAccountEmail(request.email ?? '', 'a@example.com')) {
          return null;
        }
        throw TimeoutException('silent authorization timed out');
      },
    );

    expect(await auth.restore(), 'a@example.com');
    expect(auth.accounts, ['a@example.com', 'b@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
    expect(
      await storage.googleAccessTokenFor('a@example.com'),
      isNull,
      reason: 'a missing token is not persisted',
    );
  });

  test('transient plugin errors never request reconnect', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['a@example.com']);
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.providerConfigurationError,
        );
      },
    );

    await auth.restore();
    expect(auth.accounts, ['a@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
  });

  test('transient failure keeps the active account', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
    final expired = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
    await storage.saveGoogleTokensFor(
      account: 'a@example.com',
      accessToken: 'expired-a',
      expiryMs: expired,
    );
    await storage.saveGoogleTokensFor(
      account: 'b@example.com',
      accessToken: 'expired-b',
      expiryMs: expired,
    );
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async =>
          throw TimeoutException('offline at startup'),
    );

    await auth.restore();
    await auth.setActiveAccount('b@example.com');
    await auth.restore();

    expect(auth.accounts, ['a@example.com', 'b@example.com']);
    expect(auth.email, 'b@example.com');
    expect(auth.accountsNeedingReconnect, isEmpty);
  });

  test(
    'expired stored token is refreshed silently and saved per account',
    () async {
      final storage = SafeSecureStorage();
      await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      final expired = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      for (final account in ['a@example.com', 'b@example.com']) {
        await storage.saveGoogleTokensFor(
          account: account,
          accessToken: 'expired-$account',
          expiryMs: expired,
        );
      }
      final requests = <AuthorizationRequestDetails>[];
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        silentAuthorizer: (request) async {
          requests.add(request);
          return 'fresh-${request.email}';
        },
      );

      await auth.restore();

      expect(requests.map((r) => r.email), ['a@example.com', 'b@example.com']);
      expect(auth.accountsNeedingReconnect, isEmpty);
      for (final account in ['a@example.com', 'b@example.com']) {
        expect(await storage.googleAccessTokenFor(account), 'fresh-$account');
        expect(
          await storage.googleExpiryMsFor(account),
          greaterThan(DateTime.now().toUtc().millisecondsSinceEpoch),
        );
      }
    },
  );

  test(
    'unexpired stored tokens are reused without silent authorization',
    () async {
      final storage = SafeSecureStorage();
      await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      final future = DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      for (final account in ['a@example.com', 'b@example.com']) {
        await storage.saveGoogleTokensFor(
          account: account,
          accessToken: 'cached-$account',
          expiryMs: future,
        );
      }
      var silentCalls = 0;
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        silentAuthorizer: (request) async {
          silentCalls++;
          return 'unexpected';
        },
      );

      await auth.restore();

      expect(silentCalls, 0);
      expect(auth.accountsNeedingReconnect, isEmpty);
      expect(
        await auth.accessTokenFor('b@example.com'),
        'cached-b@example.com',
      );
    },
  );

  test(
    'invalidating a rejected token keeps the account and other tokens',
    () async {
      final storage = SafeSecureStorage();
      await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      final future = DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      await storage.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'token-a',
        refreshToken: 'refresh-a',
        expiryMs: future,
      );
      await storage.saveGoogleTokensFor(
        account: 'b@example.com',
        accessToken: 'token-b',
        expiryMs: future,
      );
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        silentAuthorizer: (request) async => 'unused',
      );
      await auth.restore();

      await auth.invalidateAccessTokenFor('a@example.com');

      expect(auth.accounts, ['a@example.com', 'b@example.com']);
      expect(await storage.googleAccessTokenFor('a@example.com'), isNull);
      expect(await storage.googleExpiryMsFor('a@example.com'), isNull);
      expect(await storage.googleRefreshTokenFor('a@example.com'), 'refresh-a');
      expect(await storage.googleAccessTokenFor('b@example.com'), 'token-b');
    },
  );

  test('silent authorization falls back to email without a user id', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleAccounts(['legacy@example.com']);
    final requests = <AuthorizationRequestDetails>[];
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (request) async {
        requests.add(request);
        return 'token';
      },
    );

    await auth.restore();
    expect(requests.single.userId, 'legacy@example.com');
    expect(requests.single.promptIfUnauthorized, isFalse);
  });

  test(
    'google user id is stored beside the account and cleared with it',
    () async {
      final storage = SafeSecureStorage();
      await storage.saveGoogleUserIdFor(
        account: 'a@example.com',
        userId: 'user-a',
      );
      expect(await storage.googleUserIdFor('a@example.com'), 'user-a');
      await storage.clearGoogleFor('a@example.com');
      expect(await storage.googleUserIdFor('a@example.com'), isNull);
    },
  );

  test('empty google user id is never written', () async {
    final storage = SafeSecureStorage();
    await storage.saveGoogleUserIdFor(account: 'a@example.com', userId: '');
    expect(await storage.googleUserIdFor('a@example.com'), isNull);
  });

  test(
    'desktop restore marks credential-less accounts for reconnect',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final storage = SafeSecureStorage(forceMemory: true);
      await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
      );

      await auth.restore();

      // The accounts survive the restart, but with no usable token and no
      // refresh token no background retry can ever succeed. The UI must
      // ask for reconnection instead of listing them as connected.
      expect(auth.accounts, ['a@example.com', 'b@example.com']);
      expect(auth.accountsNeedingReconnect, ['a@example.com', 'b@example.com']);
    },
  );

  test('desktop restore with a stored refresh token stays silent', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final storage = SafeSecureStorage(forceMemory: true);
    await storage.saveGoogleAccounts(['a@example.com']);
    final expired = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
    await storage.saveGoogleTokensFor(
      account: 'a@example.com',
      accessToken: 'expired-a',
      refreshToken: 'refresh-a',
      expiryMs: expired,
    );
    final auth = GoogleAuth(storage: storage, initializePlatform: () async {});

    await auth.restore();

    // A stored refresh token means a later retry may still succeed, so
    // this stays transient even though no token is available right now.
    expect(auth.accounts, ['a@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
  });

  test('desktop restore with a usable token needs no reconnect', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final storage = SafeSecureStorage(forceMemory: true);
    await storage.saveGoogleAccounts(['a@example.com']);
    final future = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 30))
        .millisecondsSinceEpoch;
    await storage.saveGoogleTokensFor(
      account: 'a@example.com',
      accessToken: 'token-a',
      expiryMs: future,
    );
    final auth = GoogleAuth(storage: storage, initializePlatform: () async {});

    await auth.restore();

    expect(auth.accounts, ['a@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
  });

  test('desktop invalid_grant marks reconnect and clears tokens', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final storage = SafeSecureStorage(forceMemory: true);
    await storage.saveGoogleAccounts(['a@example.com']);
    final expired = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
    await storage.saveGoogleTokensFor(
      account: 'a@example.com',
      accessToken: 'expired-a',
      refreshToken: 'refresh-a',
      expiryMs: expired,
    );
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      desktopTokenRefresher: (_) async => const DesktopTokenInvalidGrant(),
    );

    await auth.restore();

    expect(auth.accounts, ['a@example.com']);
    expect(auth.accountsNeedingReconnect, ['a@example.com']);
    expect(await storage.googleRefreshTokenFor('a@example.com'), isNull);
    expect(await storage.googleAccessTokenFor('a@example.com'), isNull);
  });

  test(
    'desktop transient refresh failure keeps refresh token and no reconnect',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final storage = SafeSecureStorage(forceMemory: true);
      await storage.saveGoogleAccounts(['a@example.com']);
      final expired = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      await storage.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'expired-a',
        refreshToken: 'refresh-a',
        expiryMs: expired,
      );
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        desktopTokenRefresher: (_) async => const DesktopTokenUnavailable(),
      );

      await auth.restore();

      expect(auth.accountsNeedingReconnect, isEmpty);
      expect(await storage.googleRefreshTokenFor('a@example.com'), 'refresh-a');
    },
  );

  test('desktop refresh success stores new access token', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final storage = SafeSecureStorage(forceMemory: true);
    await storage.saveGoogleAccounts(['a@example.com']);
    final expired = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
    await storage.saveGoogleTokensFor(
      account: 'a@example.com',
      accessToken: 'expired-a',
      refreshToken: 'refresh-a',
      expiryMs: expired,
    );
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      desktopTokenRefresher: (_) async => const DesktopTokenRefreshSuccess(
        accessToken: 'new-token',
        expiresInSec: 3600,
      ),
    );

    await auth.restore();

    expect(auth.accountsNeedingReconnect, isEmpty);
    expect(await storage.googleAccessTokenFor('a@example.com'), 'new-token');
    expect(await storage.googleRefreshTokenFor('a@example.com'), 'refresh-a');
    expect(
      await storage.googleExpiryMsFor('a@example.com'),
      greaterThan(DateTime.now().toUtc().millisecondsSinceEpoch),
    );
  });

  test('android restore with no credentials does not mark reconnect', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final storage = SafeSecureStorage(forceMemory: true);
    await storage.saveGoogleAccounts(['a@example.com']);
    final auth = GoogleAuth(
      storage: storage,
      initializePlatform: () async {},
      silentAuthorizer: (_) async => null,
    );

    await auth.restore();

    expect(auth.accounts, ['a@example.com']);
    expect(auth.accountsNeedingReconnect, isEmpty);
  });

  test('classifyDesktopRefreshResponse returns success for 200 token', () {
    final result = classifyDesktopRefreshResponse(
      200,
      '{"access_token":"tok","expires_in":1234}',
    );
    expect(result, isA<DesktopTokenRefreshSuccess>());
    final success = result as DesktopTokenRefreshSuccess;
    expect(success.accessToken, 'tok');
    expect(success.expiresInSec, 1234);
  });

  test(
    'classifyDesktopRefreshResponse returns unavailable for 200 missing token',
    () {
      final result = classifyDesktopRefreshResponse(200, '{"expires_in":1234}');
      expect(result, isA<DesktopTokenUnavailable>());
    },
  );

  test(
    'classifyDesktopRefreshResponse returns invalidGrant for 400 invalid_grant',
    () {
      final result = classifyDesktopRefreshResponse(
        400,
        '{"error":"invalid_grant","error_description":"revoked"}',
      );
      expect(result, isA<DesktopTokenInvalidGrant>());
    },
  );

  test(
    'classifyDesktopRefreshResponse returns unavailable for 400 other error',
    () {
      final result = classifyDesktopRefreshResponse(
        400,
        '{"error":"invalid_request"}',
      );
      expect(result, isA<DesktopTokenUnavailable>());
    },
  );

  test('classifyDesktopRefreshResponse returns unavailable for 500', () {
    final result = classifyDesktopRefreshResponse(500, '{"error":"server"}');
    expect(result, isA<DesktopTokenUnavailable>());
  });

  test(
    'classifyDesktopRefreshResponse returns unavailable for malformed body',
    () {
      final result = classifyDesktopRefreshResponse(200, 'not-json');
      expect(result, isA<DesktopTokenUnavailable>());
    },
  );

  test(
    'desktop accessTokenFor invalid_grant marks reconnect without restore',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final storage = SafeSecureStorage(forceMemory: true);
      await storage.saveGoogleAccounts(['a@example.com', 'b@example.com']);
      final expired = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      final future = DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      await storage.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'expired-a',
        refreshToken: 'refresh-a',
        expiryMs: expired,
      );
      await storage.saveGoogleTokensFor(
        account: 'b@example.com',
        accessToken: 'token-b',
        refreshToken: 'refresh-b',
        expiryMs: future,
      );
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        desktopTokenRefresher: (_) async => const DesktopTokenInvalidGrant(),
      );

      final token = await auth.accessTokenFor('a@example.com');

      expect(token, isNull);
      expect(auth.accountsNeedingReconnect, contains('a@example.com'));
      expect(await storage.googleRefreshTokenFor('a@example.com'), isNull);
      expect(await storage.googleAccounts(), contains('a@example.com'));
      expect(await storage.googleAccessTokenFor('b@example.com'), 'token-b');
      expect(await storage.googleRefreshTokenFor('b@example.com'), 'refresh-b');
    },
  );

  test(
    'desktop refresh success passes original refresh token to storage',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final storage = _SpySaveStorage();
      await storage.saveGoogleAccounts(['a@example.com']);
      final expired = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      await storage.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'expired-a',
        refreshToken: 'refresh-a',
        expiryMs: expired,
      );
      storage.saveCalled = false;
      storage.lastSavedRefreshToken = null;
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        desktopTokenRefresher: (_) async => const DesktopTokenRefreshSuccess(
          accessToken: 'new-token',
          expiresInSec: 3600,
        ),
      );

      await auth.restore();

      expect(storage.saveCalled, isTrue);
      expect(storage.lastSavedRefreshToken, 'refresh-a');
    },
  );

  test(
    'desktop invalid_grant still marks reconnect when clear fails',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final storage = _ThrowingClearStorage();
      await storage.saveGoogleAccounts(['a@example.com']);
      final expired = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      await storage.saveGoogleTokensFor(
        account: 'a@example.com',
        accessToken: 'expired-a',
        refreshToken: 'refresh-a',
        expiryMs: expired,
      );
      final auth = GoogleAuth(
        storage: storage,
        initializePlatform: () async {},
        desktopTokenRefresher: (_) async => const DesktopTokenInvalidGrant(),
      );

      final token = await auth.accessTokenFor('a@example.com');

      expect(token, isNull);
      expect(auth.accountsNeedingReconnect, contains('a@example.com'));
    },
  );
}
