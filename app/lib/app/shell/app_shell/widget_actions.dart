part of '../app_shell.dart';

enum WidgetTabTarget { matrix, habits, tasks }

/// Parses home-widget actions that switch the shell to a top-level tab.
/// Returns null for unrelated actions.
WidgetTabTarget? parseWidgetTabAction(String? action) {
  if (action == null || action.isEmpty) return null;
  if (action == 'matrix' || action.startsWith('matrix/')) {
    return WidgetTabTarget.matrix;
  }
  if (action == 'habits' || action.startsWith('habit/')) {
    return WidgetTabTarget.habits;
  }
  if (action == 'tasks') return WidgetTabTarget.tasks;
  return null;
}

DateTime? _parseMonthWidgetDay(String raw) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final year = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  final day = int.parse(m.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt;
}

extension _AppShellWidgetActions on _AppShellState {
  /// Shows the alarm ring screen for [requestCode] only when its
  /// alarms_index row is actually firing. Sets the active request so the
  /// screen loads the right row, and pushes /ring at most once even when the
  /// cold-start consume and warm event race.
  Future<void> _handleRingRequest(int requestCode) async {
    if (!mounted || _ringPushPending) return;
    _ringPushPending = true;
    var pushScheduled = false;
    try {
      final row = await ref
          .read(alarmRepositoryProvider)
          .byRequestCode(requestCode);
      if (!mounted || !canOpenRingScreen(row?.state)) return;
      ref.read(activeRingRequestProvider.notifier).set(requestCode);
      if (GoRouter.of(context).state.uri.path == '/ring') return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ringPushPending = false;
        if (!mounted) return;
        final router = GoRouter.of(context);
        if (router.state.uri.path == '/ring') return;
        try {
          router.push('/ring');
          if (router.state.uri.path != '/ring') {
            ref.read(activeRingRequestProvider.notifier).clear();
          }
        } catch (_) {
          ref.read(activeRingRequestProvider.notifier).clear();
        }
      });
      pushScheduled = true;
      // addPostFrameCallback alone does not schedule a frame; make sure the
      // ring screen is pushed even when startup settles after the first frame.
      WidgetsBinding.instance.scheduleFrame();
    } catch (_) {
      // Reject unknown or unverifiable requests silently. The lock gate and
      // routing stay untouched.
      ref.read(activeRingRequestProvider.notifier).clear();
    } finally {
      if (!pushScheduled) _ringPushPending = false;
    }
  }

  /// Opens quick add prefilled with shared text, jumps to the tab
  /// requested by a launcher shortcut, or routes a home-widget tap.
  /// No-ops on other platforms.
  Future<void> _handleIntents() async {
    if (!mounted) return;
    final shared = await SystemLauncher.consumeSharedText();
    if (shared != null && shared.trim().isNotEmpty && mounted) {
      ref.read(quickCreateRequestProvider.notifier).state = QuickCreateRequest(
        kind: QuickAddKind.task,
        initialTitle: shared.trim(),
        parseInitialTitle: true,
        mode: QuickCreateMode.create,
      );
    }
    if (!mounted) return;
    final action = await SystemLauncher.consumeLaunchAction();
    if (action != null && mounted) {
      switch (action) {
        case 'new_task':
          ref.read(quickCreatePillRequestProvider.notifier).state++;
        case 'new_event':
          ref
              .read(quickCreateRequestProvider.notifier)
              .state = QuickCreateRequest(
            kind: QuickAddKind.event,
            initialDate: DateTime.now(),
            initialStart: DateTime.now(),
            mode: QuickCreateMode.create,
          );
          _onTabSelected(AppDestination.calendar.branch);
        case 'start_focus':
          _onTabSelected(AppDestination.focus.branch);
        case 'focus_start_break':
        case 'focus_start_focus':
          ref
              .read(pendingFocusNextProvider.notifier)
              .set(action == 'focus_start_break' ? 'break' : 'focus');
          _onTabSelected(AppDestination.focus.branch);
      }
    }
    if (!mounted) return;
    await _handleWidgetAction();
  }

  /// Routes a home-widget tap (new_task/search/week day/prev/next). Called
  /// on startup and on resume so taps work whether the app was closed or
  /// already open. Previous/next shifts the persisted widget anchor by one
  /// visible span and re-renders the widget in the foreground (the native
  /// provider cannot re-render the Flutter image on its own), then opens
  /// the calendar on the new range.
  Future<void> _handleWidgetAction([String? pendingAction]) async {
    if (!mounted) return;
    final widgetAction =
        pendingAction ??
        _pendingWidgetAction ??
        await SystemLauncher.consumeWidgetAction();
    if (pendingAction == null) _pendingWidgetAction = null;
    debugPrint('[widget] action=$widgetAction mounted=$mounted');
    if (widgetAction == null || !mounted) return;
    if (_handlingWidgetAction) return;
    if (_handledWidgetAction == widgetAction && pendingAction == null) return;
    _handlingWidgetAction = true;
    _handledWidgetAction = widgetAction;
    try {
      if (widgetAction == 'new_task') {
        ref.read(quickCreatePillRequestProvider.notifier).state++;
        return;
      } else if (widgetAction == 'search') {
        GoRouter.of(context).push('/search');
        try {
          final repo = await ref.read(settingsRepositoryProvider.future);
          await repo.setLastRoute('/search');
        } catch (_) {}
        return;
      } else if (widgetAction == 'focus_start_break' ||
          widgetAction == 'focus_start_focus') {
        ref
            .read(pendingFocusNextProvider.notifier)
            .set(widgetAction == 'focus_start_break' ? 'break' : 'focus');
        _onTabSelected(AppDestination.focus.branch);
        return;
      }
      final tab = parseWidgetTabAction(widgetAction);
      if (tab != null) {
        switch (tab) {
          case WidgetTabTarget.matrix:
            _onTabSelected(AppDestination.matrix.branch);
          case WidgetTabTarget.habits:
            _onTabSelected(AppDestination.habits.branch);
          case WidgetTabTarget.tasks:
            _onTabSelected(AppDestination.tasks.branch);
        }
        return;
      }
      if (widgetAction == 'month' || widgetAction == 'month/today') {
        await _openWeekCalendar(DateTime.now());
        return;
      }
      if (widgetAction.startsWith('month/')) {
        if (widgetAction == 'month/prev' || widgetAction == 'month/next') {
          final direction = widgetAction == 'month/next' ? 1 : -1;
          try {
            final shifted = await ref
                .read(homeWidgetDataBinderProvider)
                .shiftMonthWidgetAnchor(direction);
            debugPrint('[widget] shifted month=$shifted dir=$direction');
            if (mounted) await _openWeekCalendar(shifted);
          } catch (e) {
            debugPrint('[widget] shift month failed: $e');
          }
          return;
        }
        const dayPrefix = 'month/day/';
        if (widgetAction.startsWith(dayPrefix)) {
          final day = _parseMonthWidgetDay(
            widgetAction.substring(dayPrefix.length),
          );
          if (day != null) {
            await _openWeekCalendar(day);
          }
          return;
        }
        return;
      }
      final tap = parseWeekWidgetAction(widgetAction);
      debugPrint('[widget] parsed nav=${tap?.nav} day=${tap?.day}');
      if (tap == null) return;
      switch (tap.nav) {
        case WeekWidgetNav.today:
          await _openWeekCalendar(DateTime.now());
        case WeekWidgetNav.day:
          await _openWeekCalendar(tap.day ?? DateTime.now());
        case WeekWidgetNav.prev:
          try {
            final shifted = await ref
                .read(homeWidgetDataBinderProvider)
                .shiftWeekWidgetAnchor(-1);
            debugPrint('[widget] shifted prev=$shifted');
            if (mounted) await _openWeekCalendar(shifted);
          } catch (e) {
            debugPrint('[widget] shift prev failed: $e');
          }
        case WeekWidgetNav.next:
          try {
            final shifted = await ref
                .read(homeWidgetDataBinderProvider)
                .shiftWeekWidgetAnchor(1);
            debugPrint('[widget] shifted next=$shifted');
            if (mounted) await _openWeekCalendar(shifted);
          } catch (e) {
            debugPrint('[widget] shift next failed: $e');
          }
      }
    } finally {
      _handlingWidgetAction = false;
      // Allow the same logical action string later (e.g. repeated taps
      // across separate resume events) once this handling completes.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handledWidgetAction = null;
      });
    }
  }

  /// Opens the app on the seven-day timeline containing [day], anchored at
  /// the configured first day of the week.
  Future<void> _openWeekCalendar(DateTime day) async {
    if (!mounted) return;
    await _onTabSelected(AppDestination.calendar.branch);
    if (!mounted) return;
    var firstDay = DateTime.monday;
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      firstDay = repo.weekStart;
    } catch (_) {}
    final start = weekStartFor(day, weekStartDay: firstDay);
    final notifier = ref.read(calendarStateProvider.notifier);
    notifier.goTo(start);
    notifier.setView(CalendarViewKind.multiDay, dayCount: 7);
  }
}
