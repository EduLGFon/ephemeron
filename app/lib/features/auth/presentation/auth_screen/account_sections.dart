part of '../auth_screen.dart';

/// Google accounts manager: per-account health, reconnect and sign-out.
/// Sign-in runs through [ConnectAccountButton]. Shared by the Auth screen
/// and the Accounts & sync screen so account management is identical.
class GoogleAccountsSection extends ConsumerWidget {
  const GoogleAccountsSection({super.key});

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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Google', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'Calendar and Tasks sync directly between this device and Google.',
            ),
            if (accounts.isEmpty && kIsWeb)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _WebGoogleButton(ref: ref),
              ),
            if (accounts.isNotEmpty) ...[
              const SizedBox(height: 12),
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
                      onTap: () =>
                          ref.read(googleAccountProvider.notifier).setActive(a),
                    );
                  },
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Single entry point for connecting a provider account. Opens a
/// chooser so the user picks Google or Microsoft, then runs that
/// provider's sign-in flow.
class ConnectAccountButton extends ConsumerWidget {
  const ConnectAccountButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasAny =
        ref.watch(googleAccountsProvider).isNotEmpty ||
        ref.watch(microsoftAccountsProvider).isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PressableScale(
          child: FilledButton(
            onPressed: () => showConnectAccountOptions(context, ref),
            child: Text(hasAny ? 'Add account' : 'Connect account'),
          ),
        ),
        if (!hasAny) ...[
          const SizedBox(height: 8),
          const Text('The app works fully offline without any account.'),
        ],
      ],
    );
  }
}

enum _ConnectChoice { google, microsoft }

/// Lets the user pick a provider, then runs its sign-in flow. The web
/// Google sign-in needs its rendered button, so on web the dialog embeds
/// it instead of a tap row.
Future<void> showConnectAccountOptions(
  BuildContext context,
  WidgetRef ref,
) async {
  final choice = await showDialog<_ConnectChoice>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Connect account'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kIsWeb)
            _WebGoogleButton(
              ref: ref,
              onAuthenticated: () => Navigator.of(dialogContext).maybePop(),
            )
          else
            ListTile(
              key: const ValueKey('connect-google'),
              leading: const Icon(Icons.calendar_month),
              title: const Text('Google'),
              subtitle: const Text('Calendar and Tasks'),
              onTap: () =>
                  Navigator.of(dialogContext).pop(_ConnectChoice.google),
            ),
          ListTile(
            key: const ValueKey('connect-microsoft'),
            leading: const Icon(Icons.apps),
            title: const Text('Microsoft'),
            subtitle: const Text('Calendar, To Do and OneNote'),
            onTap: () =>
                Navigator.of(dialogContext).pop(_ConnectChoice.microsoft),
          ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _ConnectChoice.google:
      await signInWithGoogleAccount(context, ref);
    case _ConnectChoice.microsoft:
      await signInWithMicrosoftAccount(context, ref);
  }
}

/// Google sign-in followed by a full sync. Never throws; failures surface
/// as a snackbar so the chooser never leaves the user hanging.
Future<void> signInWithGoogleAccount(
  BuildContext context,
  WidgetRef ref,
) async {
  try {
    await ref.read(googleAccountProvider.notifier).signIn(tasks: true);
    final email = ref.read(googleAccountProvider);
    if (email == null || email.isEmpty) return;
    // Forced sync starts right after sign-in, then auto-sync takes over.
    // Every forced sync covers all connected accounts plus cloud backup.
    await ref.read(syncAllProvider)();
    await ref.read(googleAutoSyncServiceProvider).start();
    if (!context.mounted) return;
    AppFeedback.success();
    showAppSnackBar(context, 'Google access granted.', icon: Icons.check);
  } on GoogleAuthException catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, e.message);
  } catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, 'Google sign-in failed: $e');
  }
}

/// Microsoft sign-in followed by a full sync. Never throws; failures
/// surface as a snackbar so the chooser never leaves the user hanging.
Future<void> signInWithMicrosoftAccount(
  BuildContext context,
  WidgetRef ref,
) async {
  try {
    await ref
        .read(microsoftAccountProvider.notifier)
        .signIn()
        .timeout(const Duration(minutes: 6));
    await ref.read(syncAllProvider)();
    await ref.read(microsoftAutoSyncServiceProvider).start();
    if (!context.mounted) return;
    AppFeedback.success();
    showAppSnackBar(context, 'Microsoft access granted.', icon: Icons.check);
  } on MicrosoftAuthException catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, e.message);
  } on TimeoutException {
    if (!context.mounted) return;
    showErrorSnackBar(
      context,
      'Microsoft sign-in timed out. Please try again.',
    );
  } catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, 'Microsoft sign-in failed: $e');
  }
}
