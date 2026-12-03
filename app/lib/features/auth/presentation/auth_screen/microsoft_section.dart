part of '../auth_screen.dart';

class _MicrosoftSection extends ConsumerStatefulWidget {
  const _MicrosoftSection();
  @override
  ConsumerState<_MicrosoftSection> createState() => _MicrosoftSectionState();
}

class _MicrosoftSectionState extends ConsumerState<_MicrosoftSection> {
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

  @override
  Widget build(BuildContext context) {
    final clientId = AppConfig.microsoftClientId;
    final accounts = ref.watch(microsoftAccountsProvider);
    final reconnecting = ref.watch(microsoftReconnectAccountsProvider);
    final active = ref.watch(microsoftAccountProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Microsoft (preview) - experimental sync',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        const Text(
          'Microsoft account foundation. Calendar and task sync wiring comes next.',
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
                          ListTile(
                            key: ValueKey('microsoft-account-$a'),
                            title: Text(a),
                            subtitle: Text(
                              reconnecting.contains(a)
                                  ? 'Reconnect required'
                                  : a == active
                                  ? 'Active'
                                  : 'Connected to Microsoft',
                              style: reconnecting.contains(a)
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
                                if (reconnecting.contains(a))
                                  IconButton(
                                    icon: const Icon(Icons.refresh),
                                    tooltip: 'Reconnect',
                                    onPressed: _busy ? null : _signIn,
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.logout),
                                  onPressed: () => ref
                                      .read(microsoftAccountProvider.notifier)
                                      .signOut(a),
                                ),
                              ],
                            ),
                            onTap: () => ref
                                .read(microsoftAccountProvider.notifier)
                                .setActive(a),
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
