// Pure helpers for the note Copy/Export Markdown actions. Kept separate from
// the editor so the exact exported bytes are easy to test without a UI.

/// Renders a note's title and body as a standalone Markdown document.
String noteToMarkdown({required String title, String? body}) {
  final heading = title.trim();
  final text = body ?? '';
  if (heading.isEmpty) return text;
  return '# $heading\n\n$text';
}

/// A filesystem-safe `.md` name for an exported note.
String markdownFileName(String title) {
  final base = title.trim().isEmpty ? 'note' : title.trim();
  return '${base.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.md';
}
