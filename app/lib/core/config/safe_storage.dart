// Safe wrapper around flutter_secure_storage. All secrets live here.
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Linux secret backend selected at startup by [SafeSecureStorage.resolveBackend].
///
/// - [keyring]: a Secret Service daemon (or the sandbox portal file backend
///   used by libsecret 0.21 inside snaps and Flatpak) answered, and a guarded
///   keyring round-trip succeeded. Tokens persist across restarts.
/// - [memory]: no usable secret store. Tokens stay in memory only (plus the
///   SharedPreferences account-list mirror); the auth layer asks the user to
///   reconnect after a restart.
enum LinuxSecretBackend { memory, keyring }

/// Decides which Linux secret backend to use. Separated for testability:
/// unit tests inject fakes instead of touching D-Bus, the sandbox, or the
/// real keyring.
class LinuxSecretBackendProbe {
  const LinuxSecretBackendProbe({this.storage});

  /// Optional plugin instance used by [keyringRoundTrip]. Tests inject a fake
  /// here; production uses a fresh [FlutterSecureStorage].
  @visibleForTesting
  final FlutterSecureStorage? storage;

  /// True inside a snap or Flatpak sandbox. Native Linux uses the Secret
  /// Service; snaps and Flatpak use libsecret 0.21's portal file backend
  /// (a per-app master secret plus an encrypted file in the sandbox data dir),
  /// not the host keyring. Detected via `/.flatpak-info` (Flatpak) or a
  /// non-empty `SNAP_NAME` (snap). `FLATPAK_ID` is intentionally not used.
  @visibleForTesting
  static bool isSandboxedFrom({
    required bool hasFlatpakInfo,
    required String? snapName,
  }) => hasFlatpakInfo || (snapName?.isNotEmpty ?? false);

  bool get isSandboxed => LinuxSecretBackendProbe.isSandboxedFrom(
    hasFlatpakInfo: File('/.flatpak-info').existsSync(),
    snapName: Platform.environment['SNAP_NAME'],
  );

  /// True when a Secret Service daemon owns its bus name. Pure D-Bus, never
  /// touches libsecret. Uses `noAutoStart: true` so a missing daemon is not
  /// auto-started, and bounds `client.close()` so startup cannot hang.
  Future<bool> secretServiceAvailable({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final client = DBusClient.session();
      try {
        final object = DBusRemoteObject(
          client,
          name: 'org.freedesktop.DBus',
          path: DBusObjectPath('/org/freedesktop/DBus'),
        );
        final reply = await object
            .callMethod('org.freedesktop.DBus', 'NameHasOwner', <DBusValue>[
              const DBusString('org.freedesktop.secrets'),
            ], noAutoStart: true)
            .timeout(timeout);
        final values = reply.returnValues;
        final owned = values.isEmpty ? null : values.first;
        return owned is DBusBoolean && owned.value;
      } finally {
        try {
          await client.close().timeout(const Duration(milliseconds: 500));
        } catch (_) {
          // Swallow close errors/timeouts so startup cannot hang on close.
        }
      }
    } catch (_) {
      return false;
    }
  }

  /// Guarded keyring round-trip through the real plugin. Inside sandboxes
  /// libsecret uses the portal file backend; on native Linux the service must
  /// already be present. Any failure (locked collection, missing helper,
  /// timeout) falls back to memory rather than crashing startup. The probe
  /// key is always deleted in a `finally`, even if the read throws.
  Future<bool> keyringRoundTrip({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final probe = storage ?? const FlutterSecureStorage();
    const key = 'ephemeron.backend.probe';
    String? read;
    try {
      await probe.write(key: key, value: '1').timeout(timeout);
      read = await probe.read(key: key).timeout(timeout);
    } catch (_) {
      // Any failure leaves read != '1'; cleanup still runs.
    } finally {
      try {
        await probe.delete(key: key).timeout(timeout);
      } catch (_) {
        // A leftover probe key is namespaced and harmless.
      }
    }
    return read == '1';
  }

  /// Picks the backend. Native Linux requires the Secret Service first;
  /// sandboxes (snap/Flatpak) skip that check and rely solely on the guarded
  /// round-trip. Any failure/timeout resolves to memory.
  Future<LinuxSecretBackend> selectBackend() async {
    try {
      if (!isSandboxed && !await secretServiceAvailable()) {
        return LinuxSecretBackend.memory;
      }
      return await keyringRoundTrip()
          ? LinuxSecretBackend.keyring
          : LinuxSecretBackend.memory;
    } catch (_) {
      return LinuxSecretBackend.memory;
    }
  }
}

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

/// Pure in-memory token store. Access/refresh tokens, expiry and user ids are
/// never written to disk. Account-list keys are handled by the mirror wrapper
/// on Linux; this store itself touches no SharedPreferences.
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

/// Mirrors the account-list keys (`google.accounts`, `microsoft.accounts`,
/// `microsoft.activeAccount`) to SharedPreferences on Linux in both keyring
/// and memory modes. Wraps the selected token store. Reads prefer the prefs
/// copy and backfill it from the inner store when missing; writes and deletes
/// update both. SharedPreferences failures are swallowed (type only, never an
/// identifier or token).
class _AccountListMirrorStore implements _TokenStore {
  _AccountListMirrorStore(this._inner);

  final _TokenStore _inner;

  static const Set<String> _accountListKeys = <String>{
    'google.accounts',
    'microsoft.accounts',
    'microsoft.activeAccount',
  };

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint(
        'SafeSecureStorage: SharedPreferences unavailable (${e.runtimeType})',
      );
      return null;
    }
  }

  @override
  Future<String?> read(String key) async {
    if (!_accountListKeys.contains(key)) {
      return _inner.read(key);
    }
    final prefs = await _prefs();
    if (prefs != null && prefs.containsKey(key)) {
      return prefs.getString(key);
    }
    final inner = await _inner.read(key);
    if (inner != null && prefs != null) {
      try {
        await prefs.setString(key, inner);
      } catch (e) {
        debugPrint(
          'SafeSecureStorage: SharedPreferences write failed (${e.runtimeType})',
        );
      }
    }
    return inner;
  }

  @override
  Future<void> write(String key, String value) async {
    await _inner.write(key, value);
    if (_accountListKeys.contains(key)) {
      final prefs = await _prefs();
      try {
        await prefs?.setString(key, value);
      } catch (e) {
        debugPrint(
          'SafeSecureStorage: SharedPreferences write failed (${e.runtimeType})',
        );
      }
    }
  }

  @override
  Future<void> delete(String key) async {
    await _inner.delete(key);
    if (_accountListKeys.contains(key)) {
      final prefs = await _prefs();
      try {
        await prefs?.remove(key);
      } catch (e) {
        debugPrint(
          'SafeSecureStorage: SharedPreferences delete failed (${e.runtimeType})',
        );
      }
    }
  }
}

class SafeSecureStorage {
  /// Backend chosen by [resolveBackend]. Defaults to memory (today's Linux
  /// behavior) until resolution runs; tests reset it with [debugResetBackend].
  static LinuxSecretBackend _linuxBackend = LinuxSecretBackend.memory;
  static Future<void>? _resolution;

  /// Probes the platform once and remembers the Linux secret backend.
  /// Safe to call repeatedly and from any isolate entry point; the first
  /// call wins. Call before the first auth restore: `main()` and the
  /// background sync dispatcher both do this. Never throws.
  static Future<void> resolveBackend({LinuxSecretBackendProbe? probe}) =>
      _resolution ??= _resolve(probe);

  static Future<void> _resolve(LinuxSecretBackendProbe? probe) async {
    await _clearLegacyBackendOnce();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return;
    try {
      _linuxBackend = await (probe ?? const LinuxSecretBackendProbe())
          .selectBackend()
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      _linuxBackend = LinuxSecretBackend.memory;
    }
  }

  @visibleForTesting
  static void debugResetBackend() {
    assert(() {
      _resolution = null;
      _linuxBackend = LinuxSecretBackend.memory;
      _legacyBackendCleaned = false;
      return true;
    }());
  }

  SafeSecureStorage({FlutterSecureStorage? storage, bool? forceMemory})
    : this._(
        memoryOnly:
            forceMemory ??
            (!kIsWeb &&
                defaultTargetPlatform == TargetPlatform.linux &&
                _linuxBackend == LinuxSecretBackend.memory),
        storage: storage,
      );

  SafeSecureStorage._({required bool memoryOnly, FlutterSecureStorage? storage})
    : _memoryOnly = memoryOnly,
      _store = _wrapStore(memoryOnly, storage);

  static _TokenStore _wrapStore(
    bool memoryOnly,
    FlutterSecureStorage? storage,
  ) {
    final inner = memoryOnly
        ? _MemoryTokenStore()
        : _SecureStorageTokenStore(storage ?? const FlutterSecureStorage());
    final isLinux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    if (isLinux) {
      return _AccountListMirrorStore(inner);
    }
    return inner;
  }

  final _TokenStore _store;
  final bool _memoryOnly;

  // On Linux desktop, flutter_secure_storage uses libsecret, which talks to
  // the freedesktop Secret Service (org.freedesktop.secrets) over D-Bus. On
  // headless or minimal Linux systems no Secret Service daemon is running.
  // flutter_secure_storage_linux >= 3.0.1 returns a catchable PlatformException
  // instead of aborting the process, so [resolveBackend] probes safely first:
  // a pure D-Bus `NameHasOwner` check (never libsecret itself) plus, inside
  // snaps/Flatpak where the secrets bus name is filtered but libsecret uses the
  // portal file backend transparently, a guarded keyring round-trip. With a
  // working store Linux behaves exactly like other platforms and tokens persist.
  // Without one it falls back to an in-memory token store: access/refresh
  // tokens, expiry and user ids stay in memory only and never touch disk, while
  // account identifiers (google.accounts, microsoft.accounts,
  // microsoft.activeAccount) are mirrored to SharedPreferences so the account
  // list survives a restart; no token or user id is ever persisted. On Linux
  // the account list is mirrored in both keyring and memory modes. Non-Linux
  // platforms delegate to FlutterSecureStorage exactly as before.
  // Account emails may live in SharedPreferences on Linux; tokens, refresh
  // tokens, expiry and user ids never do.

  /// Whether writes are persisted to the platform keyring. False when the
  /// in-memory store is in use (Linux desktop or forced). Account
  /// identifiers may still be mirrored to SharedPreferences in that mode.
  bool get isPersistent => !_memoryOnly;

  /// Legacy keys from the erased custom backend (single-account tokens).
  /// The backend helpers were deleted with the erasure, but stored values
  /// survive in the platform keyring until removed.
  static const _legacyBackendAccess = 'backend.accessToken';
  static const _legacyBackendRefresh = 'backend.refreshToken';

  static bool _legacyBackendCleaned = false;

  /// Test seam for the one-time legacy cleanup: tests point it at a fake
  /// store so the resolveBackend wiring is observable without touching the
  /// real keyring. Production leaves it null.
  @visibleForTesting
  static FlutterSecureStorage? debugLegacyCleanupStorage;

  /// One-time migration deleting credentials left by the erased custom
  /// backend. Deletes through this instance's store; callers pass a
  /// keyring-backed instance so stale values are removed where they live.
  /// Never throws: a stale credential must not fail startup or a test.
  Future<void> clearLegacyBackendTokens() async {
    for (final key in <String>[_legacyBackendAccess, _legacyBackendRefresh]) {
      try {
        await _store.delete(key);
      } catch (_) {
        // Best effort only.
      }
    }
  }

  /// Runs [clearLegacyBackendTokens] once per process against the real
  /// keyring store. Memory stores are process-local and need no cleanup.
  static Future<void> _clearLegacyBackendOnce() async {
    if (_legacyBackendCleaned) return;
    _legacyBackendCleaned = true;
    try {
      await SafeSecureStorage._(
        memoryOnly: false,
        storage: debugLegacyCleanupStorage,
      ).clearLegacyBackendTokens();
    } catch (_) {
      // Best effort only.
    }
  }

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
