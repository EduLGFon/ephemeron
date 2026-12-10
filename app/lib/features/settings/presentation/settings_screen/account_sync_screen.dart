part of '../settings_screen.dart';

/// Dedicated Accounts & sync screen. Hosts every account and sync
/// control; the Settings hub only links here.
class AccountSyncScreen extends ConsumerStatefulWidget {
  const AccountSyncScreen({super.key});

  @override
  ConsumerState<AccountSyncScreen> createState() => _AccountSyncScreenState();
}

class _AccountSyncScreenState extends ConsumerState<AccountSyncScreen> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _failed = false;
  int _syncIntervalMin = 30;
  int _microsoftSyncIntervalMin = 30;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      if (!mounted) return;
      setState(() {
        _repo = repo;
        _syncIntervalMin = repo.syncIntervalMin;
        _microsoftSyncIntervalMin = repo.microsoftSyncIntervalMin;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _persist(
    Future<void> Function(SettingsRepository repo) action,
  ) async {
    final repo = _repo;
    if (repo == null) return;
    try {
      await action(repo);
    } catch (_) {
      if (!mounted) return;
      try {
        final fresh = await ref.read(settingsRepositoryProvider.future);
        if (!mounted) return;
        _repo = fresh;
        setState(() {
          _syncIntervalMin = fresh.syncIntervalMin;
          _microsoftSyncIntervalMin = fresh.microsoftSyncIntervalMin;
        });
      } catch (_) {}
      if (!mounted) return;
      showErrorSnackBar(context, SettingsStrings.of(context).saveFailed);
      return;
    }
    if (mounted) ref.invalidate(settingsRepositoryProvider);
  }

  Future<void> _setSyncInterval(int minutes) async {
    setState(() => _syncIntervalMin = minutes);
    await _persist((r) => r.setSyncIntervalMin(minutes));
    await ref.read(googleAutoSyncServiceProvider).reschedule();
  }

  Future<void> _setMicrosoftSyncInterval(int minutes) async {
    setState(() => _microsoftSyncIntervalMin = minutes);
    await _persist((r) => r.setMicrosoftSyncIntervalMin(minutes));
    await ref.read(microsoftAutoSyncServiceProvider).reschedule();
  }

  @override
  Widget build(BuildContext context) {
    final strings = SettingsStrings.of(context);
    if (_loading) {
      return AppPage(
        header: _accountSyncHeader(context, strings),
        child: ListView(children: const <Widget>[AppSkeletonList(rows: 6)]),
      );
    }
    if (_failed || _repo == null) {
      return AppPage(
        header: _accountSyncHeader(context, strings),
        child: AppErrorState(
          title: strings.loadErrorTitle,
          message: strings.loadErrorMessage,
          onRetry: _load,
        ),
      );
    }

    final reconsent = ref.watch(googleReconsentAccountsProvider);
    final reconnectFlag = ref.watch(googleReconnectNeededProvider);
    final needsReconnect =
        reconsent.isNotEmpty || (reconnectFlag ?? false) == true;

    return AppPage(
      header: _accountSyncHeader(context, strings),
      child: ListView(
        padding: const EdgeInsets.only(top: DsSpace.x4, bottom: DsSpace.x48),
        children: _animatedSections(
          _accountSyncSection(
            context,
            strings,
            needsReconnect: needsReconnect,
            syncIntervalMin: _syncIntervalMin,
            microsoftSyncIntervalMin: _microsoftSyncIntervalMin,
            onSyncInterval: _setSyncInterval,
            onMicrosoftSyncInterval: _setMicrosoftSyncInterval,
          ),
        ),
      ),
    );
  }
}

Widget _accountSyncHeader(BuildContext context, SettingsStrings strings) {
  return AppPageHeader(
    leading: AppIconButton(
      key: const ValueKey('account-sync-back'),
      icon: Icons.arrow_back,
      tooltip: strings.back,
      semanticLabel: strings.back,
      onPressed: () => Navigator.of(context).maybePop(),
    ),
    title: Text(strings.accountSyncTitle),
    subtitle: Text(strings.accountSyncDescription),
    actions: const <Widget>[],
  );
}
