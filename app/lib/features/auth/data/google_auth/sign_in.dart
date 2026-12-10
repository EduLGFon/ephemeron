part of '../google_auth.dart';

/// Quotes one argument for `cmd /c start` on Windows.
///
/// Wrapping the OAuth URL in double quotes keeps `&` (and other cmd
/// metacharacters) from splitting the URL into separate commands; `%` is
/// doubled so cmd does not expand it as an environment variable.
@visibleForTesting
String quoteWindowsCmdArg(String arg) {
  final escaped = arg.replaceAll('%', '%%').replaceAll('"', '""');
  return '"$escaped"';
}

/// Full argv for opening [authUrl] with `cmd /c start` on Windows. The
/// empty title argument keeps `start` from treating a quoted URL as the
/// window title.
@visibleForTesting
List<String> buildWindowsBrowserArgs(String authUrl) => <String>[
  '/c',
  'start',
  '',
  quoteWindowsCmdArg(authUrl),
];

/// Test seam for the desktop browser launch. Production runs [Process.run];
/// tests inject a fake that records the executable and argv.
@visibleForTesting
Future<ProcessResult> Function(String executable, List<String> args)?
debugDesktopBrowserRun;

mixin _GoogleAuthSignIn on _GoogleAuthBase {
  Future<String?> signIn({bool tasks = true}) async {
    try {
      await _ensureInit();
    } on UnimplementedError {
      throw GoogleAuthException(
        'Google sign-in is not available on this platform. '
        'The app works fully offline without an account.',
      );
    }
    if (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows) {
      try {
        return await _signInDesktop();
      } catch (e) {
        // PRIVACY: plugin error text may contain tokens or account ids.
        debugPrint('GoogleAuth desktop error: ${e.runtimeType}');
        rethrow;
      }
    }
    if (kIsWeb) {
      return _activeEmail;
    }
    try {
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: tasks
            ? AppConfig.googleScopes
            : [AppConfig.googleScopes.first],
      );
      final email = account.email;
      final authz = await account.authorizationClient.authorizeScopes(
        _scopes(tasks),
      );
      final token = authz.accessToken;
      if (email.isEmpty) return _activeEmail;
      _storeGoogleAccount(account);
      final userId = account.id;
      if (userId.isNotEmpty) {
        _setUserId(email, userId);
        await _storage.saveGoogleUserIdFor(account: email, userId: userId);
      }
      if (!_accounts.contains(email)) _accounts.add(email);
      _activeEmail = email;
      _accessTokens[email] = token;
      await _storage.saveGoogleEmail(email);
      await _storage.saveGoogleTokensFor(
        account: email,
        accessToken: token,
        expiryMs: DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 50))
            .millisecondsSinceEpoch,
      );
      _clearNeedsReconnect(email);
      await _storage.saveGoogleAccounts(_accounts);
      return _activeEmail;
    } on UnimplementedError {
      throw GoogleAuthException(
        'Google sign-in is not available on this platform. '
        'The app works fully offline without an account.',
      );
    }
  }

  Future<String?> _signInDesktop() async {
    final clientId = AppConfig.linuxGoogleClientId;
    final clientSecret = AppConfig.linuxGoogleClientSecret;
    if (clientId.isEmpty) {
      throw GoogleAuthException(
        'Google sign-in is not configured for desktop.',
      );
    }
    HttpServer? server;
    int port = 0;
    for (var p = 8085; p <= 8095; p++) {
      try {
        // Bind IPv4 loopback explicitly (RFC 8252). `localhost` may resolve
        // to ::1 on Linux while the browser tries 127.0.0.1, or vice versa.
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, p);
        port = p;
        break;
      } catch (_) {
        continue;
      }
    }
    if (server == null) {
      throw GoogleAuthException('Could not start local sign-in server.');
    }
    final redirectUri = 'http://127.0.0.1:$port';
    final state = _randomString(32);
    final verifier = _randomString(64);
    final challenge = verifier;
    final authUrl = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': [...AppConfig.googleScopes, 'openid', 'email'].join(' '),
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'plain',
    }).toString();

    final codeCompleter = Completer<String>();
    server.listen((req) async {
      final code = req.uri.queryParameters['code'];
      final st = req.uri.queryParameters['state'];
      if (st != state) {
        req.response
          ..statusCode = 400
          ..write('State mismatch');
        await req.response.close();
        return;
      }
      if (code != null && !codeCompleter.isCompleted) {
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
      Future<ProcessResult> run(String exe, List<String> args) =>
          debugDesktopBrowserRun != null
          ? debugDesktopBrowserRun!(exe, args)
          : Process.run(exe, args);
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final launcher = await run('cmd', buildWindowsBrowserArgs(authUrl));
        browserOpened = launcher.exitCode == 0;
      } else {
        final launcher = await run('xdg-open', [authUrl]);
        browserOpened = launcher.exitCode == 0;
      }
    } catch (_) {
      browserOpened = false;
    }
    if (!browserOpened) {
      await server.close();
      // PRIVACY: never log or return the authorization URL; it carries
      // ephemeral OAuth secrets.
      throw GoogleAuthException('Could not open a browser for Google sign-in.');
    }

    final String code;
    try {
      code = await codeCompleter.future.timeout(const Duration(minutes: 5));
    } finally {
      await server.close();
    }

    final httpClient = HttpClient();
    String accessToken;
    String? refreshToken;
    int expiresIn;
    String? idToken;
    String? email;
    try {
      final tokenReq = await httpClient.postUrl(
        Uri.parse('https://oauth2.googleapis.com/token'),
      );
      tokenReq.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      final body =
          'code=${Uri.encodeQueryComponent(code)}'
          '&client_id=${Uri.encodeQueryComponent(clientId)}'
          '&client_secret=${Uri.encodeQueryComponent(clientSecret)}'
          '&redirect_uri=${Uri.encodeQueryComponent(redirectUri)}'
          '&grant_type=authorization_code'
          '&code_verifier=${Uri.encodeQueryComponent(verifier)}';
      tokenReq.write(body);
      final tokenRes = await tokenReq.close();
      final tokenBody = await tokenRes.transform(utf8.decoder).join();
      if (tokenRes.statusCode != 200) {
        throw GoogleAuthException('Token exchange failed.');
      }
      final tokenJson = jsonDecode(tokenBody) as Map<String, dynamic>;
      accessToken = tokenJson['access_token'] as String;
      refreshToken = tokenJson['refresh_token'] as String?;
      expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
      idToken = tokenJson['id_token'] as String?;

      try {
        final userReq = await httpClient.getUrl(
          Uri.parse('https://www.googleapis.com/oauth2/v3/userinfo'),
        );
        userReq.headers.set('Authorization', 'Bearer $accessToken');
        final userRes = await userReq.close();
        final userBody = await userRes.transform(utf8.decoder).join();
        if (userRes.statusCode == 200) {
          final userJson = jsonDecode(userBody) as Map<String, dynamic>;
          email = userJson['email'] as String?;
        }
      } catch (_) {}
    } finally {
      httpClient.close(force: true);
    }
    if (email == null && idToken != null) {
      final parts = idToken.split('.');
      if (parts.length == 3) {
        final payload = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        ) as Map<String, dynamic>;
        email = payload['email'] as String?;
      }
    }
    if (email == null) return _activeEmail;
    if (!_accounts.contains(email)) _accounts.add(email);
    _activeEmail = email;
    _accessTokens[email] = accessToken;
    await _storage.saveGoogleEmail(email);
    await _storage.saveGoogleTokensFor(
      account: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiryMs: DateTime.now()
          .toUtc()
          .add(Duration(seconds: expiresIn - 60))
          .millisecondsSinceEpoch,
    );
    _clearNeedsReconnect(email);
    await _storage.saveGoogleAccounts(_accounts);
    return _activeEmail;
  }
}
