part of '../settings_screen.dart';

List<Widget> _accountSyncSection(
  BuildContext context,
  SettingsStrings strings, {
  required int syncIntervalMin,
  required int microsoftSyncIntervalMin,
  required Future<void> Function(int) onSyncInterval,
  required Future<void> Function(int) onMicrosoftSyncInterval,
}) {
  final sections = <Widget>[
    SectionTitle(
      title: strings.accountRowTitle,
      description: strings.accountRowSubtitle,
    ),
    const _SettingsGroup(children: <Widget>[UnifiedAccountsList()]),
    const Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ConnectAccountButton(),
    ),
    SectionTitle(
      title: strings.syncSectionTitle,
      description: strings.syncSectionDescription,
    ),
    _SettingsGroup(
      children: <Widget>[
        _LastSyncTile(strings: strings),
        _SettingsRow(
          key: const ValueKey('settings-sync-issues'),
          icon: Icons.report_outlined,
          title: strings.syncIssuesTitle,
          subtitle: strings.syncIssuesSubtitle,
          onTap: () => _push(context, const SyncIssuesScreen()),
        ),
        _SettingsPickerRow<int>(
          key: const ValueKey('settings-google-sync-interval'),
          title: strings.googleSyncIntervalTitle,
          help: strings.googleSyncIntervalHelp,
          value: syncIntervalMin,
          items: <DropdownMenuItem<int>>[
            DropdownMenuItem(value: 0, child: Text(strings.off)),
            DropdownMenuItem(value: 15, child: Text(strings.minutes(15))),
            DropdownMenuItem(value: 30, child: Text(strings.minutes(30))),
            DropdownMenuItem(value: 60, child: Text(strings.oneHour)),
            DropdownMenuItem(value: 120, child: Text(strings.twoHours)),
          ],
          onChanged: onSyncInterval,
        ),
        _SettingsPickerRow<int>(
          key: const ValueKey('settings-microsoft-sync-interval'),
          title: strings.microsoftSyncIntervalTitle,
          help: strings.microsoftSyncIntervalHelp,
          value: microsoftSyncIntervalMin,
          items: <DropdownMenuItem<int>>[
            DropdownMenuItem(value: 0, child: Text(strings.manual)),
            DropdownMenuItem(value: 15, child: Text(strings.minutes(15))),
            DropdownMenuItem(value: 30, child: Text(strings.minutes(30))),
            DropdownMenuItem(value: 60, child: Text(strings.oneHour)),
            DropdownMenuItem(value: 120, child: Text(strings.twoHours)),
          ],
          onChanged: onMicrosoftSyncInterval,
        ),
        _SettingsRow(
          key: const ValueKey('settings-calendars'),
          icon: Icons.calendar_month_outlined,
          title: strings.calendarsTitle,
          subtitle: strings.calendarsSubtitle,
          onTap: () => _push(context, const CalendarSettingsScreen()),
        ),
        _SettingsRow(
          key: const ValueKey('settings-lists'),
          icon: Icons.checklist_outlined,
          title: strings.listsTitle,
          subtitle: strings.listsSubtitle,
          onTap: () => _push(context, const TaskListsScreen()),
        ),
        _SettingsRow(
          key: const ValueKey('settings-shared-calendars'),
          icon: Icons.people_outline,
          title: strings.sharedCalendarsTitle,
          subtitle: strings.sharedCalendarsSubtitle,
          onTap: () => _push(context, const SharedCalendarsScreen()),
        ),
        const _ConflictNoticeTile(),
      ],
    ),
    SectionTitle(
      title: strings.cloudBackupSectionTitle,
      description: strings.cloudBackupSectionDescription,
    ),
    const _SettingsGroup(
      children: <Widget>[
        _CloudBackupStatusTile(),
        _CloudBackupConsentTile(),
        _CloudBackupValidateTile(),
      ],
    ),
  ];
  _sectionGap(sections);
  return sections;
}

/// Single entry row on the Settings hub. Every account and sync control
/// lives on the dedicated Accounts & sync screen.
List<Widget> _accountSyncEntrySection(
  BuildContext context,
  SettingsStrings strings, {
  required bool needsReconnect,
}) {
  final sections = <Widget>[
    SectionTitle(
      title: strings.accountSyncTitle,
      description: strings.accountSyncDescription,
    ),
    _SettingsGroup(
      children: <Widget>[
        _SettingsRow(
          key: const ValueKey('settings-accounts-sync'),
          icon: Icons.person_outline,
          title: strings.accountSyncTitle,
          subtitle: needsReconnect
              ? strings.reconnectSubtitle
              : strings.accountSyncDescription,
          trailing: Icon(
            Icons.chevron_right,
            size: DsIcon.md,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onTap: () => _push(context, const AccountSyncScreen()),
        ),
      ],
    ),
  ];
  _sectionGap(sections);
  return sections;
}

void _push(BuildContext context, Widget screen) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
}

/// User-facing message for a classified Google sync failure. Auth, rate limit
/// and server failures must never tell the user to check their connection.
String syncIssueMessage(SyncErrorKind? kind) => switch (kind) {
  SyncErrorKind.auth => 'Sync needs permission. Reconnect your Google account.',
  SyncErrorKind.rateLimited => 'Google is rate-limiting sync. Try again later.',
  SyncErrorKind.network => 'No connection. Changes are queued.',
  SyncErrorKind.server => 'Google returned an error. Try again later.',
  SyncErrorKind.unknown => 'Sync failed. Try again.',
  SyncErrorKind.none || null => 'Sync failed. Try again.',
};

class _LastSyncTile extends ConsumerWidget {
  const _LastSyncTile({required this.strings});

  final SettingsStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider);
    final lastSync = ref.watch(lastGoogleSyncAtProvider);
    final date = lastSync == null
        ? null
        : DeviceDateFormat.dateTime(context, lastSync.toLocal());
    final subtitle = switch (status) {
      SyncStatus.synced =>
        date == null ? strings.notSyncedYet : strings.syncedAt(date),
      SyncStatus.error =>
        date == null
            ? strings.errorNotSyncedYet
            : strings.errorLastSuccess(date),
      SyncStatus.syncing =>
        date == null
            ? strings.syncingNotSyncedYet
            : strings.syncingLastSuccess(date),
      SyncStatus.offline =>
        date == null
            ? strings.offlineNotSyncedYet
            : strings.offlineLastSuccess(date),
    };
    final syncState = switch (status) {
      SyncStatus.synced => AppSyncState.synced,
      SyncStatus.syncing => AppSyncState.syncing,
      SyncStatus.offline => AppSyncState.offline,
      SyncStatus.error => AppSyncState.attention,
    };
    return _SettingsRow(
      key: const ValueKey('settings-last-sync'),
      icon: Icons.sync,
      title: strings.lastSyncTitle,
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AppSyncIndicator(state: syncState, compact: true, tooltip: subtitle),
          const SizedBox(width: DsSpace.x4),
          status == SyncStatus.syncing
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : AppIconButton(
                  tooltip: strings.syncNow,
                  semanticLabel: strings.syncNow,
                  icon: Icons.refresh,
                  onPressed: () => _syncNow(context, ref),
                ),
        ],
      ),
    );
  }

  Future<void> _syncNow(BuildContext context, WidgetRef ref) async {
    AppFeedback.tap();
    try {
      await ref.read(syncAllProvider)();
      if (!context.mounted) return;
      // syncAllProvider reports failures through status, not by throwing.
      final status = ref.read(combinedSyncStatusProvider);
      if (status == SyncStatus.synced) {
        AppFeedback.success();
        showAppSnackBar(context, strings.syncComplete, icon: Icons.sync);
        await _maybeNotifyCloudBackupUpdate(context, ref);
      } else if (status == SyncStatus.offline) {
        AppFeedback.warning();
        showAppSnackBar(context, strings.syncOffline, icon: Icons.cloud_off);
      } else if (status == SyncStatus.error) {
        AppFeedback.error();
        final reconsentGoogle = ref.read(googleReconsentAccountsProvider);
        final reconsentMs = ref.read(microsoftReconsentAccountsProvider);
        final issue = ref.read(syncIssueProvider);
        if (reconsentGoogle.isNotEmpty) {
          showErrorSnackBar(context, syncIssueMessage(SyncErrorKind.auth));
        } else if (reconsentMs.isNotEmpty) {
          showErrorSnackBar(context, strings.syncAccountAttention);
        } else if (issue != null) {
          showErrorSnackBar(context, syncIssueMessage(issue));
        } else {
          showErrorSnackBar(context, syncIssueMessage(null));
        }
      } else {
        showAppSnackBar(context, strings.syncStillRunning, icon: Icons.sync);
      }
    } catch (_) {
      if (!context.mounted) return;
      AppFeedback.error();
      showErrorSnackBar(context, syncIssueMessage(SyncErrorKind.unknown));
    }
  }

  /// After a successful manual sync, surfaces a newer cloud backup made on
  /// another device, if any. Never throws; the Settings screen always lists
  /// the latest backup too, so a missed notice loses nothing.
  Future<void> _maybeNotifyCloudBackupUpdate(
    BuildContext context,
    WidgetRef ref,
  ) async {
    CloudBackupEntry? update;
    try {
      update = await ref.read(cloudBackupUpdateCheckProvider)();
    } catch (_) {
      return;
    }
    if (update == null || !context.mounted) return;
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      await repo.setCloudBackupPromptedSnapshot(
        '${update.remoteId}@${update.modifiedUtc}',
      );
    } catch (_) {
      // Best-effort marker; the notice itself is the point.
    }
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      strings.cloudBackupUpdateAvailable,
      icon: Icons.cloud_upload_outlined,
      actionLabel: strings.reviewAction,
      onAction: () {
        if (context.mounted) _push(context, const AccountSyncScreen());
      },
    );
  }
}

/// Backup status from the single startup attempt plus the persisted local
/// timestamp. Never renders a token, path, payload or raw error text.
class _CloudBackupStatusTile extends ConsumerWidget {
  const _CloudBackupStatusTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = SyncParityStrings.of(context);
    final status = ref.watch(startupCloudBackupStatusProvider);
    final last = ref.watch(lastBackupAtProvider).value;
    final date = last == null
        ? null
        : DeviceDateFormat.dateTime(context, last.toLocal());
    final base = date == null
        ? l10n.syncParityBackupNever
        : l10n.syncParityBackupAt(date);
    final consent = ref.watch(cloudBackupConsentProvider);
    final detail = _detail(status, l10n, consentOff: consent.value == false);
    return _SettingsRow(
      key: const ValueKey('settings-cloud-backup'),
      icon: Icons.cloud_outlined,
      title: l10n.syncParityBackupStatus,
      subtitle: detail == null ? base : '$base - $detail',
    );
  }

  String? _detail(
    StartupCloudBackupStatus? status,
    SyncParityStrings l10n, {
    required bool consentOff,
  }) {
    if (consentOff) return l10n.syncParityBackupOff;
    if (status == null) return null;
    switch (status.outcome) {
      case CloudBackupStartupOutcome.failed:
        return l10n.syncParityBackupFailed;
      case CloudBackupStartupOutcome.skippedOff:
        return l10n.syncParityBackupOff;
      case CloudBackupStartupOutcome.skippedNoAccount:
        return l10n.syncParityBackupSkipped;
      case CloudBackupStartupOutcome.skippedCloudNewer:
        return l10n.syncParityBackupNewer;
      case CloudBackupStartupOutcome.uploaded:
        final provider = status.provider == 'google'
            ? l10n.syncParityProviderGoogle
            : l10n.syncParityProviderMicrosoft;
        return l10n.syncParityBackupUploaded(provider);
      case CloudBackupStartupOutcome.skippedNotDue || null:
        // The last backup date alone is enough; nothing is missing.
        return null;
    }
  }
}

/// Cloud backup opt-in consent. Uploads (startup, background and sync)
/// never run without it, even when signed in. Local automatic backups are
/// unaffected.
class _CloudBackupConsentTile extends ConsumerWidget {
  const _CloudBackupConsentTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = SyncParityStrings.of(context);
    final consent = ref.watch(cloudBackupConsentProvider);
    return _SettingsSwitchRow(
      key: const ValueKey('settings-cloud-backup-consent'),
      icon: Icons.cloud_upload_outlined,
      title: l10n.syncParityBackupConsentTitle,
      subtitle: l10n.syncParityBackupConsentSubtitle,
      value: consent.value ?? false,
      onChanged: (value) => _setConsent(ref, value),
      switchKey: const ValueKey('cloud-backup-consent-switch'),
    );
  }

  Future<void> _setConsent(WidgetRef ref, bool value) async {
    AppFeedback.tap();
    try {
      final repo = await ref.read(settingsRepositoryProvider.future);
      await repo.setCloudBackupEnabled(value);
    } catch (_) {
      // Storage unavailable: keep showing the last known value.
    }
    ref.invalidate(cloudBackupConsentProvider);
  }
}

/// On-device validation of the startup provider/token wiring. Runs the
/// consent -> account -> token chain without uploading anything, so the
/// real-device check is one tap in Settings. Never logs secrets.
class _CloudBackupValidateTile extends ConsumerWidget {
  const _CloudBackupValidateTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = SyncParityStrings.of(context);
    return _SettingsRow(
      key: const ValueKey('settings-cloud-backup-validate'),
      icon: Icons.verified_outlined,
      title: l10n.syncParityBackupValidate,
      onTap: () => _validate(context),
    );
  }

  Future<void> _validate(BuildContext context) async {
    AppFeedback.tap();
    final container = ProviderScope.containerOf(context);
    final result = await validateCloudBackupSetup(container);
    if (!context.mounted) return;
    final l10n = SyncParityStrings.of(context);
    switch (result.validation) {
      case CloudBackupValidation.disabled:
        AppFeedback.warning();
        showAppSnackBar(
          context,
          l10n.syncParityBackupNoConsent,
          icon: Icons.cloud_off,
        );
      case CloudBackupValidation.noAccount:
        AppFeedback.warning();
        showAppSnackBar(
          context,
          l10n.syncParityBackupSkipped,
          icon: Icons.cloud_off,
        );
      case CloudBackupValidation.noToken:
        AppFeedback.error();
        showErrorSnackBar(context, l10n.syncParityBackupNoToken);
      case CloudBackupValidation.providerDisabled:
        AppFeedback.error();
        showErrorSnackBar(
          context,
          l10n.syncParityBackupProviderDisabled(
            _providerLabel(result.provider, l10n),
          ),
        );
      case CloudBackupValidation.providerDenied:
        AppFeedback.error();
        showErrorSnackBar(
          context,
          l10n.syncParityBackupProviderDenied(
            _providerLabel(result.provider, l10n),
          ),
        );
      case CloudBackupValidation.unreachable:
        AppFeedback.warning();
        showAppSnackBar(
          context,
          l10n.syncParityBackupUnreachable,
          icon: Icons.cloud_off,
        );
      case CloudBackupValidation.ready:
        AppFeedback.success();
        showAppSnackBar(
          context,
          l10n.syncParityBackupReady(_providerLabel(result.provider, l10n)),
          icon: Icons.cloud_done,
        );
    }
  }

  String _providerLabel(CloudProvider? provider, SyncParityStrings l10n) {
    return provider == CloudProvider.google
        ? l10n.syncParityProviderGoogle
        : l10n.syncParityProviderMicrosoft;
  }
}

/// Conflict-prone outbox rows are summarized without payloads or titles.
class _ConflictNoticeTile extends ConsumerWidget {
  const _ConflictNoticeTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = SyncParityStrings.of(context);
    final issues = ref.watch(syncOutboxIssuesProvider).value ?? const [];
    final count = issues
        .where((i) => i.failed || i.errorLabel == 'Change was rejected')
        .length;
    if (count == 0) return const SizedBox.shrink();
    return _SettingsRow(
      key: const ValueKey('settings-conflict-notice'),
      icon: Icons.report_problem_outlined,
      title: l10n.syncParityConflictNotice,
      subtitle: l10n.syncParityConflictOpen,
      onTap: () => _push(context, const SyncIssuesScreen()),
    );
  }
}
