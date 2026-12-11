// Shared helpers for event/task bodies (plain text <-> small HTML subset).
//
// Pure Dart, dependency-free, no Flutter imports. Used by calendar/task sync
// mappers that only need formatted text without pulling in the OneNote
// converter. No provider coupling: input and output are plain strings.

/// Converts plain text to a small safe HTML fragment.
///
/// Blank-line separated paragraphs become `<p>` elements, single newlines
/// become `<br />`, and bare http(s) URLs become links. Returns `''` for
/// blank input.
String plainTextToHtml(String text) {
  if (text.trim().isEmpty) return '';
  final paras = text.replaceAll('\r\n', '\n').split(RegExp(r'\n{2,}'));
  final out = StringBuffer();
  for (final para in paras) {
    final trimmed = para.trim();
    if (trimmed.isEmpty) continue;
    final escaped = _escapeHtml(trimmed);
    final linked = escaped.replaceAllMapped(
      RegExp(r'(https?://[^\s<]+)'),
      (m) => '<a href="${m.group(1)}">${m.group(1)}</a>',
    );
    out.write('<p>${linked.replaceAll('\n', '<br />')}</p>');
  }
  return out.toString();
}

/// Converts an HTML fragment to plain text.
///
/// Block boundaries become newlines, `<br>` becomes a newline, list items
/// gain a `- ` prefix, entities are decoded, remaining tags dropped.
String htmlToPlainText(String html) {
  var s = html.replaceAll('\r\n', '\n');
  s = s.replaceAll(RegExp(r'<br[^>]*/?>', caseSensitive: false), '\n');
  s = s.replaceAllMapped(
    RegExp(r'<li[^>]*>', caseSensitive: false),
    (_) => '\n- ',
  );
  s = s.replaceAll(
    RegExp(
      r'</(p|div|h[1-6]|li|tr|blockquote|ul|ol|table|section|article)\s*>',
      caseSensitive: false,
    ),
    '\n',
  );
  s = s.replaceAll(RegExp(r'</?[a-zA-Z][^<>]*>'), '');
  s = _unescapeHtml(s);
  s = s.split('\n').map((l) => l.trimRight()).join('\n');
  // List items stay one logical block: no blank line between siblings.
  s = s.replaceAllMapped(RegExp(r'\n\n+(- )'), (m) => '\n${m.group(1)}');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

/// Sanitizes an HTML fragment for event/task bodies.
///
/// Removes `<script>`/`<style>` elements (with content), comments, event
/// handler attributes (`on*`), unsafe `href`/`src` schemes (only http,
/// https, mailto, attachment and image data URLs survive) and dangerous CSS
/// (`expression(`, `javascript:`, `url(`). Keeps safe formatting tags;
/// disallowed tags are unwrapped (children kept). Deterministic: attribute
/// order is preserved, no ids or timestamps are added.
String sanitizeBodyHtml(String html) {
  var s = html.replaceAll('\r\n', '\n');
  // Comments and active content go first, with their contents.
  s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  s = s.replaceAll(
    RegExp(r'<script\b[^>]*>[\s\S]*?</script\s*>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<style\b[^>]*>[\s\S]*?</style\s*>', caseSensitive: false),
    '',
  );
  // Scrub tags one by one: keep allowlisted tags with safe attrs only.
  s = s.replaceAllMapped(
    RegExp(
      r'</?([a-zA-Z][\w:.-]*)((?:\s+[\w:.-]+(?:\s*=\s*(?:"[^"]*"|'
      r"'[^']*'|[^\s>]+))?)*)\s*/?>",
    ),
    (m) {
      final full = m.group(0)!;
      final tag = m.group(1)!.toLowerCase();
      final closing = full.startsWith('</');
      if (!_allowedTags.contains(tag)) return closing ? '' : '';
      if (closing) return '</$tag>';
      final selfClose = full.endsWith('/>') && _voidTags.contains(tag);
      final attrs = _safeAttrs(tag, m.group(2)!);
      return selfClose ? '<$tag$attrs />' : '<$tag$attrs>';
    },
  );
  // Collapse whitespace-only fallout between blocks deterministically.
  s = s.replaceAll(RegExp(r'[ \t]+\n'), '\n');
  return s.trim();
}

/// Reports whether an edited body differs from the stored one.
///
/// Both values may independently be plain text or HTML; HTML is reduced via
/// [htmlToPlainText] first and whitespace runs are normalized, so cosmetic
/// markup differences do not count as edits. Null and blank are equal.
bool bodyWasEdited(String? before, String? after) {
  return _normBody(before) != _normBody(after);
}

String _normBody(String? value) {
  if (value == null) return '';
  var s = value.trim();
  if (s.isEmpty) return '';
  if (s.contains('<') && s.contains('>')) s = htmlToPlainText(s);
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

const _allowedTags = {
  'a',
  'b',
  'strong',
  'i',
  'em',
  'u',
  's',
  'strike',
  'del',
  'code',
  'pre',
  'blockquote',
  'p',
  'br',
  'ul',
  'ol',
  'li',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'hr',
  'img',
  'table',
  'thead',
  'tbody',
  'tr',
  'th',
  'td',
  'span',
  'mark',
  'font',
  'sub',
  'sup',
  'div',
};

const _voidTags = {'br', 'hr', 'img'};

String _safeAttrs(String tag, String raw) {
  final out = StringBuffer();
  final re = RegExp(
    r'''([\w:.-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?''',
  );
  for (final m in re.allMatches(raw)) {
    final name = m.group(1)!.toLowerCase();
    // Event handlers and scripting surfaces never survive.
    if (name.startsWith('on')) continue;
    if (name == 'style') {
      final v = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      final sanitized = _sanitizeStyle(v);
      if (sanitized == null || sanitized.isEmpty) continue;
      out.write(' style="${_escapeAttr(sanitized)}"');
      continue;
    }
    switch (tag) {
      case 'a':
        if (name == 'href') {
          final v = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
          if (!_safeLink(v)) continue;
          out.write(' href="${_escapeAttr(v)}"');
        } else if (name == 'title') {
          out.write(
            ' title="${_escapeAttr(m.group(2) ?? m.group(3) ?? m.group(4) ?? '')}"',
          );
        } else if (name == 'data-attachment-id') {
          out.write(
            ' data-attachment-id="${_escapeAttr(m.group(2) ?? m.group(3) ?? m.group(4) ?? '')}"',
          );
        }
      case 'img':
        if (name == 'src') {
          final v = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
          if (!_safeSrc(v)) continue;
          out.write(' src="${_escapeAttr(v)}"');
        } else if (name == 'alt' || name == 'title') {
          out.write(
            ' $name="${_escapeAttr(m.group(2) ?? m.group(3) ?? m.group(4) ?? '')}"',
          );
        } else if (name == 'data-attachment-id') {
          out.write(
            ' data-attachment-id="${_escapeAttr(m.group(2) ?? m.group(3) ?? m.group(4) ?? '')}"',
          );
        }
      case 'th':
      case 'td':
        if (name == 'colspan' || name == 'rowspan') {
          out.write(
            ' $name="${_escapeAttr(m.group(2) ?? m.group(3) ?? m.group(4) ?? '')}"',
          );
        }
      default:
        continue;
    }
  }
  return out.toString();
}

bool _safeLink(String v) {
  final t = v.trim().toLowerCase();
  return t.startsWith('http://') ||
      t.startsWith('https://') ||
      t.startsWith('mailto:') ||
      t.startsWith('attachment://');
}

bool _safeSrc(String v) {
  final t = v.trim().toLowerCase();
  return _safeLink(v) || t.startsWith('data:image/');
}

const _safeStyleProperties = <String>{
  'color',
  'background-color',
  'font-size',
  'font-family',
  'font-style',
  'font-weight',
  'font-variant',
  'text-decoration',
  'text-align',
  'line-height',
  'letter-spacing',
  'white-space',
  'vertical-align',
};

/// Sanitizes a CSS style attribute value.
///
/// Only allowlisted properties survive. Each declaration value is normalized
/// for danger detection (CSS escapes decoded, comments stripped, whitespace
/// collapsed, lowercased); a declaration or the whole attribute is dropped
/// when it contains dangerous tokens or any leftover backslash. Accepted
/// declarations are emitted as `prop: value;` in declaration order.
String? _sanitizeStyle(String raw) {
  final accepted = <String>[];
  for (final decl in raw.split(';')) {
    final colon = decl.indexOf(':');
    if (colon < 0) continue;
    final prop = decl.substring(0, colon).trim().toLowerCase();
    final value = decl.substring(colon + 1).trim();
    if (prop.isEmpty || value.isEmpty) continue;
    if (!_safeStyleProperties.contains(prop)) continue;
    final normalized = _normalizeCssValueForCheck(value);
    if (normalized.contains('\\')) return null;
    const dangerousTokens = <String>[
      'url(',
      'expression(',
      'binding(',
      'behavior',
      'javascript:',
      '@import',
      'vbscript:',
    ];
    for (final token in dangerousTokens) {
      if (normalized.contains(token)) return null;
    }
    accepted.add('$prop: $value;');
  }
  if (accepted.isEmpty) return '';
  return accepted.join(' ');
}

String _normalizeCssValueForCheck(String value) {
  var s = _decodeCssEscapes(value);
  s = s.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  s = s.replaceAll(RegExp(r'\s+'), '');
  return s.toLowerCase();
}

String _decodeCssEscapes(String value) {
  var s = value.replaceAllMapped(RegExp(r'\\([0-9a-fA-F]{1,6})\s?'), (m) {
    final codePoint = int.parse(m.group(1)!, radix: 16);
    return String.fromCharCode(codePoint);
  });
  s = s.replaceAllMapped(RegExp(r'\\(.)', dotAll: true), (m) => m.group(1)!);
  return s;
}

String _escapeHtml(String text) {
  return text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

String _escapeAttr(String text) {
  return _escapeHtml(text).replaceAll("'", '&#39;');
}

String _unescapeHtml(String text) {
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
