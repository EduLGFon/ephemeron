part of '../settings_screen.dart';

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  SettingsRepository? _repo;
  bool _loading = true;
  bool _failed = false;
  bool _showAdvanced = false;
  String _query = '';

  // Local values mirror the repository so selections update immediately
  // without rebuilding the whole screen through a provider refresh.
  String _primaryHex = colorToHex(primaryPresets.first);
  String _backgroundHex = colorToHex(backgroundPresets.first);
  String _brightnessName = 'light';
  String _localeCode = 'system';
  PowerSavingMode _powerSavingMode = PowerSavingMode.auto;
  bool _reduceAnimations = false;
  bool _haptics = true;
  bool _taskDueTomorrowReminder = true;
  bool _biometricLock = false;
  bool _biometricSupported = false;
  int _syncIntervalMin = 30;
  int _microsoftSyncIntervalMin = 30;
  bool _streamEnabled = false;
  bool _dynamicColor = false;
  String _uiDensity = 'comfortable';
  bool _time24h = true;
  int _weekStart = SettingsRepository.defaultWeekStart;
  bool _focusDnd = false;
  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery;
    _load();
  }

  @override
  void dispose() {
    super.dispose();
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
        _loading = false;
      });
      _applyRepoState(repo);
      // The lock switch is optional; resolve platform support in the
      // background so a slow platform channel never blocks the screen.
      _loadBiometricSupport();
      if (repo.lastRoute != '/settings') await repo.setLastRoute('/settings');
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// Mirrors the repository into the local values so a failed save can put
  /// the screen back on the value that is actually persisted.
  void _applyRepoState(SettingsRepository repo) {
    if (!mounted) return;
    setState(() {
      _primaryHex = _normalizedHex(
        repo.primaryColorHex,
        colorToHex(primaryPresets.first),
      );
      _backgroundHex = _normalizedHex(
        repo.backgroundColorHex,
        colorToHex(backgroundPresets.first),
      );
      _brightnessName = repo.brightness;
      _localeCode = repo.localeCode;
      _powerSavingMode = repo.powerSavingMode;
      _reduceAnimations = repo.reduceAnimations;
      _haptics = repo.haptics;
      _taskDueTomorrowReminder = repo.taskDueTomorrowReminder;
      _biometricLock = repo.biometricLock;
      _syncIntervalMin = repo.syncIntervalMin;
      _microsoftSyncIntervalMin = repo.microsoftSyncIntervalMin;
      _streamEnabled = repo.streamEnabled;
      _dynamicColor = repo.dynamicColor;
      _uiDensity = repo.uiDensity;
      _time24h = repo.time24h;
      _weekStart = repo.weekStart;
      _focusDnd = repo.focusDnd;
    });
  }

  Future<void> _loadBiometricSupport() async {
    try {
      final supported = await AppLock.isSupported();
      if (mounted) setState(() => _biometricSupported = supported);
    } catch (_) {
      if (mounted) setState(() => _biometricSupported = false);
    }
  }

  String _normalizedHex(String? raw, String fallback) {
    if (raw == null || !isValidHex(raw)) return fallback;
    return colorToHex(parseHex(raw));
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
      // Re-read the persisted value so the UI never shows a save that did
      // not happen.
      try {
        final fresh = await ref.read(settingsRepositoryProvider.future);
        if (!mounted) return;
        _repo = fresh;
        _applyRepoState(fresh);
      } catch (_) {
        if (mounted) _applyRepoState(repo);
      }
      if (!mounted) return;
      showErrorSnackBar(context, SettingsStrings.of(context).saveFailed);
      return;
    }
    if (mounted) ref.invalidate(settingsRepositoryProvider);
  }

  Future<void> _selectColor({
    required bool primary,
    required String hex,
  }) async {
    setState(() {
      if (primary) {
        _primaryHex = hex;
      } else {
        _backgroundHex = hex;
      }
    });
    await _persist(
      (r) => primary ? r.setPrimaryColorHex(hex) : r.setBackgroundColorHex(hex),
    );
  }

  Future<void> _setBrightness(String brightness) async {
    setState(() => _brightnessName = brightness);
    await _persist((r) => r.setBrightness(brightness));
  }

  Future<void> _setLocale(String localeCode) async {
    setState(() => _localeCode = localeCode);
    await _persist((r) => r.setLocaleCode(localeCode));
  }

  Future<void> _setPowerSaving(PowerSavingMode mode) async {
    setState(() => _powerSavingMode = mode);
    await _persist((r) => r.setPowerSavingMode(mode));
  }

  Future<void> _setReduceAnimations(bool value) async {
    setState(() => _reduceAnimations = value);
    await _persist((r) => r.setReduceAnimations(value));
  }

  Future<void> _setHaptics(bool value) async {
    setState(() => _haptics = value);
    await _persist((r) => r.setHaptics(value));
  }

  Future<void> _setTaskDueTomorrowReminder(bool value) async {
    setState(() => _taskDueTomorrowReminder = value);
    await _persist((r) => r.setTaskDueTomorrowReminder(value));
    try {
      await ref
          .read(alarmRepositoryProvider)
          .rebuildWindow(dueTomorrowEnabled: value);
    } catch (_) {
      // Best-effort reschedule; failures are non-fatal.
    }
  }

  Future<void> _setBiometricLock(bool value) async {
    if (!value) {
      setState(() => _biometricLock = false);
      await _persist((r) => r.setBiometricLock(false));
      return;
    }
    // Verify the system prompt works before enabling, otherwise the user
    // gets stuck on a dead lock screen.
    try {
      final ok = await AppLock.authenticate();
      if (!mounted) return;
      if (!ok) return;
      setState(() => _biometricLock = true);
      await _persist((r) => r.setBiometricLock(true));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(AppLock.describeError(e))));
    }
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

  Future<void> _setStreamEnabled(bool value) async {
    setState(() => _streamEnabled = value);
    await _persist((r) => r.setStreamEnabled(value));
  }

  Future<void> _setDynamicColor(bool value) async {
    if (!AppPlatform.isAndroid) return;
    setState(() => _dynamicColor = value);
    await _persist((r) => r.setDynamicColor(value));
  }

  Future<void> _setDensity(String density) async {
    setState(() => _uiDensity = density);
    await _persist((r) => r.setUiDensity(density));
  }

  Future<void> _setTime24h(bool value) async {
    setState(() => _time24h = value);
    await _persist((r) => r.setTime24h(value));
  }

  Future<void> _setWeekStart(int weekday) async {
    setState(() => _weekStart = weekday);
    await _persist((r) => r.setWeekStart(weekday));
  }

  Future<void> _setFocusDnd(bool value) async {
    if (!AppPlatform.isAndroid) return;
    if (value && !await SystemLauncher.hasDndAccess) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        SettingsStrings.of(context).dndAccessMessage,
        icon: Icons.do_not_disturb_on_outlined,
      );
      await SystemLauncher.openDndSettings();
      return;
    }
    setState(() => _focusDnd = value);
    await _persist((r) => r.setFocusDnd(value));
  }

  Future<void> _openNavOrder() async {
    final repo = _repo;
    if (repo == null) return;
    await showNavOrderSheet(
      context,
      repo,
      onSaved: () => ref.invalidate(settingsRepositoryProvider),
    );
  }

  bool _sectionMatches(String title, String keywords) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '$title $keywords'.toLowerCase().contains(q);
  }

  bool _advancedMatches(SettingsStrings strings) {
    final q = _query.trim();
    if (q.isEmpty) return false;
    return _sectionMatches(
          strings.appearanceTitle,
          'custom accent background hex dynamic color power saving language '
          'english portuguese',
        ) ||
        _sectionMatches(
          strings.shortcutsTitle,
          'shortcuts keyboard keys desktop web search new escape arrows',
        ) ||
        _sectionMatches(
          strings.streamTitle,
          'stream timeline opt in more sidebar',
        ) ||
        _sectionMatches(
          strings.navigationTitle,
          'navigation reorder order primary destinations today tasks calendar '
          'habits focus',
        ) ||
        _sectionMatches(strings.dataTitle, 'home widgets launcher') ||
        _sectionMatches(
          strings.aboutTitle,
          'about privacy licenses open source version local first',
        );
  }

  void _openAdvanced() {
    setState(() => _showAdvanced = true);
  }

  void _closeAdvanced() {
    setState(() {
      _showAdvanced = false;
      _query = '';
    });
  }

  bool _mainMatches(SettingsStrings strings) {
    return _sectionMatches(
          strings.accountSyncTitle,
          'account google microsoft sign in sync reconnect interval last sync '
          'issues calendar calendars lists tasks',
        ) ||
        _sectionMatches(
          strings.notificationsTitle,
          'notifications permission alarm exact due tomorrow dnd do not disturb '
          'reminder web ios',
        ) ||
        _sectionMatches(
          strings.appearanceTitle,
          'appearance theme brightness dark light amoled true black system accent '
          'color density compact reduce motion haptics',
        ) ||
        _sectionMatches(
          strings.timeTitle,
          'time week start monday sunday clock 24 hour 12 hour format',
        ) ||
        _sectionMatches(
          strings.securityTitle,
          'security biometric lock fingerprint face unlock',
        ) ||
        _sectionMatches(strings.dataTitle, 'data backup export restore');
  }

  @override
  Widget build(BuildContext context) {
    final strings = SettingsStrings.of(context);
    final showAdvanced =
        _showAdvanced ||
        (_query.trim().isNotEmpty &&
            _advancedMatches(strings) &&
            !_mainMatches(strings));
    if (_loading) {
      return AppPage(
        header: _settingsHeader(this, strings, showAdvanced: showAdvanced),
        child: ListView(children: const <Widget>[AppSkeletonList(rows: 6)]),
      );
    }
    if (_failed || _repo == null) {
      return AppPage(
        header: _settingsHeader(this, strings, showAdvanced: showAdvanced),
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
      header: _settingsHeader(this, strings, showAdvanced: showAdvanced),
      child: _settingsBody(
        this,
        strings,
        needsReconnect: needsReconnect,
        showAdvanced: showAdvanced,
      ),
    );
  }
}
