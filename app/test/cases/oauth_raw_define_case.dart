import 'package:ephemeron/core/config/oauth_raw_define.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const installed =
      '{client_id: 123.apps.googleusercontent.com, '
      'project_id: ocult-day, '
      'auth_uri: https://accounts.google.com/o/oauth2/auth, '
      'token_uri: https://oauth2.googleapis.com/token, '
      'client_secret: GOCSPX-abc123, '
      'redirect_uris: [http://localhost]}';

  test('reads client id and secret from a stringified installed object', () {
    expect(
      oauthFieldFromRawDefine(installed, 'client_id'),
      '123.apps.googleusercontent.com',
    );
    expect(
      oauthFieldFromRawDefine(installed, 'client_secret'),
      'GOCSPX-abc123',
    );
  });

  test('reads the web object form', () {
    const web =
        '{client_id: 456.apps.googleusercontent.com, '
        'project_id: ocult-day, '
        'client_secret: GOCSPX-web, '
        'javascript_origins: [https://example.test]}';
    expect(
      oauthFieldFromRawDefine(web, 'client_id'),
      '456.apps.googleusercontent.com',
    );
    expect(oauthFieldFromRawDefine(web, 'client_secret'), 'GOCSPX-web');
  });

  test('returns empty for missing fields and empty input', () {
    expect(oauthFieldFromRawDefine('', 'client_id'), '');
    expect(oauthFieldFromRawDefine(installed, 'client_secret_extra'), '');
    expect(oauthFieldFromRawDefine(installed, 'tenant_id'), '');
  });
}
