// Standalone OneNote HTML <-> Markdown converter.
//
// Pure Dart, dependency-free, no Flutter imports. Used by the OneNote sync
// engine to convert between the editable Markdown note body and the OneNote
// page-content HTML. Later units (onenote pages/resources/tags) reuse this
// module; it must stay free of provider or database coupling.
//
// Supported Markdown conventions:
// - Headings `#`..`######`, paragraphs, `**bold**`, `__bold__`, `*italic*`,
//   `_italic_`, `++underline++`, `~~strikethrough~~`, `==highlight==`,
//   `` `inline code` ``, `[label](url)`, fenced code blocks, `> quote`,
//   `---` rules, `-`/`*`/`+` unordered and `1.` ordered lists with 2-space
//   nesting, `- [ ]` / `- [x]` task checkboxes, GFM pipe tables (escaped
//   pipes `\|`), `![alt](attachment://<id>)` images/resources.
// - Inline raw HTML (`<u>`, `<mark>`, `<span style="...">`, `<font>`,
//   `<sub>`, `<sup>`, ...) passes through verbatim in both directions so
//   text color, font family/size and other CSS survive the round-trip.
// - Full-line raw HTML blocks pass through verbatim as well.
// - Ink (`<ink>`, `<one:Ink...>` regions) and unknown/unsupported elements
//   are preserved verbatim inside fenced `onenote-ink` / `onenote-raw`
//   blocks so a round-trip never drops them.
//
// Both directions are deterministic: stable attribute order, normalized
// whitespace, no timestamps or random ids.

import 'dart:math';

/// Result of one conversion direction.
///
/// [output] is the converted document. [warnings] describes constructs that
/// needed a lossy or opaque fallback. [preservedFragments] holds the raw
/// HTML that was carried verbatim (ink regions, unknown elements) in
/// document order.
class OneNoteHtmlConversion {
  const OneNoteHtmlConversion({
    required this.output,
    this.warnings = const <String>[],
    this.preservedFragments = const <String>[],
  });

  final String output;
  final List<String> warnings;
  final List<String> preservedFragments;
}

/// Converts Markdown to OneNote page-content HTML (fragment, no wrapper).
String markdownToHtml(String markdown) =>
    markdownToHtmlDetailed(markdown).output;

/// Converts Markdown to HTML with warnings/preserved-fragment metadata.
OneNoteHtmlConversion markdownToHtmlDetailed(String markdown) {
  final warnings = <String>[];
  final preserved = <String>[];
  final workers = _PlaceholderStore();
  var text = markdown.replaceAll('\r\n', '\n');

  // Verbatim fences first so their content is never interpreted.
  text = _extractFences(text, workers, preserved, warnings);
  // Fenced code blocks.
  text = _extractCodeFences(text, workers);
  final html = _blocksToHtml(text, workers, preserved, warnings);
  return OneNoteHtmlConversion(
    output: workers.restore(html),
    warnings: warnings,
    preservedFragments: preserved,
  );
}

/// Converts OneNote page-content HTML (fragment or full document) to Markdown.
String htmlToMarkdown(String html) => htmlToMarkdownDetailed(html).output;

/// Decodes HTML entities (named + decimal/hex numeric) in [text].
String decodeHtmlEntities(String text) => _unescape(text);

final _numericHtmlEntityPattern = RegExp(r'&#(?:x[0-9a-fA-F]+|[0-9]+);');

/// True when [text] contains a numeric HTML entity that also appears raw in
/// [html]. Distinguishes legacy pre-decode bodies from literal entity text
/// (which arrives escaped in HTML as "&amp;#...;").
bool sharesNumericHtmlEntity(String text, String html) {
  for (final match in _numericHtmlEntityPattern.allMatches(text)) {
    if (html.contains(match.group(0)!)) return true;
  }
  return false;
}

/// Normalizes text for title/body comparisons: decodes entities and collapses
/// whitespace.
String normalizeForCompare(String text) =>
    _unescape(text).replaceAll(RegExp(r'\s+'), ' ').trim();

/// Removes a leading Markdown heading that duplicates [title].
///
/// Comparison is entity-normalized and whitespace-collapsed so a title that
/// differs only by entity encoding (e.g. `&#227;` vs `ã`) is still stripped.
/// Only a single leading heading line is removed.
String stripLeadingTitleHeading(String markdown, String title) {
  if (markdown.isEmpty) return markdown;
  final normalizedTitle = normalizeForCompare(title);
  if (normalizedTitle.isEmpty) return markdown;
  final lines = markdown.split('\n');
  var i = 0;
  while (i < lines.length && lines[i].trim().isEmpty) {
    i++;
  }
  if (i >= lines.length) return markdown;
  final m = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(lines[i].trim());
  if (m == null) return markdown;
  final headingText = normalizeForCompare(m.group(2)!);
  if (headingText != normalizedTitle) return markdown;
  i++;
  if (i < lines.length && lines[i].trim().isEmpty) {
    i++;
  }
  final rest = lines.sublist(i).join('\n');
  return rest.trimLeft();
}

/// Converts HTML to Markdown with warnings/preserved-fragment metadata.
OneNoteHtmlConversion htmlToMarkdownDetailed(String html) {
  final warnings = <String>[];
  final preserved = <String>[];
  final workers = _PlaceholderStore();
  var text = html.replaceAll('\r\n', '\n');

  // Keep only the body when a full document is given. The page title stays
  // in sync metadata; emitting it here would duplicate titles on pull.
  final bodyMatch = RegExp(
    r'<body[^>]*>([\s\S]*)</body\s*>',
    caseSensitive: false,
  ).firstMatch(text);
  if (bodyMatch != null) text = bodyMatch.group(1)!;
  text = text.replaceAll(
    RegExp(r'<head[^>]*>[\s\S]*?</head\s*>', caseSensitive: false),
    ' ',
  );

  text = _extractInk(text, workers, preserved, warnings);
  text = _extractPre(text, workers);
  text = _tablesToMarkdown(text, warnings);
  text = _blocksToMarkdown(text, workers, preserved, warnings);
  text = _stripTags(text, warnings);
  text = _unescape(text);
  text = workers.restore(text);
  // Collapse runs of blank lines; trim trailing spaces per line.
  text = text.split('\n').map((l) => l.trimRight()).join('\n');
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return OneNoteHtmlConversion(
    output: text.trim(),
    warnings: warnings,
    preservedFragments: preserved,
  );
}

// ---------------------------------------------------------------------------
// Shared helpers.
// ---------------------------------------------------------------------------

bool _isPhLine(String trimmed) {
  if (trimmed.length < 3) return false;
  if (trimmed.codeUnitAt(0) != 0) return false;
  if (trimmed.codeUnitAt(trimmed.length - 1) != 0) return false;
  return true;
}

/// Stores extracted verbatim/raw chunks under stable placeholder tokens.
class _PlaceholderStore {
  final List<String> _items = <String>[];
  final String _nonce = List.generate(
    8,
    (_) => Random().nextInt(16).toRadixString(16),
  ).join();

  String _ph(int i) =>
      '${String.fromCharCode(0)}$_nonce$i$_nonce${String.fromCharCode(0)}';

  String add(String raw) {
    final i = _items.length;
    _items.add(raw);
    return _ph(i);
  }

  String restore(String text) {
    var out = text;
    for (var i = 0; i < _items.length; i++) {
      out = out.replaceAll(_ph(i), _items[i]);
    }
    return out;
  }
}

String _escape(String text) {
  return text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

String _unescape(String text) {
  return text.replaceAllMapped(
    RegExp(r'&(#x([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z][a-zA-Z0-9]+));'),
    (m) {
      final hex = m.group(2);
      final dec = m.group(3);
      final name = m.group(4);
      if (hex != null) {
        final cp = int.tryParse(hex, radix: 16);
        if (cp == null || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
          return m.group(0)!;
        }
        return String.fromCharCodes([cp]);
      }
      if (dec != null) {
        final cp = int.tryParse(dec);
        if (cp == null || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
          return m.group(0)!;
        }
        return String.fromCharCodes([cp]);
      }
      switch (name) {
        case 'quot':
          return '"';
        case 'amp':
          return '&';
        case 'apos':
          return "'";
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'nbsp':
          return ' ';
        default:
          return m.group(0)!;
      }
    },
  );
}

/// Parses `key="value"` / `key='value'` / `key=value` attribute pairs.
Map<String, String> _parseAttrs(String tag) {
  final attrs = <String, String>{};
  final re = RegExp(r'''([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|(\S+))''');
  for (final m in re.allMatches(tag)) {
    attrs[m.group(1)!.toLowerCase()] =
        m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
  }
  return attrs;
}

String _normStyle(String style) {
  final decls =
      style
          .split(';')
          .map((d) => d.trim())
          .where((d) => d.isNotEmpty && d.contains(':'))
          .map((d) {
            final i = d.indexOf(':');
            return '${d.substring(0, i).trim().toLowerCase()}: '
                '${d.substring(i + 1).trim()}';
          })
          .toList()
        ..sort();
  return decls.isEmpty ? '' : '${decls.join('; ')};';
}

// ---------------------------------------------------------------------------
// Markdown -> HTML.
// ---------------------------------------------------------------------------

/// Fenced verbatim blocks: `onenote-ink` (preserved ink) and `onenote-raw`
/// (preserved unknown elements). Emitted back verbatim as raw HTML.
String _extractFences(
  String text,
  _PlaceholderStore workers,
  List<String> preserved,
  List<String> warnings,
) {
  return text.replaceAllMapped(
    RegExp(r'```(onenote-ink|onenote-raw)\s*\n([\s\S]*?)\n?```'),
    (m) {
      final raw = m.group(2)!.trim();
      preserved.add(raw);
      if (m.group(1) == 'onenote-ink') {
        warnings.add('ink preserved verbatim');
      } else {
        warnings.add('unknown element preserved verbatim');
      }
      return '\n${workers.add(raw)}\n';
    },
  );
}

String _extractCodeFences(String text, _PlaceholderStore workers) {
  return text.replaceAllMapped(RegExp(r'```([^\n]*)\n([\s\S]*?)\n?```'), (m) {
    final info = m.group(1)!.trim();
    final code = _escape(m.group(2)!);
    final cls = info.isEmpty ? '' : ' class="language-${_escape(info)}"';
    return '\n${workers.add('<pre><code$cls>$code</code></pre>')}\n';
  });
}

String _blocksToHtml(
  String text,
  _PlaceholderStore workers,
  List<String> preserved,
  List<String> warnings,
) {
  final lines = text.split('\n');
  final out = StringBuffer();
  final para = <String>[];

  void flushPara() {
    if (para.isEmpty) return;
    out.write('<p>${_inlineToHtml(para.join('\n'), workers)}</p>');
    para.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();
    // Placeholder (verbatim fence / code block): own block.
    if (_isPhLine(trimmed)) {
      flushPara();
      out.write(trimmed);
      i++;
      continue;
    }
    if (trimmed.isEmpty) {
      flushPara();
      i++;
      continue;
    }
    final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
    if (heading != null) {
      flushPara();
      final level = heading.group(1)!.length;
      out.write(
        '<h$level>${_inlineToHtml(heading.group(2)!.trim(), workers)}</h$level>',
      );
      i++;
      continue;
    }
    if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(trimmed)) {
      flushPara();
      out.write('<hr />');
      i++;
      continue;
    }
    // Table: header row followed by a separator row.
    if (trimmed.contains('|') &&
        i + 1 < lines.length &&
        _isTableSeparator(lines[i + 1].trim())) {
      flushPara();
      final aligns = _parseAligns(lines[i + 1].trim());
      final rows = <String>[line];
      i += 2;
      while (i < lines.length && lines[i].contains('|')) {
        rows.add(lines[i]);
        i++;
      }
      out.write(_tableToHtml(rows, aligns));
      continue;
    }
    if (trimmed.startsWith('>')) {
      flushPara();
      final quote = <String>[];
      while (i < lines.length &&
          (lines[i].trim().startsWith('>') || lines[i].trim().isEmpty)) {
        final t = lines[i].trim();
        if (t.isEmpty) break;
        quote.add(t.substring(1).trimLeft());
        i++;
      }
      out.write(
        '<blockquote>${_inlineToHtml(quote.join('\n'), workers)}</blockquote>',
      );
      continue;
    }
    if (_parseListItem(line) != null) {
      flushPara();
      // Gather the whole run so nested items render inside their parent
      // `<li>` as proper DOM (sibling `<ul>` inside `<ul>` would lose the
      // nesting on the way back).
      final block = <_ListItem>[];
      while (i < lines.length) {
        final next = _parseListItem(lines[i]);
        if (next == null) break;
        block.add(next);
        i++;
      }
      out.write(_renderListBlock(block, workers));
      continue;
    }
    // Raw HTML block line (ink pasted inline, divs, custom tags...).
    // Autolinks `<https://...>` stay paragraphs so `_inlineToHtml` links them.
    final autolink = RegExp(r'^<(https?://|mailto:)').hasMatch(trimmed);
    if (!autolink && trimmed.startsWith('<') && _isRawBlockStart(trimmed)) {
      flushPara();
      preserved.add(trimmed);
      warnings.add('raw html block preserved verbatim');
      out.write(trimmed);
      i++;
      continue;
    }
    para.add(line.trim());
    i++;
  }
  flushPara();
  return out.toString();
}

/// Renders a run of list items as properly nested `<ul>`/`<ol>` DOM with
/// nested lists inside their parent `<li>`.
String _renderListBlock(List<_ListItem> items, _PlaceholderStore workers) {
  // Normalize raw indents to simple depths so ragged indents still nest
  // instead of dropping items.
  final depths = List<int>.filled(items.length, 0);
  final stack = <int>[];
  for (var k = 0; k < items.length; k++) {
    final ind = items[k].indent;
    while (stack.isNotEmpty && stack.last > ind) {
      stack.removeLast();
    }
    if (stack.isEmpty || stack.last < ind) stack.add(ind);
    depths[k] = stack.length - 1;
  }
  final out = StringBuffer();
  _renderListLevel(items, depths, 0, 0, workers, out);
  return out.toString();
}

/// Renders items at [level] starting at [idx]; returns the next index.
int _renderListLevel(
  List<_ListItem> items,
  List<int> depths,
  int idx,
  int level,
  _PlaceholderStore workers,
  StringBuffer out,
) {
  bool? ordered;
  var i = idx;
  while (i < items.length && depths[i] == level) {
    final it = items[i];
    if (ordered == null || ordered != it.ordered) {
      if (ordered != null) out.write(ordered ? '</ol>' : '</ul>');
      out.write(it.ordered ? '<ol>' : '<ul>');
      ordered = it.ordered;
    }
    final content = _inlineToHtml(it.content, workers);
    if (it.checked == null) {
      out.write('<li>$content');
    } else {
      final tag = it.checked! ? 'toDo:checked' : 'toDo:unchecked';
      out.write('<li data-tag="$tag">$content');
    }
    var j = i + 1;
    if (j < items.length && depths[j] > level) {
      j = _renderListLevel(items, depths, j, depths[j], workers, out);
    }
    out.write('</li>');
    i = j;
  }
  if (ordered != null) out.write(ordered ? '</ol>' : '</ul>');
  return i;
}

class _ListItem {
  _ListItem(this.indent, this.ordered, this.content, this.checked);
  final int indent;
  final bool ordered;
  final String content;
  final bool? checked;
}

_ListItem? _parseListItem(String line) {
  final m = RegExp(r'^(\s*)([-*+]|\d+\.)\s+(.*)$').firstMatch(line);
  if (m == null) return null;
  final indent = m.group(1)!.replaceAll('\t', '  ').length;
  final ordered = m.group(2)!.endsWith('.');
  var content = m.group(3)!;
  bool? checked;
  final box = RegExp(r'^\[([ xX])\]\s+(.*)$').firstMatch(content);
  if (box != null && !ordered) {
    checked = box.group(1)!.toLowerCase() == 'x';
    content = box.group(2)!;
  }
  return _ListItem(indent, ordered, content, checked);
}

bool _isTableSeparator(String line) {
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|')) t = t.substring(0, t.length - 1);
  final cells = t.split('|');
  if (cells.isEmpty) return false;
  return cells.every((c) => RegExp(r'^\s*:?-{1,}:?\s*$').hasMatch(c));
}

List<String> _parseAligns(String line) {
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|')) t = t.substring(0, t.length - 1);
  return t.split('|').map((c) {
    final cell = c.trim();
    final left = cell.startsWith(':');
    final right = cell.endsWith(':');
    if (left && right) return 'center';
    if (right) return 'right';
    return 'left';
  }).toList();
}

List<String> _splitTableRow(String line) {
  final cells = <String>[];
  final buf = StringBuffer();
  var escaped = false;
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') && !t.endsWith('\\|')) {
    t = t.substring(0, t.length - 1);
  }
  for (var k = 0; k < t.length; k++) {
    final ch = t[k];
    if (escaped) {
      buf.write(ch);
      escaped = false;
    } else if (ch == '\\') {
      escaped = true;
    } else if (ch == '|') {
      cells.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  if (escaped) buf.write('\\');
  cells.add(buf.toString().trim());
  return cells;
}

String _tableToHtml(List<String> rows, List<String> aligns) {
  // rows[0] is the header; the separator line was consumed by the caller.
  final out = StringBuffer('<table><thead><tr>');
  final head = _splitTableRow(rows[0]);
  for (var c = 0; c < head.length; c++) {
    final align = c < aligns.length ? aligns[c] : 'left';
    final style = align == 'left' ? '' : ' style="text-align: $align;"';
    out.write('<th$style>${_escape(head[c])}</th>');
  }
  out.write('</tr></thead><tbody>');
  for (var r = 1; r < rows.length; r++) {
    final cells = _splitTableRow(rows[r]);
    out.write('<tr>');
    for (var c = 0; c < cells.length; c++) {
      final align = c < aligns.length ? aligns[c] : 'left';
      final style = align == 'left' ? '' : ' style="text-align: $align;"';
      out.write('<td$style>${_escape(cells[c])}</td>');
    }
    out.write('</tr>');
  }
  out.write('</tbody></table>');
  return out.toString();
}

bool _isRawBlockStart(String trimmed) {
  final m = RegExp(r'^<(/?)([a-zA-Z][\w:.-]*)').firstMatch(trimmed);
  if (m == null) return false;
  const inlineKnown = {
    'a',
    'b',
    'strong',
    'i',
    'em',
    'u',
    's',
    'code',
    'span',
    'mark',
    'font',
    'sub',
    'sup',
    'br',
    'img',
  };
  return !inlineKnown.contains(m.group(2)!.toLowerCase());
}

String _inlineToHtml(String text, _PlaceholderStore workers) {
  // Autolink <http://...> / <https://...> / <mailto:...>, stashed at once
  // so later escaping and raw-HTML extraction leave the anchor intact.
  var s = text.replaceAllMapped(RegExp(r'<((?:https?://|mailto:)[^<>\s]+)>'), (
    m,
  ) {
    final url = _escape(m.group(1)!);
    return workers.add('<a href="$url">$url</a>');
  });
  // Raw inline HTML passes through verbatim.
  s = s.replaceAllMapped(
    RegExp(r'</?[a-zA-Z][^<>]*>'),
    (m) => workers.add(m.group(0)!),
  );
  // Code spans before escaping so backtick content is literal.
  s = s.replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) {
    return workers.add('<code>${_escape(m.group(1)!)}</code>');
  });
  s = _escape(s);
  // Images (attachment ids stay in src and are mirrored to data attr).
  s = s.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\(([^)]+)\)'), (m) {
    final alt = m.group(1)!;
    final src = m.group(2)!;
    var attrs = 'src="$src" alt="$alt"';
    const prefix = 'attachment://';
    if (src.startsWith(prefix)) {
      attrs += ' data-attachment-id="${src.substring(prefix.length)}"';
    }
    return '<img $attrs />';
  });
  // Links.
  s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\(([^)]+)\)'), (m) {
    final label = m.group(1)!;
    final href = m.group(2)!;
    const prefix = 'attachment://';
    final extra = href.startsWith(prefix)
        ? ' data-attachment-id="${href.substring(prefix.length)}"'
        : '';
    return '<a href="$href"$extra>$label</a>';
  });
  // Bold, italic, strikethrough, highlight, underline.
  s = s.replaceAllMapped(RegExp(r'\*\*([^*]+)\*\*'), (m) {
    return '<strong>${m.group(1)}</strong>';
  });
  s = s.replaceAllMapped(RegExp(r'__([^_]+)__'), (m) {
    return '<strong>${m.group(1)}</strong>';
  });
  s = s.replaceAllMapped(RegExp(r'\*([^*]+)\*'), (m) {
    return '<em>${m.group(1)}</em>';
  });
  s = s.replaceAllMapped(
    RegExp(r'(^|[^\w])_([^_\n]+)_([^\w]|$)'),
    (m) => '${m.group(1)}<em>${m.group(2)}</em>${m.group(3)}',
  );
  s = s.replaceAllMapped(RegExp(r'~~([^~]+)~~'), (m) {
    return '<s>${m.group(1)}</s>';
  });
  s = s.replaceAllMapped(RegExp(r'==([^=]+)=='), (m) {
    return '<mark>${m.group(1)}</mark>';
  });
  s = s.replaceAllMapped(RegExp(r'\+\+([^+]+)\+\+'), (m) {
    return '<u>${m.group(1)}</u>';
  });
  // Soft breaks inside a paragraph.
  s = s.replaceAll('\n', '<br />');
  return s;
}

// ---------------------------------------------------------------------------
// HTML -> Markdown.
// ---------------------------------------------------------------------------

/// Ink regions (`<ink>`, `<one:Ink...>`) are opaque: stash verbatim.
String _extractInk(
  String text,
  _PlaceholderStore workers,
  List<String> preserved,
  List<String> warnings,
) {
  final inkRe = RegExp(
    r'<(?:one:)?ink[\w:.-]*\b[^>]*>[\s\S]*?</(?:one:)?ink[\w:.-]*\s*>|'
    r'<(?:one:)?ink[\w:.-]*\b[^>]*/>',
    caseSensitive: false,
  );
  return text.replaceAllMapped(inkRe, (m) {
    final raw = m.group(0)!;
    preserved.add(raw);
    warnings.add('ink preserved verbatim');
    final fence = '```onenote-ink\n$raw\n```';
    return '\n\n${workers.add(fence)}\n\n';
  });
}

String _extractPre(String text, _PlaceholderStore workers) {
  return text.replaceAllMapped(
    RegExp(r'<pre[^>]*>([\s\S]*?)</pre\s*>', caseSensitive: false),
    (m) {
      var inner = m.group(1)!;
      var info = '';
      final codeMatch = RegExp(
        r'<code[^>]*>([\s\S]*)</code\s*>',
        caseSensitive: false,
      ).firstMatch(inner);
      if (codeMatch != null) {
        final tag = RegExp(
          r'<code([^>]*)>',
          caseSensitive: false,
        ).firstMatch(inner);
        final cls = tag == null
            ? ''
            : _parseAttrs(tag.group(0)!)['class'] ?? '';
        final lang = RegExp(r'language-(\S+)').firstMatch(cls)?.group(1);
        if (lang != null) info = lang;
        inner = codeMatch.group(1)!;
      }
      inner = _stripTags(inner, null).trim();
      inner = _unescape(inner);
      final fence = '```$info\n$inner\n```';
      return '\n\n${workers.add(fence)}\n\n';
    },
  );
}

String _tablesToMarkdown(String text, List<String> warnings) {
  return text.replaceAllMapped(
    RegExp(r'<table[^>]*>([\s\S]*?)</table\s*>', caseSensitive: false),
    (m) {
      final body = m.group(1)!;
      final rowRe = RegExp(
        r'<tr[^>]*>([\s\S]*?)</tr\s*>',
        caseSensitive: false,
      );
      final cellRe = RegExp(
        r'<(th|td)([^>]*)>([\s\S]*?)</\1\s*>',
        caseSensitive: false,
      );
      final rows = <List<String>>[];
      final aligns = <String>[];
      var first = true;
      for (final row in rowRe.allMatches(body)) {
        final cells = <String>[];
        for (final cell in cellRe.allMatches(row.group(1)!)) {
          var inner = _inlineHtmlToMd(cell.group(3)!, null, null).trim();
          inner = inner.replaceAll('|', '\\|');
          cells.add(inner);
          if (first) {
            final style = _parseAttrs(cell.group(0)!)['style'] ?? '';
            final a = RegExp(
              r'text-align\s*:\s*(center|right)',
              caseSensitive: false,
            ).firstMatch(style)?.group(1)?.toLowerCase();
            aligns.add(a ?? 'left');
          }
        }
        first = false;
        if (cells.isNotEmpty) rows.add(cells);
      }
      if (rows.isEmpty) return '';
      final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
      String sep(String a) =>
          a == 'center' ? ':---:' : (a == 'right' ? '---:' : '---');
      final buf = StringBuffer('\n\n');
      String fmt(List<String> r) {
        final cells = List<String>.from(r);
        while (cells.length < width) {
          cells.add('');
        }
        return '| ${cells.join(' | ')} |';
      }

      buf.writeln(fmt(rows.first));
      buf.writeln(
        '| ${List<String>.generate(width, (k) => sep(k < aligns.length ? aligns[k] : 'left')).join(' | ')} |',
      );
      for (var k = 1; k < rows.length; k++) {
        buf.writeln(fmt(rows[k]));
      }
      warnings.add('table converted to GFM pipe table');
      return '$buf';
    },
  );
}

String _blocksToMarkdown(
  String text,
  _PlaceholderStore workers,
  List<String> preserved,
  List<String> warnings,
) {
  var s = text;
  s = s.replaceAllMapped(
    RegExp(r'<h([1-6])[^>]*>([\s\S]*?)</h\1\s*>', caseSensitive: false),
    (m) {
      final inner = _inlineHtmlToMd(m.group(2)!, preserved, warnings).trim();
      return '\n\n${'#' * int.parse(m.group(1)!)} $inner\n\n';
    },
  );
  s = s.replaceAll(RegExp(r'<hr[^>]*/?>', caseSensitive: false), '\n\n---\n\n');
  s = _convertQuotes(s, preserved, warnings);
  s = _convertLists(s, 0, preserved, warnings, false);
  // Paragraphs and divs resolve inside-out so nested wrappers unwind
  // without leaving stray closing tags behind.
  var prevBlocks = '';
  var blockGuard = 0;
  while (s != prevBlocks && blockGuard++ < 10) {
    prevBlocks = s;
    s = s.replaceAllMapped(
      RegExp(r'<p[^>]*>([\s\S]*?)</p\s*>', caseSensitive: false),
      (m) {
        final attrs = _parseAttrs(m.group(0)!);
        final inner = _inlineHtmlToMd(m.group(1)!, preserved, warnings).trim();
        final tag = (attrs['data-tag'] ?? '').toLowerCase();
        if (tag == 'todo:checked' || tag == 'todo:unchecked') {
          final box = tag == 'todo:checked' ? '[x]' : '[ ]';
          return '\n\n- $box $inner\n\n';
        }
        return '\n\n$inner\n\n';
      },
    );
    s = s.replaceAllMapped(
      RegExp(r'<div[^>]*>([\s\S]*?)</div\s*>', caseSensitive: false),
      (m) =>
          '\n\n${_inlineHtmlToMd(m.group(1)!, preserved, warnings).trim()}\n\n',
    );
  }
  // Convert any leftover inline elements (images, links, objects, ...)
  // that were not wrapped in a block, then preserve the rest verbatim.
  s = _inlineHtmlToMd(s, preserved, warnings);
  // Unknown/unsupported block elements become opaque verbatim fences.
  s = _preserveUnknownBlocks(s, workers, preserved, warnings);
  return s;
}

String _convertQuotes(
  String text,
  List<String>? preserved,
  List<String>? warnings,
) {
  return text.replaceAllMapped(
    RegExp(
      r'<blockquote[^>]*>([\s\S]*?)</blockquote\s*>',
      caseSensitive: false,
    ),
    (m) {
      final inner = _inlineHtmlToMd(m.group(1)!, preserved, warnings).trim();
      final quoted = inner
          .split('\n')
          .map((l) => l.isEmpty ? '>' : '> $l')
          .join('\n');
      return '\n\n$quoted\n\n';
    },
  );
}

/// Recursively converts outermost `<ul>`/`<ol>` lists to Markdown.
/// [compact] (used for nested lists inside an item) separates with single
/// newlines so the item round-trips without blank lines splitting the list.
String _convertLists(
  String text,
  int depth,
  List<String>? preserved,
  List<String>? warnings, [
  bool compact = false,
]) {
  var s = text;
  final openRe = RegExp(r'<(ul|ol)\b[^>]*>', caseSensitive: false);
  var guard = 0;
  while (true) {
    final open = openRe.firstMatch(s);
    if (open == null || guard++ > 200) break;
    final ordered = open.group(1)!.toLowerCase() == 'ol';
    final close = _findMatchingClose(s, open.end, open.group(1)!);
    if (close == null) break;
    final inner = s.substring(open.end, close.start);
    final md = _listInnerToMd(inner, ordered, depth, preserved, warnings);
    final pad = compact ? '\n' : '\n\n';
    s =
        '${s.substring(0, open.start)}$pad$md$pad'
        '${s.substring(close.end)}';
  }
  return s;
}

/// Finds the close tag matching the open list at [from], honouring nesting.
RegExpMatch? _findMatchingClose(String s, int from, String tag) {
  final re = RegExp('<(/?)$tag\\b[^>]*>', caseSensitive: false);
  var depth = 1;
  for (final m in re.allMatches(s, from)) {
    if (m.group(1) == '/') {
      depth--;
      if (depth == 0) return m;
    } else {
      depth++;
    }
  }
  return null;
}

String _listInnerToMd(
  String inner,
  bool ordered,
  int depth,
  List<String>? preserved,
  List<String>? warnings,
) {
  final items = _splitTopItems(inner);
  final buf = StringBuffer();
  var n = 1;
  final pad = '  ' * depth;
  for (final item in items) {
    final liMatch = RegExp(
      r'<li([^>]*)>([\s\S]*)</li\s*>$',
      caseSensitive: false,
    ).firstMatch(item);
    var attrs = <String, String>{};
    var content = item;
    if (liMatch != null) {
      attrs = _parseAttrs('<li${liMatch.group(1)}>');
      content = liMatch.group(2)!;
    }
    // Nested lists first (recursion), then inline formatting.
    content = _convertLists(content, depth + 1, preserved, warnings, true);
    content = _convertQuotes(content, preserved, warnings);
    var text = _inlineHtmlToMd(content, preserved, warnings).trim();
    // Collapse the padding the nested conversion added so the item stays
    // one logical block (`- a` + indented children, no blank lines).
    text = text.replaceAll(
      RegExp(r'\n{2,}(?= *(?:- |\d+\. |- \[[ xX]\]))'),
      '\n',
    );
    final tag = (attrs['data-tag'] ?? '').toLowerCase();
    final hasCheck = RegExp(
      r'<input[^>]*type="checkbox"[^>]*>',
      caseSensitive: false,
    ).firstMatch(content);
    var checked = tag == 'todo:checked';
    var unchecked = tag == 'todo:unchecked' || tag == 'todo';
    if (hasCheck != null && !checked && !unchecked) {
      if (hasCheck.group(0)!.toLowerCase().contains('checked')) {
        checked = true;
      } else {
        unchecked = true;
      }
      text = text
          .replaceAll(
            RegExp(r'<input[^>]*type="checkbox"[^>]*>', caseSensitive: false),
            '',
          )
          .trim();
      text = _stripTags(text, null).trim();
      text = _unescape(text).trim();
    }
    // OneNote native to-do tag without a checkbox input.
    if (RegExp(
      r'<one:tag[^>]*todo[^>]*>',
      caseSensitive: false,
    ).hasMatch(content)) {
      unchecked = true;
      text = _stripTags(text, null).trim();
      text = _unescape(text).trim();
    }
    final marker = ordered ? '${n++}. ' : '- ';
    if (checked) {
      buf.writeln('$pad- [x] $text');
    } else if (unchecked) {
      buf.writeln('$pad- [ ] $text');
    } else {
      buf.writeln('$pad$marker$text');
    }
  }
  return buf.toString().trimRight();
}

/// Splits list inner HTML into top-level `<li>...</li>` chunks.
List<String> _splitTopItems(String inner) {
  final items = <String>[];
  final re = RegExp(r'<(/?)(ul|ol|li)\b[^>]*>', caseSensitive: false);
  var depth = 0;
  int? start;
  for (final m in re.allMatches(inner)) {
    final closing = m.group(1) == '/';
    final tag = m.group(2)!.toLowerCase();
    if (tag == 'li' && depth == 0) {
      if (!closing) {
        if (start != null) items.add(inner.substring(start, m.start).trim());
        start = m.start;
      } else if (start != null) {
        items.add(inner.substring(start, m.end).trim());
        start = null;
      }
    } else if (tag == 'ul' || tag == 'ol') {
      depth += closing ? -1 : 1;
    }
  }
  if (start != null) items.add(inner.substring(start).trim());
  return items;
}

/// Converts inline HTML to Markdown. Unknown inline elements pass through
/// verbatim so styled/colored text is never dropped.
String _objectToMd(String attrSource, String inner) {
  final attrs = _parseAttrs(attrSource);
  final id = attrs['data-attachment-id'];
  var src = attrs['data'] ?? '';
  if (src.isEmpty && id != null && id.isNotEmpty) {
    src = 'attachment://$id';
  }
  if (src.isEmpty) return _stripTags(inner, null);
  final label = _stripTags(inner, null).trim();
  return '[${label.isEmpty ? src : label}]($src)';
}

String _inlineHtmlToMd(String html, List<String>? preserved, List<String>? w) {
  var s = html;
  s = s.replaceAll(RegExp(r'<br[^>]*/?>', caseSensitive: false), '\n');
  // Empty Office paragraph markers carry no content.
  s = s.replaceAllMapped(
    RegExp(r'<o:p\b[^>]*>([\s\S]*?)</o:p\s*>', caseSensitive: false),
    (m) => m.group(1)!,
  );
  // Images and file resources.
  s = s.replaceAllMapped(RegExp(r'<img\b[^>]*/?>', caseSensitive: false), (m) {
    final attrs = _parseAttrs(m.group(0)!);
    final id = attrs['data-attachment-id'];
    var src = attrs['src'] ?? attrs['data-fullres-src'] ?? '';
    if (src.isEmpty && id != null && id.isNotEmpty) {
      src = 'attachment://$id';
    }
    if (src.isEmpty) return '';
    final alt = attrs['alt'] ?? '';
    return '![$alt]($src)';
  });
  s = s.replaceAllMapped(
    RegExp(r'<object\b([^>]*)>([\s\S]*?)</object\s*>', caseSensitive: false),
    (m) => _objectToMd('<object${m.group(1)}>', m.group(2)!),
  );
  s = s.replaceAllMapped(
    RegExp(r'<object\b([^>]*)/>', caseSensitive: false),
    (m) => _objectToMd('<object${m.group(1)}>', ''),
  );
  s = s.replaceAllMapped(
    RegExp(r'<a\b([^>]*)>([\s\S]*?)</a\s*>', caseSensitive: false),
    (m) {
      final attrs = _parseAttrs('<a${m.group(1)}>');
      final href = attrs['href'] ?? '';
      final label = _stripTags(m.group(2)!, null).trim();
      if (href.isEmpty) return label;
      return '[$label]($href)';
    },
  );
  s = s.replaceAllMapped(
    RegExp(r'<(strong|b)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
    (m) => '**${m.group(2)}**',
  );
  s = s.replaceAllMapped(
    RegExp(r'<(em|i)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
    (m) => '*${m.group(2)}*',
  );
  s = s.replaceAllMapped(
    RegExp(r'<u\b[^>]*>([\s\S]*?)</u\s*>', caseSensitive: false),
    (m) => '++${m.group(1)}++',
  );
  s = s.replaceAllMapped(
    RegExp(r'<(s|strike|del)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
    (m) => '~~${m.group(2)}~~',
  );
  s = s.replaceAllMapped(
    RegExp(r'<code\b[^>]*>([\s\S]*?)</code\s*>', caseSensitive: false),
    (m) => '`${m.group(1)}`',
  );
  // Highlight: <mark> or a span with a background color.
  s = s.replaceAllMapped(
    RegExp(r'<mark\b[^>]*>([\s\S]*?)</mark\s*>', caseSensitive: false),
    (m) => '==${m.group(1)}==',
  );
  // Nested spans resolve inside-out so styled wrappers never strand a
  // closing tag.
  final spanRe = RegExp(
    r'<span\b([^>]*)>([\s\S]*?)</span\s*>',
    caseSensitive: false,
  );
  for (var k = 0; k < 5 && spanRe.hasMatch(s); k++) {
    s = s.replaceAllMapped(spanRe, (m) {
      final attrs = _parseAttrs('<span${m.group(1)}>');
      final style = (attrs['style'] ?? '').toLowerCase();
      final inner = m.group(2)!;
      final bg = RegExp(r'background(-color)?\s*:').hasMatch(style);
      final fg = RegExp(r'(^|;)\s*(color|font-family|font-size)\s*:')
          .hasMatch(style);
      if (bg && !fg) return '==$inner==';
      if (!bg && !fg) return inner;
      // Styled text Markdown cannot represent: verbatim passthrough with
      // normalized (sorted) declarations for deterministic output.
      final norm = _normStyle(attrs['style'] ?? '');
      return '<span style="$norm">$inner</span>';
    });
  }
  s = s.replaceAllMapped(
    RegExp(r'<font\b([^>]*)>([\s\S]*?)</font\s*>', caseSensitive: false),
    (m) {
      final attrs = _parseAttrs('<font${m.group(1)}>');
      final keys = attrs.keys.toList()..sort();
      final out = keys.map((k) => ' $k="${attrs[k]}"').join();
      return '<font$out>${m.group(2)}</font>';
    },
  );
  s = s.replaceAllMapped(
    RegExp(r'<(sub|sup)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
    (m) => '<${m.group(1)}>${m.group(2)}</${m.group(1)}>',
  );
  return s;
}

/// Inline tags: styling passthroughs created by [_inlineHtmlToMd] are
/// stashed under placeholders so [_stripTags] never eats intentional
/// verbatim markup. Structural/block tags fall through to [knownBlocks].
const _knownInline = {
  'a',
  'span',
  'strong',
  'b',
  'em',
  'i',
  'u',
  's',
  'strike',
  'del',
  'code',
  'mark',
  'font',
  'sub',
  'sup',
  'img',
  'br',
  'object',
  'input',
  'one:tag',
  'o:p',
};

const _knownBlocks = {
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'p',
  'div',
  'ul',
  'ol',
  'li',
  'blockquote',
  'pre',
  'table',
  'thead',
  'tbody',
  'tr',
  'th',
  'td',
  'hr',
  'title',
  'head',
  'body',
  'html',
};

/// Stashes intentional inline passthroughs and wraps remaining unknown
/// block-level elements verbatim in `onenote-raw`.
String _preserveUnknownBlocks(
  String text,
  _PlaceholderStore workers,
  List<String> preserved,
  List<String> warnings,
) {
  var s = text;
  final tagRe = RegExp(
    r'<([a-zA-Z][\w:.-]*)(\s[^>]*)?>([\s\S]*?)</\1\s*>|'
    r'<([a-zA-Z][\w:.-]*)(\s[^>]*)?/>',
    caseSensitive: false,
  );
  var guard = 0;
  var start = 0;
  while (guard++ < 500) {
    RegExpMatch? m;
    for (final cand in tagRe.allMatches(s)) {
      if (cand.start >= start) {
        m = cand;
        break;
      }
    }
    if (m == null) break;
    final tag = (m.group(1) ?? m.group(4)!).toLowerCase();
    final raw = m.group(0)!;
    if (_knownInline.contains(tag)) {
      // Intentional verbatim markup: hide from the final tag strip.
      s = s.substring(0, m.start) + workers.add(raw) + s.substring(m.end);
      start = m.start;
      continue;
    }
    if (_knownBlocks.contains(tag)) {
      // Known wrapper with unhandled shape: drop the tags, keep text.
      final inner = m.group(3) ?? '';
      s = s.substring(0, m.start) + inner + s.substring(m.end);
      start = m.start;
      continue;
    }
    preserved.add(raw);
    warnings.add('unknown <$tag> preserved verbatim');
    final fence = '```onenote-raw\n$raw\n```';
    s = '${s.substring(0, m.start)}\n\n${workers.add(fence)}\n\n${s.substring(m.end)}';
    start = m.start;
  }
  return s;
}

/// Removes any tags left after conversion (warns so loss is visible).
String _stripTags(String text, List<String>? warnings) {
  final left = RegExp(r'</?[a-zA-Z][^<>]*>').allMatches(text).toList();
  if (left.isNotEmpty && warnings != null) {
    warnings.add('${left.length} unsupported tag(s) dropped');
  }
  return text.replaceAll(RegExp(r'</?[a-zA-Z][^<>]*>'), '');
}
