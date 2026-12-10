part of '../auth_screen.dart';

/// Google accounts manager: sign-in, per-account health, reconnect and
/// sign-out. Shared by the Auth screen and the Accounts & sync screen so
/// account management is identical in both places.
class GoogleAccountsSection extends ConsumerWidget {
  const GoogleAccountsSection({super.key});

  Future<void> _googleSignIn(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(googleAccountProvider.notifier).signIn(tasks: true);
      // Forced sync starts right after sign-in, then auto-sync takes over.
      // Every forced sync covers all connected accounts plus cloud backup.
      await ref.read(syncAllProvider)();
      await ref.read(googleAutoSyncServiceProvider).start();
    } on GoogleAuthException catch (e) {
      if (!context.mounted) return;
      showErrorSnackBar(context, e.message);
    } catch (e) {
      // Never mask the real failure behind the offline message: the app
      // works offline, but a failed sign-in deserves its actual cause
      // (for example a missing serverClientId or SHA-1 mismatch).
      if (!context.mounted) return;
      showErrorSnackBar(context, 'Google sign-in failed: $e');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(googleAccountsProvider);
    final email = ref.watch(googleAccountProvider);
    final health = ref.watch(accountHealthProvider).value;
    final reconsent = ref.watch(googleReconsentAccountsProvider);
    return AppAnimatedSwitcher(
      key: const ValueKey('google-section'),
      child: KeyedSubtree(
        key: ValueKey(accountCollectionKey('google', accounts)),
        child: accounts.isEmpty
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  PressableScale(
                    child: kIsWeb
                        ? _WebGoogleButton(ref: ref)
                        : FilledButton(
                            onPressed: () => _googleSignIn(context, ref),
                            child: const Text('Sign in with Google'),
                          ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'The app works fully offline without any account.',
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const _ReconnectBanner(),
                  for (final a in accounts)
                    Builder(
                      builder: (context) {
                        final stale =
                            reconsent.any((r) => isSameAccountEmail(r, a)) ||
                            health?.healthOf(CloudProvider.google, a) ==
                                AccountHealth.needsReconnect;
                        return ListTile(
                          key: ValueKey('google-account-$a'),
                          leading: AccountHealthDot(
                            key: ValueKey('google-account-health-$a'),
                            health: stale
                                ? AccountHealth.needsReconnect
                                : health?.healthOf(CloudProvider.google, a) ??
                                      AccountHealth.none,
                          ),
                          title: Text(a),
                          subtitle: Text(
                            stale
                                ? 'Reconnect required'
                                : a == email
                                ? 'Active'
                                : 'Connected to Google',
                            style: stale
                                ? TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  )
                                : null,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (stale)
                                TextButton(
                                  onPressed: () =>
                                      reconnectGoogleAccount(context, ref, a),
                                  child: const Text('Reconnect'),
                                ),
                              IconButton(
                                icon: const Icon(Icons.logout),
                                onPressed: () => ref
                                    .read(googleAccountProvider.notifier)
                                    .signOut(a),
                              ),
                            ],
                          ),
                          onTap: () => ref
                              .read(googleAccountProvider.notifier)
                              .setActive(a),
                        );
                      },
                    ),
                  const SizedBox(height: 8),
                  PressableScale(
                    child: FilledButton(
                      onPressed: () => _googleSignIn(context, ref),
                      child: const Text('Add account'),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
