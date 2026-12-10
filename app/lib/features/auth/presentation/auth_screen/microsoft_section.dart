part of '../auth_screen.dart';

/// Microsoft accounts manager: sign-in, per-account health, reconnect and
/// sign-out. Shared by the Auth screen and the Accounts & sync screen so
/// account management is identical in both places.
class MicrosoftSection extends ConsumerStatefulWidget {
  const MicrosoftSection({super.key});
  @override
  ConsumerState<MicrosoftSection> createState() => _MicrosoftSectionState();
}

class _MicrosoftSectionState extends ConsumerState<MicrosoftSection> {
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(microsoftAccountProvider.notifier).restore(),
    );
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Safety net: the auth layer times out at 5 min, but never leave
      // the button disabled indefinitely if the browser flow hangs.
      await ref
          .read(microsoftAccountProvider.notifier)
          .signIn()
          .timeout(const Duration(minutes: 6));
    } on MicrosoftAuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _error = 'Microsoft sign-in timed out. Please try again.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Microsoft sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reconnect(String email) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(microsoftAccountProvider.notifier)
          .signIn()
          .timeout(const Duration(minutes: 6));
      final active = ref.read(microsoftAuthProvider).activeEmail;
      if (!isSameAccountEmail(active ?? '', email)) {
        if (mounted) {
          setState(
            () => _error =
                'Signed in with a different account. '
                'Reconnect $email to continue syncing it.',
          );
        }
        return;
      }
      ref.invalidate(accountHealthProvider);
      if (mounted) AppFeedback.success();
    } on MicrosoftAuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _error = 'Microsoft sign-in timed out. Please try again.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Microsoft sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final clientId = AppConfig.microsoftClientId;
    final accounts = ref.watch(microsoftAccountsProvider);
    final reconnecting = ref.watch(microsoftReconnectAccountsProvider);
    final active = ref.watch(microsoftAccountProvider);
    final health = ref.watch(accountHealthProvider).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Microsoft', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Calendar and To Do sync directly between this device and Microsoft when connected.',
        ),
        const SizedBox(height: 12),
        AppAnimatedSwitcher(
          key: const ValueKey('microsoft-section'),
          child: KeyedSubtree(
            key: ValueKey(
              clientId.isEmpty
                  ? 'microsoft-unconfigured'
                  : accountCollectionKey('microsoft', accounts),
            ),
            child: clientId.isEmpty
                ? const Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'Microsoft sign-in is not configured for this build.',
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (accounts.isEmpty)
                        PressableScale(
                          child: FilledButton(
                            onPressed: _busy ? null : _signIn,
                            child: Text(
                              _busy
                                  ? 'Waiting for browser…'
                                  : 'Sign in with Microsoft',
                            ),
                          ),
                        ),
                      if (_busy) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Complete sign-in in the browser window, then return here.',
                        ),
                      ],
                      if (accounts.isNotEmpty) ...[
                        for (final a in accounts)
                          Builder(
                            builder: (context) {
                              final stale =
                                  reconnecting.any(
                                    (r) => isSameAccountEmail(r, a),
                                  ) ||
                                  health?.healthOf(
                                        CloudProvider.microsoft,
                                        a,
                                      ) ==
                                      AccountHealth.needsReconnect;
                              return ListTile(
                                key: ValueKey('microsoft-account-$a'),
                                leading: AccountHealthDot(
                                  key: ValueKey('microsoft-account-health-$a'),
                                  health: stale
                                      ? AccountHealth.needsReconnect
                                      : health?.healthOf(
                                              CloudProvider.microsoft,
                                              a,
                                            ) ??
                                            AccountHealth.none,
                                ),
                                title: Text(a),
                                subtitle: Text(
                                  stale
                                      ? 'Reconnect required'
                                      : a == active
                                      ? 'Active'
                                      : 'Connected to Microsoft',
                                  style: stale
                                      ? TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                        )
                                      : null,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (stale)
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _reconnect(a),
                                        child: const Text('Reconnect'),
                                      ),
                                    IconButton(
                                      icon: const Icon(Icons.logout),
                                      onPressed: () => ref
                                          .read(
                                            microsoftAccountProvider.notifier,
                                          )
                                          .signOut(a),
                                    ),
                                  ],
                                ),
                                onTap: () => ref
                                    .read(microsoftAccountProvider.notifier)
                                    .setActive(a),
                              );
                            },
                          ),
                        const SizedBox(height: 8),
                        PressableScale(
                          child: FilledButton(
                            onPressed: _busy ? null : _signIn,
                            child: const Text('Add account'),
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
