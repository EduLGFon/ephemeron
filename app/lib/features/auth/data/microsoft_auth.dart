// Microsoft (Entra ID) sign-in via OAuth2 authorization code + PKCE.
// Public client only: no client secret. Tokens live in SafeSecureStorage.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:oauth2/oauth2.dart' as oauth2;

import '../../../core/config/app_config.dart';
import '../../../core/config/safe_storage.dart';

import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

class MicrosoftAuthException implements Exception {
  MicrosoftAuthException(this.message);
  final String message;
  @override
  String toString() => 'MicrosoftAuthException: $message';
}

/// Loopback redirect advertised to Entra for desktop sign-in. Must stay
/// `http://localhost` (any ephemeral port): Entra matches the redirect URI
/// against the registered value, and the app registration whitelists the
/// `localhost` host form, not `127.0.0.1`. The socket itself still binds
/// IPv4 loopback; browsers resolve `localhost` to 127.0.0.1 via hosts.
/// Requires `http://localhost` in the Entra app registration.
Uri desktopLoopbackRedirectUri(int port) =>
    Uri(scheme: 'http', host: 'localhost', port: port);

typedef MicrosoftWebLauncher = Future<String> Function(
  String url,
  String callbackUrlScheme,
);

class MicrosoftAuth {
  MicrosoftAuth({
    SafeSecureStorage? storage,
    http.Client? httpClient,
    MicrosoftWebLauncher? launcher,
  }) : _storage = storage ?? SafeSecureStorage(),
       _http = httpClient ?? http.Client(),
       _launcher = launcher ?? _defaultLauncher;

  final SafeSecureStorage _storage;
  final http.Client _http;
  final MicrosoftWebLauncher _launcher;

  static Future<String> _defaultLauncher(String url, String scheme) =>
      FlutterWebAuth2.authenticate(url: url, callbackUrlScheme: scheme);

  final List<String> _accounts = [];
  String? _activeEmail;
  final Map<String, oauth2.Credentials> _creds = {};

  List<String> get accounts => List.unmodifiable(_accounts);
  String? get activeEmail => _activeEmail;

  // Accounts whose credentials are gone and need an interactive sign-in.
  final List<String> _accountsNeedingReconnect = [];

  List<String> get accountsNeedingReconnect =>
      List.unmodifiable(_accountsNeedingReconnect);

  void _markNeedsReconnect(String email) {
    if (email.isEmpty || _accountsNeedingReconnect.contains(email)) return;
    _accountsNeedingReconnect.add(email);
  }

  void _clearNeedsReconnect(String email) {
    _accountsNeedingReconnect.removeWhere((a) => a == email);
  }

  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.windows;

  Uri get _authorizationEndpoint =>
      Uri.parse('${AppConfig.microsoftAuthority}/oauth2/v2.0/authorize');
  Uri get _tokenEndpoint =>
      Uri.parse('${AppConfig.microsoftAuthority}/oauth2/v2.0/token');

  Future<String?> restore() async {
    _accountsNeedingReconnect.clear();
    final accs = await _storage.microsoftAccounts();
    _accounts
      ..clear()
      ..addAll(accs);
    final active = await _storage.microsoftActiveAccount();
    if (active != null && _accounts.contains(active)) {
      _activeEmail = active;
    } else if (_accounts.isNotEmpty) {
      _activeEmail = _accounts.first;
    } else {
      _activeEmail = null;
    }
    if (_isDesktop) {
      // Desktop has no platform token cache: an account with neither a
      // usable access token nor a refresh token can never recover in the
      // background, so the UI must ask for an interactive reconnect.
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      for (final account in _accounts) {
        try {
          final storedAccess = await _storage.microsoftAccessTokenFor(account);
          final storedRefresh = await _storage.microsoftRefreshTokenFor(
            account,
          );
          final storedExpiry = await _storage.microsoftExpiryMsFor(account);
          final usable =
              storedAccess != null &&
              (storedExpiry == null || now < storedExpiry);
          if (!usable && storedRefresh == null) {
            _markNeedsReconnect(account);
          }
        } catch (_) {
          // A storage failure is ambiguous: never mark reconnect from it,
          // and never expose account identifiers or tokens in a log.
        }
      }
    }
    return _activeEmail;
  }

  Future<void> setActiveAccount(String email) async {
    if (_accounts.isEmpty) {
      _accounts.addAll(await _storage.microsoftAccounts());
    }
    if (_accounts.contains(email)) {
      _activeEmail = email;
      await _storage.saveMicrosoftActiveAccount(email);
    }
  }

  Future<String?> signIn() async {
    if (AppConfig.microsoftClientId.isEmpty) {
      throw MicrosoftAuthException('Microsoft sign-in is not configured.');
    }
    final redirectUri = kIsWeb
        ? AppConfig.microsoftWebRedirectUri
        : AppConfig.microsoftNativeRedirectUri;
    final redirect = Uri.parse(redirectUri);
    final callbackScheme = redirect.scheme;

    final state = _randomString(32);
    final grant = oauth2.AuthorizationCodeGrant(
      AppConfig.microsoftClientId,
      _authorizationEndpoint,
      _tokenEndpoint,
      secret: null,
      httpClient: _http,
    );

    final authUrl = grant.getAuthorizationUrl(
      redirect,
      scopes: AppConfig.microsoftScopes,
      state: state,
    );

    // Desktop (Linux/Windows) uses a loopback HttpServer + system browser
    // instead of the embedded webview. The webview hangs indefinitely when
    // the Entra redirect URI is not registered or webkit is unavailable,
    // leaving the UI stuck in a busy state with no way to recover.
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.windows)) {
      return _signInDesktopLoopback(scopes: AppConfig.microsoftScopes);
    }

    String callback;
    try {
      callback = await _launcher(
        authUrl.toString(),
        callbackScheme,
      ).timeout(const Duration(minutes: 5));
    } on TimeoutException {
      throw MicrosoftAuthException('Sign-in timed out. Please try again.');
    } catch (e) {
      throw MicrosoftAuthException('Sign-in was cancelled or failed.');
    }

    final params = Uri.parse(callback).queryParameters;
    oauth2.Client client;
    try {
      client = await grant.handleAuthorizationResponse(params);
    } on FormatException {
      throw MicrosoftAuthException('State validation failed.');
    } catch (e) {
      throw MicrosoftAuthException('Token exchange failed.');
    }

    return _finishSignInWithClient(client);
  }

  Future<String?> _finishSignInWithClient(oauth2.Client client) async {
    final creds = client.credentials;
    final accessToken = creds.accessToken;
    if (accessToken.isEmpty) {
      throw MicrosoftAuthException('Token exchange failed.');
    }
    final refreshToken = creds.refreshToken;
    final expiryMs =
        creds.expiration?.millisecondsSinceEpoch ??
        DateTime.now().toUtc().millisecondsSinceEpoch + 3600000;

    // Resolve identity from Graph.
    final res = await _http.get(
      Uri.parse(
        '${AppConfig.microsoftGraphBase}/me?\$select=id,displayName,mail,userPrincipalName',
      ),
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    if (res.statusCode != 200) {
      throw MicrosoftAuthException('Failed to load account identity.');
    }
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('bad json');
      }
      json = decoded;
    } catch (_) {
      throw MicrosoftAuthException('Failed to load account identity.');
    }
    final email = (json['mail'] ?? json['userPrincipalName'])?.toString();
    if (email == null || email.isEmpty) {
      throw MicrosoftAuthException('Account has no email address.');
    }

    final storedAccounts = await _storage.microsoftAccounts();
    for (final a in storedAccounts) {
      if (!_accounts.contains(a)) _accounts.add(a);
    }
    if (!_accounts.contains(email)) _accounts.add(email);
    _activeEmail = email;
    _creds[email] = creds;
    await _storage.saveMicrosoftAccounts(_accounts);
    await _storage.saveMicrosoftActiveAccount(email);
    await _storage.saveMicrosoftTokensFor(
      account: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiryMs: expiryMs,
    );
    _clearNeedsReconnect(email);
    return email;
  }

  /// Desktop loopback flow: bind an ephemeral localhost port, open the
  /// system browser, and capture the authorization code via HttpServer.
  /// This avoids the desktop_webview_window/webkit dependency and the
  /// custom-scheme redirect registration required by the webview flow.
  Future<String?> _signInDesktopLoopback({required List<String> scopes}) async {
    HttpServer? server;
    try {
      // Bind IPv4 loopback explicitly (RFC 8252). `localhost` may resolve
      // to ::1 on Linux while the browser tries 127.0.0.1, or vice versa.
      // The advertised redirect stays `http://localhost` regardless: that
      // is the host form Entra matches against the registration.
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    } catch (_) {
      throw MicrosoftAuthException('Could not start local sign-in server.');
    }
    final port = server.port;
    final redirect = desktopLoopbackRedirectUri(port);
    final state = _randomString(32);
    final grant = oauth2.AuthorizationCodeGrant(
      AppConfig.microsoftClientId,
      _authorizationEndpoint,
      _tokenEndpoint,
      secret: null,
      httpClient: _http,
    );
    final authUrl = grant.getAuthorizationUrl(
      redirect,
      scopes: scopes,
      state: state,
    );

    final codeCompleter = Completer<String>();
    final sub = server.listen((req) async {
      final code = req.uri.queryParameters['code'];
      final st = req.uri.queryParameters['state'];
      final err = req.uri.queryParameters['error'];
      if (err != null) {
        if (!codeCompleter.isCompleted) {
          codeCompleter.completeError(
            MicrosoftAuthException('Sign-in was cancelled or failed.'),
          );
        }
      } else if (st != state) {
        req.response
          ..statusCode = 400
          ..write('State mismatch');
        await req.response.close();
        return;
      } else if (code != null && !codeCompleter.isCompleted) {
        codeCompleter.complete(code);
      }
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(
          '<html><body>Signed in. You can close this window.</body></html>',
        );
      await req.response.close();
    });

    var browserOpened = false;
    try {
      if (defaultTargetPlatform == TargetPlatform.linux) {
        final launcher = await Process.run('xdg-open', [authUrl.toString()]);
        browserOpened = launcher.exitCode == 0;
      } else if (defaultTargetPlatform == TargetPlatform.windows) {
        final launcher = await Process.run('cmd', [
          '/c',
          'start',
          '',
          authUrl.toString(),
        ]);
        browserOpened = launcher.exitCode == 0;
      }
    } catch (_) {
      browserOpened = false;
    }
    if (!browserOpened) {
      await sub.cancel();
      await server.close(force: true);
      throw MicrosoftAuthException(
        'Could not open a browser for Microsoft sign-in.',
      );
    }

    String code;
    try {
      code = await codeCompleter.future.timeout(const Duration(minutes: 5));
    } on TimeoutException {
      throw MicrosoftAuthException('Sign-in timed out. Please try again.');
    } finally {
      await sub.cancel();
      await server.close(force: true);
    }

    oauth2.Client client;
    try {
      client = await grant.handleAuthorizationResponse({
        'code': code,
        'state': state,
      });
    } on FormatException {
      throw MicrosoftAuthException('State validation failed.');
    } catch (e) {
      throw MicrosoftAuthException('Token exchange failed.');
    }
    return _finishSignInWithClient(client);
  }

  Future<String?> accessTokenFor(String account) async {
    if (account.isEmpty) return null;
    final creds = _creds[account];
    final storedAccess = await _storage.microsoftAccessTokenFor(account);
    final storedRefresh = await _storage.microsoftRefreshTokenFor(account);
    final storedExpiry = await _storage.microsoftExpiryMsFor(account);

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final usableStoredAccess =
        storedAccess != null && (storedExpiry == null || now < storedExpiry);
    if (usableStoredAccess && (creds == null || !creds.isExpired)) {
      _creds.putIfAbsent(
        account,
        () => oauth2.Credentials(
          storedAccess,
          refreshToken: storedRefresh,
          tokenEndpoint: _tokenEndpoint,
          expiration: storedExpiry == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(storedExpiry),
        ),
      );
      _clearNeedsReconnect(account);
      return storedAccess;
    }

    if (storedRefresh == null) {
      if (usableStoredAccess) {
        _clearNeedsReconnect(account);
      } else if (_isDesktop) {
        _markNeedsReconnect(account);
      }
      return storedAccess;
    }

    try {
      final baseCreds =
          creds ??
          oauth2.Credentials(
            storedAccess ?? '',
            refreshToken: storedRefresh,
            tokenEndpoint: _tokenEndpoint,
            expiration: storedExpiry == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(storedExpiry),
          );
      final newCreds = await baseCreds.refresh(
        identifier: AppConfig.microsoftClientId,
        httpClient: _http,
      );
      final newAccess = newCreds.accessToken;
      final newRefresh = newCreds.refreshToken ?? storedRefresh;
      final newExpiry =
          newCreds.expiration?.millisecondsSinceEpoch ?? now + 3600000;
      _creds[account] = newCreds;
      await _storage.saveMicrosoftTokensFor(
        account: account,
        accessToken: newAccess,
        refreshToken: newRefresh,
        expiryMs: newExpiry,
      );
      _clearNeedsReconnect(account);
      return newAccess;
    } catch (_) {
      return null;
    }
  }

  Future<String?> accessToken() async {
    final account = _activeEmail;
    if (account == null) return null;
    return accessTokenFor(account);
  }

  Future<void> signOut(String? account) async {
    final target = account ?? _activeEmail;
    if (target == null) return;
    _clearNeedsReconnect(target);
    if (_accounts.isEmpty) {
      _accounts.addAll(await _storage.microsoftAccounts());
    }
    _creds.remove(target);
    _accounts.remove(target);
    await _storage.clearMicrosoftFor(target);
    final remaining = await _storage.microsoftAccounts();
    final updated = remaining.where((a) => a != target).toList();
    await _storage.saveMicrosoftAccounts(updated);
    _accounts
      ..clear()
      ..addAll(updated);
    if (_activeEmail == target) {
      _activeEmail = _accounts.isEmpty ? null : _accounts.first;
    }
    await _storage.saveMicrosoftActiveAccount(_activeEmail);
  }

  String _randomString(int length) {
    final rand = Random.secure();
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return List.generate(
      length,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }
}
