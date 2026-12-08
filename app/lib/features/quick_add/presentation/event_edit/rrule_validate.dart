// Strict validator for the RRULE subset the app engine supports.
// Used by the FAB event custom-repeat dialog for immediate inline
// feedback. The create/update contract re-validates on submit and the
// shell already maps that failure to `invalid_rrule`.
String? validateEventRrule(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return 'Enter a repeat rule';
  if (s.toUpperCase().startsWith('RRULE:')) s = s.substring(6).trim();
  if (s.isEmpty) return 'Enter a repeat rule';
  const freqs = {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY', 'WEEKDAYS'};
  const days = {'MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'};
  String? freq;
  for (final part in s.split(';')) {
    final eq = part.indexOf('=');
    if (eq < 0) return 'Invalid repeat rule';
    final name = part.substring(0, eq).trim().toUpperCase();
    final value = part.substring(eq + 1).trim();
    if (name.isEmpty || value.isEmpty) return 'Invalid repeat rule';
    switch (name) {
      case 'FREQ':
        if (!freqs.contains(value.toUpperCase())) {
          return 'Unknown frequency';
        }
        freq = value.toUpperCase();
      case 'INTERVAL':
        final n = int.tryParse(value);
        if (n == null || n < 1) return 'Repeat interval must be 1 or more';
      case 'COUNT':
        final n = int.tryParse(value);
        if (n == null || n < 1) return 'Repeat count must be 1 or more';
      case 'BYDAY':
        for (final d in value.split(',')) {
          if (!days.contains(d.trim().toUpperCase())) {
            return 'Unknown weekday (use MO,TU,WE,TH,FR,SA,SU)';
          }
        }
      case 'BYMONTHDAY':
        for (final m in value.split(',')) {
          final n = int.tryParse(m.trim());
          if (n == null || n == 0 || n < -31 || n > 31) {
            return 'Month day must be 1-31 (not 0)';
          }
        }
      case 'BYMONTH':
        for (final m in value.split(',')) {
          final n = int.tryParse(m.trim());
          if (n == null || n < 1 || n > 12) return 'Month must be 1-12';
        }
      case 'BYSETPOS':
        for (final p in value.split(',')) {
          final n = int.tryParse(p.trim());
          if (n == null || n == 0) return 'Position must not be 0';
        }
      case 'UNTIL':
        if (!_validRruleUntil(value)) return 'Invalid end date';
      case 'WKST':
        if (!days.contains(value.toUpperCase())) {
          return 'Unknown weekday (use MO,TU,WE,TH,FR,SA,SU)';
        }
      default:
        return 'Unsupported repeat property';
    }
  }
  if (freq == null) return 'Frequency (FREQ) is required';
  return null;
}

bool _validRruleUntil(String value) {
  final v = value.trim();
  final date = RegExp(r'^[0-9]{8}$').firstMatch(v);
  if (date != null) {
    final month = int.parse(v.substring(4, 6));
    final day = int.parse(v.substring(6, 8));
    return month >= 1 && month <= 12 && day >= 1 && day <= 31;
  }
  return RegExp(r'^[0-9]{8}T[0-9]{6}Z?$').hasMatch(v);
}
