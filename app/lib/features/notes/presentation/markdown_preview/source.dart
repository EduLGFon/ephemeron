part of '../markdown_preview.dart';

/// Normalizes every line ending an editor or clipboard can produce to `\n`.
///
/// CRLF, bare CR, and the Unicode line/paragraph separators all render as
/// newlines to the user, so the renderer treats them the same way.
String _normalizeLineEndings(String body) => body
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll('\u2028', '\n')
    .replaceAll('\u2029', '\n');

final _fencePattern = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final _fenceClosePattern = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*$');
final _indentedCodePattern = RegExp(r'^(?: {4,}|\t)');

/// Render-only preprocessing: turns soft newlines into Markdown hard breaks.
///
/// Flutter's Markdown AST represents a soft break as a `"\n"` text run in
/// paragraphs, but block widgets that read `element.textContent` drop `<br>`
/// nodes entirely. Users expect Enter to always start a visible new line, so
/// append the two trailing spaces that Markdown treats as a hard break before
/// parsing. The parsed `<br>` is then rendered explicitly by [_Blocks._spans]
/// and [_textWithBreaks].
///
/// This never touches the stored note body. Lines that already end in two
/// spaces or a backslash are hard breaks already, blank lines stay blank, and
/// both fenced and indented code blocks are copied verbatim so their content
/// is not corrupted. Fence tracking stores the marker character and length, so
/// longer closing fences close the block and different or shorter fences stay
/// literal content.
String _hardBreakSoftNewlines(String markdown) {
  final lines = markdown.split('\n');
  final out = <String>[];
  String? fenceChar;
  var fenceLength = 0;
  var inIndentedCode = false;
  var previousBlank = true;
  for (final line in lines) {
    if (fenceChar != null) {
      out.add(line);
      final close = _fenceClosePattern.firstMatch(line);
      if (close != null) {
        final marker = close.group(1)!;
        if (marker[0] == fenceChar && marker.length >= fenceLength) {
          fenceChar = null;
          fenceLength = 0;
        }
      }
      previousBlank = false;
      continue;
    }
    if (inIndentedCode) {
      if (line.trim().isEmpty || _indentedCodePattern.hasMatch(line)) {
        out.add(line);
        previousBlank = line.trim().isEmpty;
        continue;
      }
      inIndentedCode = false;
    }
    final fence = _fencePattern.firstMatch(line);
    if (fence != null) {
      final marker = fence.group(1)!;
      final info = fence.group(2)!;
      // Backtick info strings may not contain backticks; such a line is inline
      // code or ordinary text, not a fence opener.
      if (!(marker[0] == '`' && info.contains('`'))) {
        fenceChar = marker[0];
        fenceLength = marker.length;
        out.add(line);
        previousBlank = false;
        continue;
      }
    }
    // An indented code block may start only after a blank line (or at the
    // document start); otherwise the indentation continues a paragraph or list.
    if (previousBlank && _indentedCodePattern.hasMatch(line)) {
      inIndentedCode = true;
      out.add(line);
      previousBlank = false;
      continue;
    }
    if (line.trim().isEmpty || line.endsWith('  ') || line.endsWith('\\')) {
      out.add(line);
    } else {
      out.add('$line  ');
    }
    previousBlank = line.trim().isEmpty;
  }
  return out.join('\n');
}

/// Render-only preprocessing: rewrites single-character inline shortcuts to
/// standard Markdown before parsing.
///
/// The editor accepts single-character forms alongside classic Markdown, but
/// package:markdown only understands the doubled forms. This O(n) pass rewrites
///   * *x*  -> **x**   (bold; *x* is italic in vanilla Markdown)
///   * _x_  -> *x*     (italic)
///   * ~x~  -> ~~x~~   (strikethrough)
/// while leaving everything else byte-for-byte intact: fenced code blocks,
/// indented code blocks, inline code spans, existing **, __, ~~, ***, links
/// ([t](u), [t][r], [r], <u>, ![a](u)) and URLs are never rewritten. Single
/// pass over each line; output length is bounded linearly. Combined with
/// hard-break preprocessing by [prepareMarkdownForRender].
@visibleForTesting
String rewriteSingleCharShortcuts(String markdown) {
  final lines = markdown.split('\n');
  final out = <String>[];
  String? fenceChar;
  var fenceLength = 0;
  var inIndentedCode = false;
  var previousBlank = true;
  for (final line in lines) {
    if (fenceChar != null) {
      out.add(line);
      final close = _fenceClosePattern.firstMatch(line);
      if (close != null) {
        final marker = close.group(1)!;
        if (marker[0] == fenceChar && marker.length >= fenceLength) {
          fenceChar = null;
          fenceLength = 0;
        }
      }
      previousBlank = false;
      continue;
    }
    if (inIndentedCode) {
      if (line.trim().isEmpty || _indentedCodePattern.hasMatch(line)) {
        out.add(line);
        previousBlank = line.trim().isEmpty;
        continue;
      }
      inIndentedCode = false;
    }
    final fence = _fencePattern.firstMatch(line);
    if (fence != null) {
      final marker = fence.group(1)!;
      final info = fence.group(2)!;
      // Backtick info strings may not contain backticks; such a line is inline
      // code or ordinary text, not a fence opener.
      if (!(marker[0] == '`' && info.contains('`'))) {
        fenceChar = marker[0];
        fenceLength = marker.length;
        out.add(line);
        previousBlank = false;
        continue;
      }
    }
    if (previousBlank && _indentedCodePattern.hasMatch(line)) {
      inIndentedCode = true;
      out.add(line);
      previousBlank = false;
      continue;
    }
    out.add(_rewriteSingleCharShortcutsLine(line));
    previousBlank = line.trim().isEmpty;
  }
  return out.join('\n');
}

const int _kBacktick = 0x60; // backtick
const int _kStar = 0x2A; // *
const int _kUnderscore = 0x5F; // _
const int _kTilde = 0x7E; // ~
const int _kBang = 0x21; // !
const int _kOpenBracket = 0x5B; // [
const int _kOpenParen = 0x28; // (
const int _kOpenAngle = 0x3C; // <
const int _kColon = 0x3A; // :

/// Rewrites single-character shortcuts on one (non-code) line.
String _rewriteSingleCharShortcutsLine(String line) {
  final n = line.length;
  // Shortest rewrite is three characters: x surrounded by a single marker.
  if (n < 3) return line;
  final buf = StringBuffer();
  var i = 0;
  while (i < n) {
    final c = line.codeUnitAt(i);
    // Inline code span: copy verbatim through the matching backtick run.
    if (c == _kBacktick) {
      final run = _backtickRun(line, i);
      final close = line.indexOf('`' * run, i + run);
      if (close >= 0) {
        buf.write(line.substring(i, close + run));
        i = close + run;
        continue;
      }
      buf.write(line.substring(i, i + run));
      i += run;
      continue;
    }
    // Links, images, autolinks, reference definitions, URLs: copy verbatim.
    final protected = _protectedSpan(line, i);
    if (protected > i) {
      buf.write(line.substring(i, protected));
      i = protected;
      continue;
    }
    if (c == _kStar) {
      // Existing ***...*** (bold-italic) or **...** (bold): untouched.
      if (line.startsWith('***', i)) {
        final close = line.indexOf('***', i + 3);
        if (close > i) {
          buf.write(line.substring(i, close + 3));
          i = close + 3;
          continue;
        }
      }
      if (line.startsWith('**', i)) {
        final close = line.indexOf('**', i + 2);
        if (close > i) {
          buf.write(line.substring(i, close + 2));
          i = close + 2;
          continue;
        }
      }
      // Single *x* -> **x**.
      final close = _findSingleClose(line, i + 1, '*');
      if (close > i + 1) {
        buf
          ..write('**')
          ..write(line.substring(i + 1, close))
          ..write('**');
        i = close + 1;
        continue;
      }
    } else if (c == _kUnderscore) {
      if (line.startsWith('___', i)) {
        final close = line.indexOf('___', i + 3);
        if (close > i) {
          buf.write(line.substring(i, close + 3));
          i = close + 3;
          continue;
        }
      }
      // Existing __...__ (bold): untouched.
      if (line.startsWith('__', i)) {
        final close = line.indexOf('__', i + 2);
        if (close > i) {
          buf.write(line.substring(i, close + 2));
          i = close + 2;
          continue;
        }
      }
      // Single _x_ -> *x*.
      final close = _findSingleClose(line, i + 1, '_');
      if (close > i + 1) {
        buf
          ..write('*')
          ..write(line.substring(i + 1, close))
          ..write('*');
        i = close + 1;
        continue;
      }
    } else if (c == _kTilde) {
      // Existing ~~...~~ (strikethrough): untouched.
      if (line.startsWith('~~', i)) {
        final close = line.indexOf('~~', i + 2);
        if (close > i) {
          buf.write(line.substring(i, close + 2));
          i = close + 2;
          continue;
        }
      }
      // Single ~x~ -> ~~x~~.
      final close = _findSingleClose(line, i + 1, '~');
      if (close > i + 1) {
        buf
          ..write('~~')
          ..write(line.substring(i + 1, close))
          ..write('~~');
        i = close + 1;
        continue;
      }
    }
    buf.write(line[i]);
    i++;
  }
  return buf.toString();
}

/// Index of a closing [marker] for a single-character shortcut, or -1.
///
/// The close must leave non-empty content (close > from) and must not be part
/// of a doubled marker (**, __, ~~), which is existing Markdown.
int _findSingleClose(String line, int from, String marker) {
  final n = line.length;
  final unit = marker.codeUnitAt(0);
  var p = from;
  while (p < n) {
    if (line.codeUnitAt(p) == unit) {
      final nextIsMarker = p + 1 < n && line.codeUnitAt(p + 1) == unit;
      final prevIsMarker = p > from && line.codeUnitAt(p - 1) == unit;
      if (!nextIsMarker && !prevIsMarker) return p;
    }
    p++;
  }
  return -1;
}

int _backtickRun(String line, int i) {
  var j = i;
  while (j < line.length && line.codeUnitAt(j) == _kBacktick) {
    j++;
  }
  return j - i;
}

/// End (exclusive) of a protected link/URL span starting at [i], or [i].
int _protectedSpan(String line, int i) {
  final n = line.length;
  final c = line.codeUnitAt(i);
  // <autolink> / <email>
  if (c == _kOpenAngle) {
    final close = line.indexOf('>', i + 1);
    if (close > i) {
      final inner = line.substring(i + 1, close);
      if (inner.contains('@') || _urlStart(inner, 0) || inner.contains('://')) {
        return close + 1;
      }
    }
  }
  // [text](url) / [text][ref] / [ref] / ![alt](url) / [ref]: url
  var openBracket = i;
  if (c == _kBang && i + 1 < n && line.codeUnitAt(i + 1) == _kOpenBracket) {
    openBracket = i + 1;
  }
  if (line.codeUnitAt(openBracket) == _kOpenBracket) {
    final closeBracket = line.indexOf(']', openBracket + 1);
    if (closeBracket > openBracket) {
      var end = closeBracket + 1;
      // Reference definition [id]: url -> protect the rest of the line.
      if (end < n && line.codeUnitAt(end) == _kColon) return n;
      if (end < n && line.codeUnitAt(end) == _kOpenParen) {
        final closeParen = line.indexOf(')', end + 1);
        if (closeParen > end) end = closeParen + 1;
      } else if (end < n && line.codeUnitAt(end) == _kOpenBracket) {
        final closeRef = line.indexOf(']', end + 1);
        if (closeRef > end) end = closeRef + 1;
      }
      return end;
    }
  }
  // Bare URL.
  if (_urlStart(line, i)) {
    var end = i;
    while (end < n && !_isSpace(line.codeUnitAt(end))) {
      end++;
    }
    return end;
  }
  return i;
}

bool _urlStart(String s, int i) =>
    s.startsWith('http://', i) ||
    s.startsWith('https://', i) ||
    s.startsWith('www.', i) ||
    s.startsWith('mailto:', i);

bool _isSpace(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D;

/// Normalizes line endings and applies render-only hard-break preprocessing.
///
/// Exposed for tests so fence and indented-code tracking can be asserted
/// without depending on widget layout.
@visibleForTesting
String prepareMarkdownForRender(String markdown) => _hardBreakSoftNewlines(
  rewriteSingleCharShortcuts(_normalizeLineEndings(markdown)),
);
