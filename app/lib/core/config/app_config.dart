// Client configuration. OAuth client IDs are public identifiers; on
// production builds prefer passing them via --dart-define so the source
// tree stays free of environment-specific values (see README/AGENTS).
import 'oauth_raw_define.dart';

class AppConfig {
  // Imported at build time from env/*.json by tools/run.sh or tools/build.sh.
  // Never embed a default id: a deleted client would fail with an opaque
  // Google "deleted_client" page instead of "not configured for this build".
  static const String _androidClientId = String.fromEnvironment(
    'GOOGLE_ANDROID_CLIENT_ID',
  );
  static const String _webClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );
  static const String _linuxClientId = String.fromEnvironment(
    'GOOGLE_LINUX_CLIENT_ID',
  );
  static const String _linuxClientSecret = String.fromEnvironment(
    'GOOGLE_LINUX_CLIENT_SECRET',
  );
  static const String _webClientSecret = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_SECRET',
  );

  // Fallback for passing the raw Google JSON straight to
  // --dart-define-from-file. Flutter exposes the nested object as a stringified
  // map under the top-level "installed" or "web" key.
  static const String _installedRaw = String.fromEnvironment('installed');
  static const String _webRaw = String.fromEnvironment('web');
  static final String _installedClientId = oauthFieldFromRawDefine(
    _installedRaw,
    'client_id',
  );
  static final String _installedClientSecret = oauthFieldFromRawDefine(
    _installedRaw,
    'client_secret',
  );
  static final String _webRawClientId = oauthFieldFromRawDefine(
    _webRaw,
    'client_id',
  );
  static final String _webRawClientSecret = oauthFieldFromRawDefine(
    _webRaw,
    'client_secret',
  );

  static String get androidGoogleClientId =>
      _androidClientId.isNotEmpty ? _androidClientId : _installedClientId;
  static String get webGoogleClientId =>
      _webClientId.isNotEmpty ? _webClientId : _webRawClientId;
  static String get linuxGoogleClientId =>
      _linuxClientId.isNotEmpty ? _linuxClientId : _installedClientId;
  static String get linuxGoogleClientSecret => _linuxClientSecret.isNotEmpty
      ? _linuxClientSecret
      : _installedClientSecret;
  static String get webGoogleClientSecret =>
      _webClientSecret.isNotEmpty ? _webClientSecret : _webRawClientSecret;
  static const List<String> googleScopes = [
    'https://www.googleapis.com/auth/calendar',
    'https://www.googleapis.com/auth/tasks',
    // Cloud parity: read-only contacts import and Drive app-folder storage.
    'https://www.googleapis.com/auth/contacts.readonly',
    'https://www.googleapis.com/auth/drive.appdata',
  ];
  static const String calendarApiBase =
      'https://www.googleapis.com/calendar/v3';
  static const String tasksApiBase = 'https://www.googleapis.com/tasks/v1';
  static const String driveApiBase = 'https://www.googleapis.com/drive/v3';
  static const String driveUploadApiBase =
      'https://www.googleapis.com/upload/drive/v3';
  static const String backendBaseUrl = String.fromEnvironment(
    'BACKEND_BASE_URL',
    defaultValue: '',
  );

  // Microsoft (Entra ID / Graph). Public client; PKCE required, no secret.
  static const String microsoftClientId = String.fromEnvironment(
    'MICROSOFT_CLIENT_ID',
    defaultValue: '2e02837a-7f2b-4314-a9e8-38cb964d85f1',
  );
  static const String microsoftTenantId = String.fromEnvironment(
    'MICROSOFT_TENANT_ID',
    defaultValue: 'd54ac00c-05c4-4757-86cf-e2fb4a6ff894',
  );
  static const String microsoftAuthority = String.fromEnvironment(
    'MICROSOFT_AUTHORITY',
    defaultValue: 'https://login.microsoftonline.com/common',
  );
  static const String microsoftNativeRedirectUri = String.fromEnvironment(
    'MICROSOFT_NATIVE_REDIRECT_URI',
    defaultValue: 'com.spotnik.ephemeron://oauth/microsoft',
  );
  static const String microsoftWebRedirectUri = String.fromEnvironment(
    'MICROSOFT_WEB_REDIRECT_URI',
    defaultValue: 'http://localhost:8080/auth.html',
  );
  static const List<String> microsoftScopes = [
    'openid',
    'profile',
    'email',
    'offline_access',
    'https://graph.microsoft.com/User.Read',
    'https://graph.microsoft.com/Calendars.ReadWrite',
    'https://graph.microsoft.com/Calendars.Read.Shared',
    'https://graph.microsoft.com/Tasks.ReadWrite',
    'https://graph.microsoft.com/Notes.ReadWrite',
    // Cloud parity: read-only contacts import and OneDrive app-folder storage.
    'https://graph.microsoft.com/Contacts.Read',
    'https://graph.microsoft.com/Files.ReadWrite.AppFolder',
  ];
  static const String microsoftGraphBase = 'https://graph.microsoft.com/v1.0';

  static const int syncIntervalMin = 30;
  static const int syncDebounceSec = 5;
}
