// Account health for the Accounts screen and Settings summary. Healthy means
// the account is not marked for reconnect and can currently produce a usable
// access token; a connected-but-tokenless account is stale and offered a
// reconnect action. Tokens are never exposed, only the boolean health.
part of '../sync_providers.dart';

enum AccountHealth { healthy, needsReconnect, none }

/// Pure classification used by [accountHealthProvider] and tests. An explicit
/// reconnect mark always wins; otherwise a usable token means healthy.
AccountHealth accountHealthFor({required bool marked, required String? token}) {
  if (marked) return AccountHealth.needsReconnect;
  return token != null && token.isNotEmpty
      ? AccountHealth.healthy
      : AccountHealth.needsReconnect;
}

class AccountHealthEntry {
  const AccountHealthEntry({
    required this.provider,
    required this.account,
    required this.health,
  });

  final CloudProvider provider;
  final String account;
  final AccountHealth health;
}

class AccountHealthSnapshot {
  const AccountHealthSnapshot(this.entries);

  final List<AccountHealthEntry> entries;

  bool get hasAccounts => entries.isNotEmpty;

  int get staleCount =>
      entries.where((e) => e.health == AccountHealth.needsReconnect).length;

  AccountHealth get overall {
    if (entries.isEmpty) return AccountHealth.none;
    return staleCount > 0
        ? AccountHealth.needsReconnect
        : AccountHealth.healthy;
  }

  AccountHealth healthOf(CloudProvider provider, String account) {
    for (final entry in entries) {
      if (entry.provider == provider &&
          isSameAccountEmail(entry.account, account)) {
        return entry.health;
      }
    }
    return AccountHealth.none;
  }
}

/// A token refresh should finish quickly; a hang is treated as stale so the
/// dot and reconnect action are never blocked indefinitely.
const _probeTimeout = Duration(seconds: 5);

Future<AccountHealth> _probeToken(Future<String?> Function() read) async {
  try {
    final token = await read().timeout(_probeTimeout);
    return accountHealthFor(marked: false, token: token);
  } catch (_) {
    return AccountHealth.needsReconnect;
  }
}

bool _isMarked(List<String> marked, String account) =>
    marked.any((a) => isSameAccountEmail(a, account));

/// Health of every connected account. Recomputes when the signed-in accounts
/// or reconnect marks change, and re-probes when the screen is opened.
final accountHealthProvider = FutureProvider.autoDispose<AccountHealthSnapshot>(
  (ref) async {
    final google = ref.read(googleAuthProvider);
    final microsoft = ref.read(microsoftAuthProvider);
    // Watch the account lists and reconnect marks for reactivity.
    ref.watch(googleAccountsProvider);
    ref.watch(microsoftAccountsProvider);
    final googleMarks = ref.watch(googleReconsentAccountsProvider);
    final microsoftMarks = ref.watch(microsoftReconsentAccountsProvider);

    if (google.accounts.isEmpty) {
      try {
        await google.restore();
      } catch (_) {
        // Storage failure is treated as signed out; never log details.
      }
    }
    if (microsoft.accounts.isEmpty) {
      try {
        await microsoft.restore();
      } catch (_) {}
    }

    final checks = <Future<AccountHealthEntry>>[
      for (final account in google.accounts)
        (_isMarked(googleMarks, account)
                ? Future<AccountHealth>.value(AccountHealth.needsReconnect)
                : _probeToken(() => google.accessTokenFor(account)))
            .then(
              (health) => AccountHealthEntry(
                provider: CloudProvider.google,
                account: account,
                health: health,
              ),
            ),
      for (final account in microsoft.accounts)
        (_isMarked(microsoftMarks, account)
                ? Future<AccountHealth>.value(AccountHealth.needsReconnect)
                : _probeToken(() => microsoft.accessTokenFor(account)))
            .then(
              (health) => AccountHealthEntry(
                provider: CloudProvider.microsoft,
                account: account,
                health: health,
              ),
            ),
    ];
    final entries = await Future.wait(checks);
    entries.sort((a, b) {
      final byProvider = a.provider.index.compareTo(b.provider.index);
      return byProvider != 0 ? byProvider : a.account.compareTo(b.account);
    });
    return AccountHealthSnapshot(List.unmodifiable(entries));
  },
);
