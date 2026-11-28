// Pure helpers for the note Copy/Export Markdown actions. Kept separate from
// the editor so the exact exported bytes are easy to test without a UI.

/// Renders a note's title and body as a standalone Markdown document.
String noteToMarkdown({required String title, String? body}) {
  final heading = title.trim();
  final text = body ?? '';
  if (heading.isEmpty) return text;
  return '# $heading\n\n$text';
}

/// A filesystem-safe `.md` name for an exported note. Control characters are
/// removed and Windows reserved device names are prefixed so the export works
/// on every supported platform.
String markdownFileName(String title) {
  var safe = title.trim();
  if (safe.isEmpty) safe = 'note';
  safe = safe
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '_')
      .trim();
  if (safe.isEmpty) safe = 'note';
  // Windows treats NAME.ext as the device NAME as well, so check the stem.
  final stem = safe.split('.').first.toUpperCase();
  final reserved =
      const {'CON', 'PRN', 'AUX', 'NUL'}.contains(stem) ||
      RegExp(r'^(COM|LPT)[1-9]$').hasMatch(stem);
  if (reserved) safe = '_$safe';
  return '$safe.md';
}
