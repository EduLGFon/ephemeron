// Google sign-in (v7 API on mobile/web): incremental scopes, silent token refresh.
// Supports multiple signed-in accounts simultaneously.
//
// Startup restore is silent. It reuses unexpired stored tokens and asks the
// platform for a token bound to each stored account with prompting disabled.
// It never calls attemptLightweightAuthentication, which on Android can show
// the Credential Manager account picker at every launch. A missing or
// transient token keeps the account and raises no reconnect banner. A
// definitive invalid_grant from a desktop refresh marks reconnect; transient
// failures do not. A real Google auth rejection or a definitive platform
// denial also marks reconnect.
//
// The implementation is split across `part` files under `google_auth/`
// while this file stays the public entry point.
//
// PRIVACY: never log tokens, refresh tokens, emails, account ids,
// authorization codes, or raw plugin/auth exception text.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/safe_storage.dart';
import '../domain/account_email.dart';
import '../domain/google_token_policy.dart';

part 'google_auth/base.dart';
part 'google_auth/init.dart';
part 'google_auth/sign_in.dart';
part 'google_auth/token.dart';
part 'google_auth/account.dart';

class GoogleAuthException implements Exception {
  GoogleAuthException(this.message);
  final String message;
  @override
  String toString() => 'GoogleAuthException: $message';
}

sealed class DesktopTokenRefresh {
  const DesktopTokenRefresh();
}

final class DesktopTokenRefreshSuccess extends DesktopTokenRefresh {
  const DesktopTokenRefreshSuccess({
    required this.accessToken,
    required this.expiresInSec,
  });
  final String accessToken;
  final int expiresInSec;
}

final class DesktopTokenInvalidGrant extends DesktopTokenRefresh {
  const DesktopTokenInvalidGrant();
}

final class DesktopTokenUnavailable extends DesktopTokenRefresh {
  const DesktopTokenUnavailable();
}

@visibleForTesting
DesktopTokenRefresh classifyDesktopRefreshResponse(
  int statusCode,
  String body,
) {
  Map<String, dynamic>? json;
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      json = decoded;
    }
  } catch (_) {
    // Malformed bodies fall through to status-based handling.
  }
  if (statusCode == 200) {
    final accessToken = json?['access_token'];
    final expiresIn = json?['expires_in'];
    if (accessToken is String && accessToken.isNotEmpty) {
      return DesktopTokenRefreshSuccess(
        accessToken: accessToken,
        expiresInSec: expiresIn is num ? expiresIn.toInt() : 3600,
      );
    }
    return const DesktopTokenUnavailable();
  }
  if (statusCode == 400) {
    if (json != null && json['error'] == 'invalid_grant') {
      return const DesktopTokenInvalidGrant();
    }
    return const DesktopTokenUnavailable();
  }
  return const DesktopTokenUnavailable();
}

class GoogleAuth extends _GoogleAuthBase
    with
        _GoogleAuthInit,
        _GoogleAuthSignIn,
        _GoogleAuthToken,
        _GoogleAuthAccount {
  GoogleAuth({
    super.storage,
    @visibleForTesting super.silentAuthorizer,
    @visibleForTesting super.initializePlatform,
    @visibleForTesting super.desktopTokenRefresher,
  });
}
