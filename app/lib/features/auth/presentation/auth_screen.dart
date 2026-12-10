// Sign-in screen: Google and Microsoft accounts (consent-first,
// works-without-account). Habits and focus sync through encrypted cloud
// backups; no custom server is involved.
//
// Split across `part` files under `auth_screen/` (U10b); this file is the
// stable public entry point.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_web/web_only.dart'
    if (dart.library.io) 'google_signin_web_stub.dart';

import '../../../core/config/app_config.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_motion.dart';
import '../../sync/application/sync_providers.dart';
import '../application/auth_providers.dart';
import '../data/google_auth.dart';
import '../data/microsoft_auth.dart';
import '../domain/account_email.dart';
import 'account_health_dot.dart';

part 'auth_screen/reconnect_banner.dart';
part 'auth_screen/account_sections.dart';
part 'auth_screen/web_google_button.dart';
part 'auth_screen/microsoft_section.dart';

/// Stable identity for a whole account collection. Sorting normalized ids
/// makes the key depend only on the set of accounts, so one switcher around
/// the collection can cross-fade any add or remove while the list stays
/// non-empty.
String accountCollectionKey(String prefix, Iterable<String> accounts) {
  final ids = accounts.map(normalizeAccountEmail).toList();
  ids.sort();
  return '$prefix-${ids.join('|')}';
}

class AuthScreen extends ConsumerWidget {
  const AuthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Google data (Calendar and Tasks) goes directly from this device to Google. There is no custom server.',
          ),
          const SizedBox(height: 16),
          const GoogleAccountsSection(),
          const Divider(height: 32),
          const MicrosoftSection(),
        ],
      ),
    );
  }
}
