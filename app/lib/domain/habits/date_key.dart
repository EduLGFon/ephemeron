// YYYY-MM-DD helpers shared by domain date logic.
DateTime parseKey(String key) {
  final p = key.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// Normalizes legacy unpadded YYYY-M-D keys to YYYY-MM-DD; leaves invalid input unchanged.
String normalizeHabitDayKey(String key) {
  final parts = key.trim().split('-');
  if (parts.length != 3) return key;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return key;
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return key;
  return habitDateKey(dt);
}

String habitDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
