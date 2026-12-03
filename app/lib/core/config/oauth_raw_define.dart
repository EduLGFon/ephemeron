/// Extracts a field from the value Flutter produces when a nested JSON file
/// is passed directly to --dart-define-from-file.
///
/// Flutter stringifies nested JSON values with Dart's Map.toString(), for
/// example `{client_id: abc, client_secret: xyz}`. This accepts that form so
/// `flutter run --dart-define-from-file=env/linux.json` still configures
/// sign-in. Prefer the flat defines from tools/run.sh; AppConfig checks those
/// first.
String oauthFieldFromRawDefine(String raw, String field) {
  if (raw.isEmpty) return '';
  final match = RegExp('(?:^|[ ,{,])${RegExp.escape(field)}:\\s*([^,}]+)')
      .firstMatch(raw);
  var value = match?.group(1)?.trim() ?? '';
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    value = value.substring(1, value.length - 1);
  }
  return value;
}
