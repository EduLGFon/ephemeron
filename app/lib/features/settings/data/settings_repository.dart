import 'package:shared_preferences/shared_preferences.dart';

enum PowerSavingMode { auto, on, off }

class SettingsRepository {
  SettingsRepository(this._prefs);
  final SharedPreferences _prefs;

  /// Default section order: Calendar, Tasks, Notes, Habits, Focus,
  /// Countdowns, Matrix. Kept for the legacy settings screen until it is
  /// replaced; the new shell reads [navOrderV2].
  static const List<int> defaultNavOrder = <int>[0, 1, 6, 3, 5, 4, 2];

  static const int _minNavId = 0;
  static const int _maxNavId = 8;

  /// Default destination order. The adaptive shell splits this into visible
  /// bar slots and the More sheet overflow.
  static const List<int> defaultNavOrderV2 = <int>[0, 1, 2, 3, 4, 5, 6, 7, 8];

  static const _kPrimary = 'settings.primaryColor';
  static const _kBackground = 'settings.backgroundColor';
  static const _kBrightness = 'settings.brightness';
  static const _kNavOrder = 'settings.navOrder';
  static const _kNavOrderV2 = 'settings.navOrderV2';
  static const _kStreamEnabled = 'settings.streamEnabled';
  static const _kOnenoteSyncEnabled = 'settings.onenoteSyncEnabled';
  static const _kCloudBackupEnabled = 'settings.cloudBackupEnabled';
  static const _kDynamicColor = 'settings.dynamicColor';
  static const _kUiDensity = 'settings.uiDensity';
  static const _kTime24h = 'settings.time24h';
  static const _kPower = 'settings.powerSaving';
  static const _kReduceAnim = 'settings.reduceAnimations';
  static const _kHaptics = 'settings.haptics';
  static const _kOnboarded = 'settings.onboarded';
  static const _kLocale = 'settings.locale';

  String? get primaryColorHex => _prefs.getString(_kPrimary);
  Future<void> setPrimaryColorHex(String v) => _prefs.setString(_kPrimary, v);

  String? get backgroundColorHex => _prefs.getString(_kBackground);
  Future<void> setBackgroundColorHex(String v) =>
      _prefs.setString(_kBackground, v);

  String get brightness => _prefs.getString(_kBrightness) ?? 'light';
  Future<void> setBrightness(String v) => _prefs.setString(_kBrightness, v);

  List<int> get navOrder {
    final raw = _prefs.getStringList(_kNavOrder);
    if (raw == null) return defaultNavOrder;
    return raw.map(int.parse).toList();
  }

  Future<void> setNavOrder(List<int> order) =>
      _prefs.setStringList(_kNavOrder, order.map((e) => e.toString()).toList());

  /// Destination ids (0..8) in the order the shell shows them.
  ///
  /// Stored values are normalized on read: unknown ids and duplicates are
  /// dropped, and every destination that is missing is appended in canonical
  /// order. A valid stored order is always returned.
  List<int> get navOrderV2 {
    final raw = _prefs.getStringList(_kNavOrderV2);
    if (raw == null) return defaultNavOrderV2;
    final seen = <int>{};
    final out = <int>[];
    for (final value in raw) {
      final id = int.tryParse(value.trim());
      if (id == null || id < _minNavId || id > _maxNavId || !seen.add(id)) {
        continue;
      }
      out.add(id);
    }
    for (final id in defaultNavOrderV2) {
      if (seen.add(id)) out.add(id);
    }
    return out;
  }

  Future<void> setNavOrderV2(List<int> order) => _prefs.setStringList(
    _kNavOrderV2,
    order.map((e) => e.toString()).toList(),
  );

  /// Stream is opt-in. Hidden from navigation until the user enables it.
  bool get streamEnabled => _prefs.getBool(_kStreamEnabled) ?? false;
  Future<void> setStreamEnabled(bool v) => _prefs.setBool(_kStreamEnabled, v);

  /// OneNote note sync. Enabled by default per owner decision; sync still
  /// requires a signed-in Microsoft account with Notes.ReadWrite consent.
  bool get onenoteSyncEnabled => _prefs.getBool(_kOnenoteSyncEnabled) ?? true;
  Future<void> setOnenoteSyncEnabled(bool v) =>
      _prefs.setBool(_kOnenoteSyncEnabled, v);

  /// Cloud backup upload (Drive/OneDrive). Auto-enabled when an account is
  /// connected: an unset preference follows account connection, while an
  /// explicit false always wins (the user turned it off) and an explicit true
  /// stays on even if no account is currently connected.
  bool? get cloudBackupPreference => _prefs.getBool(_kCloudBackupEnabled);
  Future<void> setCloudBackupEnabled(bool v) =>
      _prefs.setBool(_kCloudBackupEnabled, v);

  /// Remote snapshot (`remoteId@modifiedUtcMs`) the user was already told
  /// about, so the same newer-backup notice is not repeated on every sync.
  static const _kCloudBackupPrompted = 'cloudBackup.promptedSnapshot';
  String? get cloudBackupPromptedSnapshot =>
      _prefs.getString(_kCloudBackupPrompted);
  Future<void> setCloudBackupPromptedSnapshot(String? v) => v == null
      ? _prefs.remove(_kCloudBackupPrompted)
      : _prefs.setString(_kCloudBackupPrompted, v);

  /// Follow the Android system accent when available.
  bool get dynamicColor => _prefs.getBool(_kDynamicColor) ?? false;
  Future<void> setDynamicColor(bool v) => _prefs.setBool(_kDynamicColor, v);

  /// `comfortable` or `compact`; anything else falls back to comfortable.
  String get uiDensity =>
      _prefs.getString(_kUiDensity) == 'compact' ? 'compact' : 'comfortable';
  Future<void> setUiDensity(String v) =>
      _prefs.setString(_kUiDensity, v == 'compact' ? 'compact' : 'comfortable');

  /// 24-hour clock display. Defaults to true to preserve prior behavior.
  bool get time24h => _prefs.getBool(_kTime24h) ?? true;
  Future<void> setTime24h(bool v) => _prefs.setBool(_kTime24h, v);

  PowerSavingMode get powerSavingMode {
    final v = _prefs.getString(_kPower) ?? 'auto';
    return PowerSavingMode.values.firstWhere(
      (e) => e.name == v,
      orElse: () => PowerSavingMode.auto,
    );
  }

  Future<void> setPowerSavingMode(PowerSavingMode m) =>
      _prefs.setString(_kPower, m.name);

  bool get reduceAnimations => _prefs.getBool(_kReduceAnim) ?? false;
  Future<void> setReduceAnimations(bool v) => _prefs.setBool(_kReduceAnim, v);

  bool get haptics => _prefs.getBool(_kHaptics) ?? true;
  Future<void> setHaptics(bool v) => _prefs.setBool(_kHaptics, v);

  bool get onboarded => _prefs.getBool(_kOnboarded) ?? false;
  Future<void> setOnboarded() => _prefs.setBool(_kOnboarded, true);

  /// 'system', 'en' or 'pt'.
  String get localeCode => _prefs.getString(_kLocale) ?? 'system';
  Future<void> setLocaleCode(String v) => _prefs.setString(_kLocale, v);

  static const _kLastTab = 'session.lastTab';
  int get lastTabIndex => _prefs.getInt(_kLastTab) ?? 0;
  Future<void> setLastTabIndex(int v) => _prefs.setInt(_kLastTab, v);

  /// Navigation schema version. 0/1 are the legacy `/tabN` order; 2 is the
  /// Today-first branch order.
  static const _kNavVersion = 'session.navVersion';
  int get navVersion => _prefs.getInt(_kNavVersion) ?? 0;
  Future<void> setNavVersion(int v) => _prefs.setInt(_kNavVersion, v);

  /// Last top-level route for session restore (`/tab0`..`/tab6`,
  /// `/search`, `/settings`, `/alarm-settings`, `note:<id>`).
  static const _kLastRoute = 'session.lastRoute';
  String? get lastRoute => _prefs.getString(_kLastRoute);
  Future<void> setLastRoute(String? v) =>
      v == null ? _prefs.remove(_kLastRoute) : _prefs.setString(_kLastRoute, v);

  /// Open sheet/modal descriptor persisted across restarts so unsaved
  /// work is never lost. Values like `quick_add`, `task_new`,
  /// `task:[id]`, `event_new`, `event:[id]`, `event_details:[id]`,
  /// `habit_new`, `habit:[id]`, `countdown_new`, `countdown:[id]`,
  /// `note:[id]`. Null means no sheet was open.
  static const _kOpenSheet = 'session.openSheet';
  static const _kOpenSheetAt = 'session.openSheetAtMs';
  String? get openSheet => _prefs.getString(_kOpenSheet);
  int? get openSheetAtMs => _prefs.getInt(_kOpenSheetAt);
  Future<void> setOpenSheet(String? type) async {
    if (type == null) {
      await _prefs.remove(_kOpenSheet);
      await _prefs.remove(_kOpenSheetAt);
    } else {
      await _prefs.setString(_kOpenSheet, type);
      await _prefs.setInt(
        _kOpenSheetAt,
        DateTime.now().toUtc().millisecondsSinceEpoch,
      );
    }
  }

  static const _kCalAnchor = 'calendar.anchorMs';
  int? get calendarAnchorMs => _prefs.getInt(_kCalAnchor);
  Future<void> setCalendarAnchorMs(int v) => _prefs.setInt(_kCalAnchor, v);

  static const _kCalDayCount = 'calendar.dayCount';
  int get calendarDayCount => _prefs.getInt(_kCalDayCount) ?? 1;
  Future<void> setCalendarDayCount(int v) => _prefs.setInt(_kCalDayCount, v);

  /// Manual timeline zoom multiplier (auto-fit is separate). One global value
  /// shared by day and multi-day views; view switches do not reset it.
  static const _kTimelineScale = 'calendar.timelineScale';
  double get timelineScale {
    final v = _prefs.getDouble(_kTimelineScale);
    if (v == null || v < 0) return 1.0;
    return v.clamp(0.5, 3.0);
  }

  Future<void> setTimelineScale(double v) {
    final safe = (v < 0) ? 1.0 : v.clamp(0.5, 3.0);
    return _prefs.setDouble(_kTimelineScale, safe);
  }

  /// Vertical scroll offset of the timeline, in logical pixels. Clamped to
  /// the available extent on restore.
  static const _kTimelineScrollOffset = 'calendar.timelineScrollOffset';
  double get timelineScrollOffset {
    final v = _prefs.getDouble(_kTimelineScrollOffset);
    if (v == null || v < 0) return 0.0;
    return v;
  }

  Future<void> setTimelineScrollOffset(double v) {
    final safe = v < 0 ? 0.0 : v;
    return _prefs.setDouble(_kTimelineScrollOffset, safe);
  }

  static const _kTaskList = 'tasks.selectedList';
  String? get selectedTaskListId => _prefs.getString(_kTaskList);
  Future<void> setSelectedTaskListId(String? v) =>
      v == null ? _prefs.remove(_kTaskList) : _prefs.setString(_kTaskList, v);

  /// Task sort mode name: custom, name, created or due (default due).
  static const _kTaskSort = 'tasks.sort';
  String get taskSort => _prefs.getString(_kTaskSort) ?? 'due';
  Future<void> setTaskSort(String v) => _prefs.setString(_kTaskSort, v);

  /// Task-list sort mode name: custom, name or created (default custom).
  static const _kTaskListSort = 'lists.sort';
  String get taskListSort => _prefs.getString(_kTaskListSort) ?? 'custom';
  Future<void> setTaskListSort(String v) => _prefs.setString(_kTaskListSort, v);

  /// Matrix board grouping: 'auto' (default) or 'priority'.
  static const _kMatrixMode = 'matrix.mode';
  String get matrixMode => _prefs.getString(_kMatrixMode) ?? 'auto';
  Future<void> setMatrixMode(String v) => _prefs.setString(_kMatrixMode, v);

  static const _kNotesFolder = 'notes.selectedFolder';
  String? get selectedNotesFolderId => _prefs.getString(_kNotesFolder);
  Future<void> setSelectedNotesFolderId(String? v) => v == null
      ? _prefs.remove(_kNotesFolder)
      : _prefs.setString(_kNotesFolder, v);

  static const _kSearchQuery = 'search.query';
  String get searchQuery => _prefs.getString(_kSearchQuery) ?? '';
  Future<void> setSearchQuery(String v) => _prefs.setString(_kSearchQuery, v);

  static const _kSearchScope = 'search.scope';
  String get searchScope => _prefs.getString(_kSearchScope) ?? 'all';
  Future<void> setSearchScope(String v) => _prefs.setString(_kSearchScope, v);

  /// Focus start-view options (lightweight, prefs not drafts).
  static const _kFocusMin = 'focus.setupMin';
  static const _kBreakMin = 'focus.breakMin';
  static const _kFocusIsBreak = 'focus.isBreak';
  static const _kFocusTask = 'focus.taskId';
  static const _kFocusHabit = 'focus.habitId';
  int get focusSetupMin => _prefs.getInt(_kFocusMin) ?? 25;
  int get focusBreakMin => _prefs.getInt(_kBreakMin) ?? 5;
  bool get focusIsBreak => _prefs.getBool(_kFocusIsBreak) ?? false;
  String? get focusTaskId => _prefs.getString(_kFocusTask);
  String? get focusHabitId => _prefs.getString(_kFocusHabit);
  Future<void> setFocusSetup({
    int? focusMin,
    int? breakMin,
    bool? isBreak,
    String? Function()? taskId,
    String? Function()? habitId,
  }) async {
    if (focusMin != null) await _prefs.setInt(_kFocusMin, focusMin);
    if (breakMin != null) await _prefs.setInt(_kBreakMin, breakMin);
    if (isBreak != null) await _prefs.setBool(_kFocusIsBreak, isBreak);
    if (taskId != null) {
      final v = taskId();
      if (v == null) {
        await _prefs.remove(_kFocusTask);
      } else {
        await _prefs.setString(_kFocusTask, v);
      }
    }
    if (habitId != null) {
      final v = habitId();
      if (v == null) {
        await _prefs.remove(_kFocusHabit);
      } else {
        await _prefs.setString(_kFocusHabit, v);
      }
    }
  }

  static const _kCalView = 'calendar.view';
  String get calendarView => _prefs.getString(_kCalView) ?? 'month';
  Future<void> setCalendarView(String v) => _prefs.setString(_kCalView, v);

  /// Whether habits show on all-day calendar surfaces (month grid, agenda,
  /// all-day strip). Defaults to true to preserve prior behavior.
  static const _kShowHabitsAllDay = 'calendar.showHabitsInAllDayViews';
  bool get showHabitsInAllDayViews =>
      _prefs.getBool(_kShowHabitsAllDay) ?? true;
  Future<void> setShowHabitsInAllDayViews(bool v) =>
      _prefs.setBool(_kShowHabitsAllDay, v);

  /// First day of week used when the user has never chosen one.
  ///
  /// Sunday matches the calendar's default layout; Monday stays available as
  /// an explicit choice in Settings.
  static const int defaultWeekStart = DateTime.sunday;

  static const _kWeekStart = 'calendar.weekStart';
  int get weekStart => _prefs.getInt(_kWeekStart) ?? defaultWeekStart;
  Future<void> setWeekStart(int v) => _prefs.setInt(_kWeekStart, v);

  static const _kDefaultCal = 'calendar.defaultId';
  String? get defaultCalendarId => _prefs.getString(_kDefaultCal);
  Future<void> setDefaultCalendarId(String v) =>
      _prefs.setString(_kDefaultCal, v);

  static const _kDefaultDur = 'calendar.defaultDurationMin';
  int get defaultDurationMin => _prefs.getInt(_kDefaultDur) ?? 60;
  Future<void> setDefaultDurationMin(int v) => _prefs.setInt(_kDefaultDur, v);

  /// Google auto-sync interval in minutes. 0 means disabled.
  static const _kSyncInterval = 'sync.intervalMin';
  int get syncIntervalMin => _prefs.getInt(_kSyncInterval) ?? 30;
  Future<void> setSyncIntervalMin(int v) => _prefs.setInt(_kSyncInterval, v);

  /// True when the last Google sync needed renewed permission. Persisted so
  /// the global banner survives a restart. Never stores an account email.
  static const _kGoogleReconnectNeeded = 'sync.googleReconnectNeeded';
  bool get googleReconnectNeeded =>
      _prefs.getBool(_kGoogleReconnectNeeded) ?? false;
  Future<void> setGoogleReconnectNeeded(bool v) =>
      _prefs.setBool(_kGoogleReconnectNeeded, v);

  /// Focus: enable alarms-only DND while a session runs (Android only,
  /// needs notification-policy access granted in system settings).
  static const _kFocusDnd = 'focus.dnd';
  bool get focusDnd => _prefs.getBool(_kFocusDnd) ?? false;
  Future<void> setFocusDnd(bool v) => _prefs.setBool(_kFocusDnd, v);

  /// Microsoft provider auto-sync interval in minutes. 0 means manual.
  static const _kMicrosoftSyncInterval = 'sync.microsoftIntervalMin';
  int get microsoftSyncIntervalMin =>
      _prefs.getInt(_kMicrosoftSyncInterval) ?? 30;
  Future<void> setMicrosoftSyncIntervalMin(int v) =>
      _prefs.setInt(_kMicrosoftSyncInterval, v);

  /// Optional biometric app lock (PLAN 8.4). Gate only, no datasegregation change.
  static const _kBiometricLock = 'security.biometricLock';
  static const _kTaskDueTomorrow = 'alarms.taskDueTomorrowReminder';
  bool get biometricLock => _prefs.getBool(_kBiometricLock) ?? false;
  Future<void> setBiometricLock(bool v) => _prefs.setBool(_kBiometricLock, v);

  bool get taskDueTomorrowReminder => _prefs.getBool(_kTaskDueTomorrow) ?? true;
  Future<void> setTaskDueTomorrowReminder(bool v) =>
      _prefs.setBool(_kTaskDueTomorrow, v);

  // Remembers the last confirmed date/time per picker option so editors can
  // reopen at the user's previous choice when the field is unset.
  String _pk(String key, String kind) => 'picker.$key.$kind';
  String? getPickerDate(String key) => _prefs.getString(_pk(key, 'date'));
  Future<void> setPickerDate(String key, String ymd) =>
      _prefs.setString(_pk(key, 'date'), ymd);
  String? getPickerTime(String key) => _prefs.getString(_pk(key, 'time'));
  Future<void> setPickerTime(String key, String hhmm) =>
      _prefs.setString(_pk(key, 'time'), hhmm);
  String? getPickerDateTime(String key) => _prefs.getString(_pk(key, 'dt'));
  Future<void> setPickerDateTime(String key, String iso) =>
      _prefs.setString(_pk(key, 'dt'), iso);

  /// Last successful Google sync, for title freshness + scheduling.
  static const _kLastGoogleSync = 'sync.lastGoogleSyncAtMs';
  DateTime? get lastGoogleSyncAt {
    final ms = _prefs.getInt(_kLastGoogleSync);
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  Future<void> setLastGoogleSyncAt(DateTime? v) => v == null
      ? _prefs.remove(_kLastGoogleSync)
      : _prefs.setInt(_kLastGoogleSync, v.toUtc().millisecondsSinceEpoch);
}
