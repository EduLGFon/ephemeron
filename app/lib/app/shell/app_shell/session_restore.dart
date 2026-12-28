part of '../app_shell.dart';

/// Mirrors `SettingsRepository`'s private `session.lastTab` key. Presence
/// distinguishes a fresh install (never selected a tab) from a persisted
/// branch 0 (Calendar), which shares the repository's numeric default.
const String _lastTabPrefKey = 'session.lastTab';

extension _AppShellSessionRestore on _AppShellState {
  Future<void> _restoreSession() async {
    try {
      String? startupWidgetAction;
      try {
        startupWidgetAction = await _startupWidgetActionFuture;
      } catch (_) {}
      int? startupRingRequest;
      try {
        startupRingRequest = await _startupRingRequestFuture;
      } catch (_) {}
      if (!mounted) return;
      final widgetOverridesRestore = widgetActionOverridesRestore(
        startupWidgetAction,
      );
      final widgetOverridesCalendar = widgetActionTargetsCalendar(
        startupWidgetAction,
      );
      if (startupWidgetAction != null) {
        _pendingWidgetAction = startupWidgetAction;
      }
      final repo = await ref.read(settingsRepositoryProvider.future);
      if (!mounted) return;
      // Last tab. A widget tap that targets the calendar wins over restore.
      if (!widgetOverridesCalendar) {
        // A missing `session.lastTab` means a fresh install: keep the
        // router's Today landing page. Existing users migrate their legacy
        // index to the new branch order, then restore the persisted branch.
        // Retired legacy tab 7 and out-of-range stored ids fall back to
        // Today.
        final hasLastTab = (await SharedPreferences.getInstance()).containsKey(
          _lastTabPrefKey,
        );
        final version = repo.navVersion;
        if (hasLastTab) {
          final raw = repo.lastTabIndex;
          final branch = version < 2
              ? (raw < 0 || raw >= AppDestination.legacyTabBranches.length
                    ? AppDestination.today.branch
                    : AppDestination.legacyTabBranches[raw])
              : (raw < 0 || raw >= AppDestination.all.length
                    ? AppDestination.today.branch
                    : raw);
          if (version < 2) {
            await repo.setNavVersion(2);
            await repo.setLastTabIndex(branch);
          }
          if (branch != widget.navigationShell.currentIndex) {
            widget.navigationShell.goBranch(branch);
          }
        } else if (version < 2) {
          // Mark fresh installs as the new schema so their first persisted
          // branch is never interpreted as a legacy `/tabN` index.
          await repo.setNavVersion(2);
        }
      }
      // Calendar view + anchor + day count. This is the only restore step
      // the calendar needs before its first cache build.
      if (!widgetOverridesCalendar) {
        try {
          final view = CalendarViewKind.values.firstWhere(
            (v) => v.name == repo.calendarView,
            orElse: () => CalendarViewKind.month,
          );
          final anchorMs = repo.calendarAnchorMs;
          final anchor = anchorMs == null
              ? DateTime.now()
              : DateTime.fromMillisecondsSinceEpoch(
                  anchorMs,
                  isUtc: true,
                ).toLocal();
          final window = CalendarWindow(
            anchor: anchor,
            view: view,
            dayCount: repo.calendarDayCount,
          );
          ref
              .read(calendarStateProvider.notifier)
              .restore(
                view,
                calendarAnchorShowingToday(window, DateTime.now()),
                dayCount: repo.calendarDayCount,
              );
        } catch (_) {}
      }
      ref.read(initialRestoreDoneProvider.notifier).markDone();
      // Drop expired drafts from previous sessions. Not needed for the
      // first calendar frame, so it runs after the restore flag is set.
      try {
        await ref.read(draftStoreProvider).clearExpired();
      } catch (_) {}
      if (!mounted) return;
      // Task list + notes folder + search filters.
      try {
        ref
            .read(selectedTaskListProvider.notifier)
            .select(repo.selectedTaskListId);
      } catch (_) {}
      try {
        ref
            .read(selectedFolderProvider.notifier)
            .select(repo.selectedNotesFolderId);
      } catch (_) {}
      try {
        if (repo.searchQuery.isNotEmpty) {
          ref.read(searchQueryProvider.notifier).set(repo.searchQuery);
        }
        final scope = SearchScope.values.firstWhere(
          (s) => s.name == repo.searchScope,
          orElse: () => SearchScope.all,
        );
        ref.read(searchScopeProvider.notifier).set(scope);
      } catch (_) {}
      // Restore a previous Google sign-in so sync works after restart.
      await _restoreGoogleSession();
      if (!mounted) return;
      // A widget tap or a pending alarm ring requested explicit navigation;
      // do not push restored routes or reopen sheets over it.
      final ringPending =
          startupRingRequest != null ||
          _incomingRingCode != null ||
          ref.read(activeRingRequestProvider) != null;
      if (!widgetOverridesRestore && !ringPending) {
        // Pushed routes (search/settings) recorded before the kill. Legacy
        // `/tabN` routes are normalized to the new branch paths first.
        var route = repo.lastRoute;
        final legacy = route == null
            ? null
            : RegExp(r'^/tab([0-7])$').firstMatch(route);
        if (legacy != null) {
          final oldIndex = int.parse(legacy.group(1)!);
          final branch = oldIndex >= AppDestination.legacyTabBranches.length
              ? AppDestination.today.branch
              : AppDestination.legacyTabBranches[oldIndex];
          route = AppDestination.pathForBranch(branch);
          await repo.setLastRoute(route);
        }
        if (route == '/search' ||
            route == '/settings' ||
            route == '/alarm-settings') {
          final target = route!;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            try {
              GoRouter.of(context).push(target);
            } catch (_) {}
          });
        } else if (route != null && route.startsWith('note:')) {
          // Note editors reopen through the openSheet path below.
        }
        // Reopen the sheet/modal that was open at kill time.
        final sheet = repo.openSheet;
        if (sheet != null && sheet.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _maybeReopenSheet(sheet);
          });
        }
      }
    } catch (_) {
      // Best-effort: restore must never block startup.
      ref.read(initialRestoreDoneProvider.notifier).markDone();
      try {
        await _restoreGoogleSession();
      } catch (_) {}
    }
  }

  Future<void> _restoreGoogleSession() async {
    try {
      await ref.read(googleAccountProvider.notifier).restore();
    } catch (_) {
      // Keep startup alive; unavailable auth leaves the list untouched.
    }
    if (!mounted) return;
    final existing = ref.read(googleReconsentAccountsProvider);
    final needsReconnect = ref
        .read(googleAuthProvider)
        .accountsNeedingReconnect;
    final merged = normalizeAccountEmails([...existing, ...needsReconnect]);
    if (merged.isEmpty) {
      // A clean restore must not leave a stale banner or persisted flag.
      ref.read(googleReconsentAccountsProvider.notifier).set(const []);
      await ref.read(googleReconnectNeededProvider.notifier).set(false);
      return;
    }
    ref.read(googleReconsentAccountsProvider.notifier).set(merged);
    // The persisted flag is non-personal; account emails stay in memory.
    unawaited(ref.read(googleReconnectNeededProvider.notifier).set(true));
  }
}
