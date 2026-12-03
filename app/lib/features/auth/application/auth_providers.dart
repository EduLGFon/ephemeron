// Auth providers.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend_auth.dart';
import '../data/google_auth.dart';
import '../data/microsoft_auth.dart';

final googleAuthProvider = Provider<GoogleAuth>((ref) => GoogleAuth());

final googleAccountProvider = NotifierProvider<GoogleAccountNotifier, String?>(
  GoogleAccountNotifier.new,
);

final googleAccountsProvider =
    NotifierProvider<GoogleAccountsNotifier, List<String>>(
      GoogleAccountsNotifier.new,
    );

class GoogleAccountNotifier extends Notifier<String?> {
  @override
  String? build() {
    unawaited(restore());
    return null;
  }

  Future<void> restore() async {
    try {
      state = await ref.read(googleAuthProvider).restore();
      ref.read(googleAccountsProvider.notifier).refresh();
    } catch (_) {}
  }

  Future<void> signIn({bool tasks = true}) async {
    state = await ref.read(googleAuthProvider).signIn(tasks: tasks);
    ref.read(googleAccountsProvider.notifier).refresh();
  }

  Future<void> signOut([String? account]) async {
    await ref.read(googleAuthProvider).signOut(account);
    state = ref.read(googleAuthProvider).email;
    ref.read(googleAccountsProvider.notifier).refresh();
  }

  Future<void> setActive(String email) async {
    await ref.read(googleAuthProvider).setActiveAccount(email);
    state = email;
  }

  /// Re-authorizes Calendar + Tasks scopes for the active account. Used by
  /// the reconnect banner for grants made before Tasks sync existed.
  Future<void> grantTasksScope() async {
    await ref.read(googleAuthProvider).ensureTasksScope();
    ref.read(googleAccountsProvider.notifier).refresh();
  }

  void setSignedInEmail(String? email) => state = email;
}

class GoogleAccountsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void refresh() {
    state = ref.read(googleAuthProvider).accounts;
  }
}

final backendAuthProvider = Provider<BackendAuth>((ref) => BackendAuth());

final backendAccountProvider =
    NotifierProvider<BackendAccountNotifier, String?>(
      BackendAccountNotifier.new,
    );

/// Email/password account for habits/focus sync. Holds the email only;
/// tokens stay inside BackendAuth (memory + keystore).
class BackendAccountNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  Future<void> restore() async {
    state = await ref.read(backendAuthProvider).restore();
  }

  Future<void> login(String email, String password) async {
    state = await ref.read(backendAuthProvider).login(email, password);
  }

  Future<void> signUp(String email, String password) async {
    state = await ref.read(backendAuthProvider).signUp(email, password);
  }

  Future<void> signOut() async {
    await ref.read(backendAuthProvider).signOut();
    state = null;
  }
}

final microsoftAuthProvider = Provider<MicrosoftAuth>((ref) => MicrosoftAuth());

final microsoftAccountProvider =
    NotifierProvider<MicrosoftAccountNotifier, String?>(
      MicrosoftAccountNotifier.new,
    );

final microsoftAccountsProvider =
    NotifierProvider<MicrosoftAccountsNotifier, List<String>>(
      MicrosoftAccountsNotifier.new,
    );

final microsoftReconnectAccountsProvider =
    NotifierProvider<MicrosoftReconnectAccountsNotifier, List<String>>(
      MicrosoftReconnectAccountsNotifier.new,
    );

class MicrosoftAccountNotifier extends Notifier<String?> {
  @override
  String? build() {
    unawaited(restore());
    return null;
  }

  Future<void> restore() async {
    try {
      state = await ref.read(microsoftAuthProvider).restore();
      ref.read(microsoftAccountsProvider.notifier).refresh();
      ref.read(microsoftReconnectAccountsProvider.notifier).refresh();
    } catch (_) {}
  }

  Future<void> signIn() async {
    state = await ref.read(microsoftAuthProvider).signIn();
    ref.read(microsoftAccountsProvider.notifier).refresh();
    ref.read(microsoftReconnectAccountsProvider.notifier).refresh();
  }

  Future<void> signOut([String? account]) async {
    await ref.read(microsoftAuthProvider).signOut(account);
    state = ref.read(microsoftAuthProvider).activeEmail;
    ref.read(microsoftAccountsProvider.notifier).refresh();
    ref.read(microsoftReconnectAccountsProvider.notifier).refresh();
  }

  Future<void> setActive(String email) async {
    await ref.read(microsoftAuthProvider).setActiveAccount(email);
    state = email;
  }
}

class MicrosoftAccountsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void refresh() {
    state = ref.read(microsoftAuthProvider).accounts;
  }
}

class MicrosoftReconnectAccountsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void refresh() {
    state = ref.read(microsoftAuthProvider).accountsNeedingReconnect;
  }
}
