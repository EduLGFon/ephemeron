part of '../auth_screen.dart';

/// Small badge identifying an account's provider (Google or Microsoft).
class ProviderBadge extends StatelessWidget {
  const ProviderBadge({super.key, required this.provider});

  final CloudProvider provider;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isGoogle = provider == CloudProvider.google;
    return Tooltip(
      message: isGoogle ? 'Google' : 'Microsoft',
      child: Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          isGoogle ? 'G' : 'M',
          style: TextStyle(
            color: scheme.onSecondaryContainer,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// All connected accounts in one list, grouped by provider (Google
/// first) with no physical separation between providers; the provider
/// badge identifies each row. Shared by the Auth screen and the Accounts
/// & sync screen so account management is identical in both places.
class UnifiedAccountsList extends ConsumerStatefulWidget {
  const UnifiedAccountsList({super.key});

  @override
  ConsumerState<UnifiedAccountsList> createState() =>
      _UnifiedAccountsListState();
}

class _UnifiedAccountsListState extends ConsumerState<UnifiedAccountsList> {
  bool _msBusy = false;
  String? _msError;

  Future<void> _reconnectMicrosoft(String email) async {
    setState(() {
      _msBusy = true;
      _msError = null;
    });
    try {
      await ref
          .read(microsoftAccountProvider.notifier)
          .signIn()
          .timeout(const Duration(minutes: 6));
      final active = ref.read(microsoftAuthProvider).activeEmail;
      if (!isSameAccountEmail(active ?? '', email)) {
        if (mounted) {
          setState(() {
            _msError =
                'Signed in with a different account. '
                'Reconnect $email to continue syncing it.';
          });
        }
        return;
      }
      ref.invalidate(accountHealthProvider);
      if (mounted) AppFeedback.success();
    } on MicrosoftAuthException catch (e) {
      if (mounted) setState(() => _msError = e.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _msError = 'Microsoft sign-in timed out. Please try again.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _msError = 'Microsoft sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _msBusy = false);
    }
  }

  Widget _accountRow({
    required CloudProvider provider,
    required String email,
    required bool isActive,
    required bool stale,
    required AccountHealth health,
    required VoidCallback onTap,
    required VoidCallback onSignOut,
    required VoidCallback? onReconnect,
  }) {
    final prefix = provider == CloudProvider.google ? 'google' : 'microsoft';
    return ListTile(
      key: ValueKey('$prefix-account-$email'),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ProviderBadge(provider: provider),
          const SizedBox(width: 6),
          AccountHealthDot(
            key: ValueKey('$prefix-account-health-$email'),
            health: health,
          ),
        ],
      ),
      title: Text(email),
      subtitle: Text(
        stale
            ? 'Reconnect required'
            : isActive
            ? 'Active'
            : 'Connected',
        style: stale
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stale && onReconnect != null)
            TextButton(onPressed: onReconnect, child: const Text('Reconnect')),
          IconButton(icon: const Icon(Icons.logout), onPressed: onSignOut),
        ],
      ),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final googleAccounts = ref.watch(googleAccountsProvider);
    final googleEmail = ref.watch(googleAccountProvider);
    final msAccounts = ref.watch(microsoftAccountsProvider);
    final msActive = ref.watch(microsoftAccountProvider);
    final health = ref.watch(accountHealthProvider).value;
    final reconsent = ref.watch(googleReconsentAccountsProvider);
    final reconnecting = ref.watch(microsoftReconnectAccountsProvider);
    final isEmpty = googleAccounts.isEmpty && msAccounts.isEmpty;
    return AppAnimatedSwitcher(
      key: const ValueKey('accounts-section'),
      child: KeyedSubtree(
        key: ValueKey(
          isEmpty
              ? 'accounts-empty'
              : accountCollectionKey('accounts', [
                  ...googleAccounts,
                  ...msAccounts,
                ]),
        ),
        child: isEmpty
            ? kIsWeb
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _WebGoogleButton(ref: ref),
                        const SizedBox(height: 8),
                        const Text(
                          'The app works fully offline without any account.',
                        ),
                      ],
                    )
                  : const SizedBox.shrink()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final a in googleAccounts)
                    Builder(
                      builder: (context) {
                        final stale =
                            reconsent.any((r) => isSameAccountEmail(r, a)) ||
                            health?.healthOf(CloudProvider.google, a) ==
                                AccountHealth.needsReconnect;
                        return _accountRow(
                          provider: CloudProvider.google,
                          email: a,
                          isActive: a == googleEmail,
                          stale: stale,
                          health: stale
                              ? AccountHealth.needsReconnect
                              : health?.healthOf(CloudProvider.google, a) ??
                                    AccountHealth.none,
                          onTap: () => ref
                              .read(googleAccountProvider.notifier)
                              .setActive(a),
                          onSignOut: () => ref
                              .read(googleAccountProvider.notifier)
                              .signOut(a),
                          onReconnect: stale
                              ? () => reconnectGoogleAccount(context, ref, a)
                              : null,
                        );
                      },
                    ),
                  for (final a in msAccounts)
                    Builder(
                      builder: (context) {
                        final stale =
                            reconnecting.any((r) => isSameAccountEmail(r, a)) ||
                            health?.healthOf(CloudProvider.microsoft, a) ==
                                AccountHealth.needsReconnect;
                        return _accountRow(
                          provider: CloudProvider.microsoft,
                          email: a,
                          isActive: a == msActive,
                          stale: stale,
                          health: stale
                              ? AccountHealth.needsReconnect
                              : health?.healthOf(CloudProvider.microsoft, a) ??
                                    AccountHealth.none,
                          onTap: () => ref
                              .read(microsoftAccountProvider.notifier)
                              .setActive(a),
                          onSignOut: () => ref
                              .read(microsoftAccountProvider.notifier)
                              .signOut(a),
                          onReconnect: stale && !_msBusy
                              ? () => _reconnectMicrosoft(a)
                              : null,
                        );
                      },
                    ),
                  if (_msError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _msError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

/// Re-authorizes [email] and resumes sync. Shared by the inline
/// per-account Reconnect action on the unified accounts list.
Future<void> reconnectGoogleAccount(
  BuildContext context,
  WidgetRef ref,
  String email,
) async {
  try {
    await ref.read(googleAccountProvider.notifier).setActive(email);
    await ref.read(googleAccountProvider.notifier).signIn(tasks: true);
    final active = ref.read(googleAccountProvider);
    if (!isSameAccountEmail(active ?? '', email)) {
      if (!context.mounted) return;
      showErrorSnackBar(
        context,
        'Signed in with a different account. '
        'Reconnect $email to continue syncing it.',
      );
      return;
    }
    ref.read(googleReconsentAccountsProvider.notifier).clear(email);
    await ref
        .read(googleReconnectNeededProvider.notifier)
        .set(ref.read(googleReconsentAccountsProvider).isNotEmpty);
    ref.invalidate(accountHealthProvider);
    await ref.read(syncAllProvider)();
    await ref.read(googleAutoSyncServiceProvider).start();
    if (!context.mounted) return;
    AppFeedback.success();
    showAppSnackBar(context, 'Google access renewed.', icon: Icons.check);
  } on GoogleAuthException catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, e.message);
  } catch (e) {
    if (!context.mounted) return;
    showErrorSnackBar(context, 'Google sign-in failed: $e');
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

/// Static notice for the connect-account chooser when Microsoft sign-in is
/// not configured for this build. [configured] defaults to the compiled
/// client id; tests pass false to cover the unconfigured copy.
class MicrosoftUnconfiguredNotice extends StatelessWidget {
  const MicrosoftUnconfiguredNotice({super.key, this.configured});

  final bool? configured;

  @override
  Widget build(BuildContext context) {
    final isConfigured = configured ?? AppConfig.microsoftClientId.isNotEmpty;
    if (isConfigured) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text('Microsoft sign-in is not configured for this build.'),
    );
  }
}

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
          const MicrosoftUnconfiguredNotice(),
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
