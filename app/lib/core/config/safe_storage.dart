// Safe wrapper around flutter_secure_storage. All secrets live here.
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Internal token store abstraction.
///
/// SafeSecureStorage talks to this instead of FlutterSecureStorage directly so
/// the backend can be swapped per platform without touching callers.
abstract class _TokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Persists tokens in the platform keyring via flutter_secure_storage.
class _SecureStorageTokenStore implements _TokenStore {
  _SecureStorageTokenStore(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Session-only in-memory token store. Nothing is ever written to disk.
class _MemoryTokenStore implements _TokenStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

class SafeSecureStorage {
  SafeSecureStorage({FlutterSecureStorage? storage, bool? forceMemory})
    : this._(
        memoryOnly:
            forceMemory ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux),
        storage: storage,
      );

  SafeSecureStorage._({required bool memoryOnly, FlutterSecureStorage? storage})
    : _memoryOnly = memoryOnly,
      _store = memoryOnly
          ? _MemoryTokenStore()
          : _SecureStorageTokenStore(storage ?? const FlutterSecureStorage());

  final _TokenStore _store;
  final bool _memoryOnly;

  // On Linux desktop, flutter_secure_storage uses libsecret, which talks to
  // the freedesktop Secret Service (org.freedesktop.secrets) over D-Bus. On
  // headless or minimal Linux systems no Secret Service daemon is running, and
  // libsecret aborts the whole process with LibsecretError instead of failing
  // the call. Since there is no safe way to probe for a working keyring yet,
  // Linux desktop uses a session-only in-memory token store and never touches
  // FlutterSecureStorage. Nothing is persisted anywhere (no plaintext on
  // disk); tokens simply do not survive a restart. Non-Linux platforms
  // delegate to FlutterSecureStorage exactly as before.

  /// Whether writes are persisted to the platform keyring. False when the
  /// session-only in-memory store is in use (Linux desktop or forced).
  bool get isPersistent => !_memoryOnly;

  static const _kAccounts = 'google.accounts';
  String _a(String account, String key) => 'google.$account.$key';

  Future<List<String>> googleAccounts() async {
    final v = await _store.read(_kAccounts);
    if (v == null || v.isEmpty) return const [];
    return v.split(',').where((e) => e.isNotEmpty).toList();
  }

  Future<void> saveGoogleAccounts(List<String> accounts) async {
    await _store.write(_kAccounts, accounts.join(','));
  }

  Future<void> saveGoogleTokensFor({
    required String account,
    required String accessToken,
    String? refreshToken,
    required int expiryMs,
  }) async {
    await _store.write(_a(account, 'accessToken'), accessToken);
    if (refreshToken != null) {
      await _store.write(_a(account, 'refreshToken'), refreshToken);
    }
    await _store.write(_a(account, 'expiryMs'), expiryMs.toString());
  }

  Future<String?> googleAccessTokenFor(String account) =>
      _store.read(_a(account, 'accessToken'));

  Future<String?> googleRefreshTokenFor(String account) =>
      _store.read(_a(account, 'refreshToken'));

  Future<int?> googleExpiryMsFor(String account) async {
    final v = await _store.read(_a(account, 'expiryMs'));
    if (v == null) return null;
    return int.tryParse(v);
  }

  /// Google account user id. This is an account identifier, not a secret, but
  /// it stays beside the tokens and is never logged.
  Future<String?> googleUserIdFor(String account) =>
      _store.read(_a(account, 'userId'));

  Future<void> saveGoogleUserIdFor({
    required String account,
    required String userId,
  }) async {
    if (userId.isEmpty) return;
    await _store.write(_a(account, 'userId'), userId);
  }

  /// Clears only the cached access token and its expiry for [account].
  ///
  /// Used after Google rejects a token (401). The account, refresh token, and
  /// user id stay so a rejected access token can never disconnect an account.
  Future<void> clearGoogleAccessTokenFor(String account) async {
    await _store.delete(_a(account, 'accessToken'));
    await _store.delete(_a(account, 'expiryMs'));
  }

  Future<void> clearGoogleFor(String account) async {
    await _store.delete(_a(account, 'accessToken'));
    await _store.delete(_a(account, 'refreshToken'));
    await _store.delete(_a(account, 'expiryMs'));
    await _store.delete(_a(account, 'userId'));
  }

  // Legacy single-account helpers (delegate to a default account key).
  Future<String?> get googleEmail async {
    final accs = await googleAccounts();
    return accs.isEmpty ? null : accs.first;
  }

  Future<void> saveGoogleEmail(String email) async {
    final accs = await googleAccounts();
    if (!accs.contains(email)) {
      await saveGoogleAccounts([...accs, email]);
    }
  }

  Future<String?> get googleAccessToken async {
    final e = await googleEmail;
    if (e == null) return null;
    return googleAccessTokenFor(e);
  }

  Future<String?> get googleRefreshToken async {
    final e = await googleEmail;
    if (e == null) return null;
    return googleRefreshTokenFor(e);
  }

  Future<int?> get googleExpiryMs async {
    final e = await googleEmail;
    if (e == null) return null;
    return googleExpiryMsFor(e);
  }

  Future<void> saveGoogleTokens({
    required String accessToken,
    String? refreshToken,
    required int expiryMs,
  }) async {
    final e = await googleEmail;
    if (e == null) return;
    await saveGoogleTokensFor(
      account: e,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiryMs: expiryMs,
    );
  }

  // Backend helpers (single account).
  static const _kBackendAccess = 'backend.accessToken';
  static const _kBackendRefresh = 'backend.refreshToken';

  Future<void> saveBackendTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    await _store.write(_kBackendAccess, accessToken);
    if (refreshToken != null) {
      await _store.write(_kBackendRefresh, refreshToken);
    }
  }

  Future<String?> get backendAccessToken => _store.read(_kBackendAccess);
  Future<String?> get backendRefreshToken => _store.read(_kBackendRefresh);
  Future<void> saveBackendRefresh(String token) =>
      _store.write(_kBackendRefresh, token);

  Future<void> clearBackend() async {
    await _store.delete(_kBackendAccess);
    await _store.delete(_kBackendRefresh);
  }

  Future<void> clearGoogle() async {
    final accs = await googleAccounts();
    for (final a in accs) {
      await clearGoogleFor(a);
    }
    await _store.delete(_kAccounts);
  }

  // Microsoft helpers (mirror of Google helpers).
  static const _kMsAccounts = 'microsoft.accounts';
  static const _kMsActive = 'microsoft.activeAccount';
  String _m(String account, String key) => 'microsoft.$account.$key';

  Future<List<String>> microsoftAccounts() async {
    final v = await _store.read(_kMsAccounts);
    if (v == null || v.isEmpty) return const [];
    return v.split(',').where((e) => e.isNotEmpty).toList();
  }

  Future<void> saveMicrosoftAccounts(List<String> accounts) async {
    await _store.write(_kMsAccounts, accounts.join(','));
  }

  Future<String?> microsoftActiveAccount() => _store.read(_kMsActive);

  Future<void> saveMicrosoftActiveAccount(String? email) async {
    if (email == null || email.isEmpty) {
      await _store.delete(_kMsActive);
    } else {
      await _store.write(_kMsActive, email);
    }
  }

  Future<void> saveMicrosoftTokensFor({
    required String account,
    required String accessToken,
    String? refreshToken,
    required int expiryMs,
  }) async {
    await _store.write(_m(account, 'accessToken'), accessToken);
    if (refreshToken != null) {
      await _store.write(_m(account, 'refreshToken'), refreshToken);
    }
    await _store.write(_m(account, 'expiryMs'), expiryMs.toString());
  }

  Future<String?> microsoftAccessTokenFor(String account) =>
      _store.read(_m(account, 'accessToken'));

  Future<String?> microsoftRefreshTokenFor(String account) =>
      _store.read(_m(account, 'refreshToken'));

  Future<int?> microsoftExpiryMsFor(String account) async {
    final v = await _store.read(_m(account, 'expiryMs'));
    if (v == null) return null;
    return int.tryParse(v);
  }

  Future<void> clearMicrosoftFor(String account) async {
    await _store.delete(_m(account, 'accessToken'));
    await _store.delete(_m(account, 'refreshToken'));
    await _store.delete(_m(account, 'expiryMs'));
  }

  Future<void> clearMicrosoft() async {
    final accs = await microsoftAccounts();
    for (final a in accs) {
      await clearMicrosoftFor(a);
    }
    await _store.delete(_kMsAccounts);
    await _store.delete(_kMsActive);
  }
}
