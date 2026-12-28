import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/widgets.dart';

/// Typed parity copy with an English fallback for hosts that do not install
/// the app's localization delegate (unit-test harnesses and embedded previews).
/// Production always uses the generated ARB strings.
class SyncParityStrings {
  SyncParityStrings(this._intl);

  final AppLocalizations? _intl;

  static SyncParityStrings of(BuildContext context) => SyncParityStrings(
    Localizations.of<AppLocalizations>(context, AppLocalizations),
  );

  String get syncParityCategories =>
      _intl?.syncParityCategories ?? 'Categories';
  String get syncParityCategoriesHint =>
      _intl?.syncParityCategoriesHint ?? 'Comma-separated categories';
  String get syncParityOnlineMeeting =>
      _intl?.syncParityOnlineMeeting ?? 'Add online meeting (Meet / Teams)';
  String get syncParityOnlineMeetingHelp =>
      _intl?.syncParityOnlineMeetingHelp ??
      'Creates a Google Meet link or a Teams meeting for the selected calendar.';
  String get syncParityPickContacts =>
      _intl?.syncParityPickContacts ?? 'Pick from contacts';
  String get syncParityContactsSearch =>
      _intl?.syncParityContactsSearch ?? 'Search contacts';
  String get syncParityContactsEmpty =>
      _intl?.syncParityContactsEmpty ??
      'No imported contacts yet. Sign in and sync contacts to pick attendees.';
  String syncParityReminderMinutes(int minutes) =>
      _intl?.syncParityReminderMinutes(minutes) ?? '$minutes min before';
  String get syncParityNoReminders =>
      _intl?.syncParityNoReminders ?? 'No reminders';
  String get syncParityAttachments =>
      _intl?.syncParityAttachments ?? 'Attachments';
  String get syncParityAttachmentLocal =>
      _intl?.syncParityAttachmentLocal ?? 'Local only';
  String syncParityAttachmentCloud(String provider) =>
      _intl?.syncParityAttachmentCloud(provider) ?? 'On $provider';
  String get syncParityAttachmentSyncUnknown =>
      _intl?.syncParityAttachmentSyncUnknown ?? 'Sync state unknown';
  String get syncParityAttachmentSyncError =>
      _intl?.syncParityAttachmentSyncError ??
      'Sync failed. File is still local.';
  String get syncParityNoAttachments =>
      _intl?.syncParityNoAttachments ?? 'No attachments';
  String get syncParityOpenFailed =>
      _intl?.syncParityOpenFailed ?? 'Could not open attachment';
  String get syncParityOpenAttachment =>
      _intl?.syncParityOpenAttachment ?? 'Open attachment';
  String get syncParityTeamsMeeting =>
      _intl?.syncParityTeamsMeeting ?? 'Teams meeting';
  String get syncParityGoogleMeet =>
      _intl?.syncParityGoogleMeet ?? 'Google Meet';
  String get syncParityYou => _intl?.syncParityYou ?? 'you';
  String get syncParityChecklist => _intl?.syncParityChecklist ?? 'Checklist';
  String get syncParityChecklistHint =>
      _intl?.syncParityChecklistHint ?? 'New checklist item';
  String get syncParityAddChecklistItem =>
      _intl?.syncParityAddChecklistItem ?? 'Add checklist item';
  String get syncParityBackupStatus =>
      _intl?.syncParityBackupStatus ?? 'Cloud backup';
  String get syncParityBackupNever =>
      _intl?.syncParityBackupNever ?? 'No backup yet';
  String syncParityBackupAt(String date) =>
      _intl?.syncParityBackupAt(date) ?? 'Last backup: $date';
  String get syncParityBackupFailed =>
      _intl?.syncParityBackupFailed ??
      'Cloud backup failed. Local data is safe.';
  String syncParityBackupUploaded(String provider) =>
      _intl?.syncParityBackupUploaded(provider) ?? 'Uploaded to $provider';
  String get syncParityBackupSkipped =>
      _intl?.syncParityBackupSkipped ?? 'No signed-in cloud provider';
  String get syncParityBackupOff =>
      _intl?.syncParityBackupOff ?? 'Cloud backup off';
  String get syncParityBackupNewer =>
      'Cloud backup newer than local; upload skipped';
  String get syncParityBackupConsentTitle =>
      _intl?.syncParityBackupConsentTitle ?? 'Back up to cloud';
  String get syncParityBackupConsentSubtitle =>
      _intl?.syncParityBackupConsentSubtitle ??
      'Upload backups automatically while a Drive or OneDrive account is connected';
  String get syncParityBackupValidate =>
      _intl?.syncParityBackupValidate ?? 'Validate cloud backup';
  String syncParityBackupReady(String provider) =>
      _intl?.syncParityBackupReady(provider) ?? 'Ready: $provider connected';
  String get syncParityBackupNoConsent =>
      _intl?.syncParityBackupNoConsent ?? 'Enable cloud backup first';
  String get syncParityBackupNoToken =>
      _intl?.syncParityBackupNoToken ??
      'Signed in, but no token. Reconnect your account.';
  String syncParityBackupProviderDisabled(String provider) =>
      '$provider is disabled for this app. Enable its API in the cloud project, then try again.';
  String syncParityBackupProviderDenied(String provider) =>
      'Access denied for $provider. Reconnect your account and grant consent.';
  String get syncParityBackupUnreachable =>
      'Cloud provider unreachable. Try again later.';
  String get syncParityProviderGoogle =>
      _intl?.syncParityProviderGoogle ?? 'Google Drive';
  String get syncParityProviderMicrosoft =>
      _intl?.syncParityProviderMicrosoft ?? 'OneDrive';
  String get syncParityProviderOneNote =>
      _intl?.syncParityProviderOneNote ?? 'OneNote';
  String get syncParityConflictNotice =>
      _intl?.syncParityConflictNotice ?? 'Some changes need review.';
  String get syncParityConflictOpen =>
      _intl?.syncParityConflictOpen ?? 'Open sync issues';
}
