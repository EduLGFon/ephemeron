// Opt-in OneNote note sync. Maps local folders to OneNote sections and local
// notes to pages, converting Markdown <-> OneNote HTML. Offline-first: only
// runs when the user enables it and a Microsoft account is signed in.
import '../../../core/ids/ids.dart';
import '../../../data/drift/app_database.dart';
import 'microsoft_graph_client.dart';
import 'onenote/engine.dart';

/// Result of one OneNote sync pass.
class OneNoteSyncResult {
  const OneNoteSyncResult({
    required this.notebookId,
    required this.sections,
    required this.pagesPulled,
    required this.pagesPushed,
    required this.authFailure,
    this.deleteFailures = 0,
  });

  final String notebookId;
  final int sections;
  final int pagesPulled;
  final int pagesPushed;
  final bool authFailure;
  final int deleteFailures;
}

/// Engine entry point. Static convenience matches the foundation stub
/// contract; an instance [syncNow] is also available.
class OneNoteSyncEngine {
  OneNoteSyncEngine(this._db, this._client, this.account);

  final AppDatabase _db;
  final MicrosoftGraphRequestClient _client;
  final String account;

  bool _authFailure = false;
  bool get authFailure => _authFailure;

  static Future<OneNoteSyncResult> syncAccount(
    AppDatabase db,
    MicrosoftGraphRequestClient client,
    String account, {
    bool enabled = false,
  }) async {
    if (!enabled) {
      return const OneNoteSyncResult(
        notebookId: '',
        sections: 0,
        pagesPulled: 0,
        pagesPushed: 0,
        authFailure: false,
      );
    }
    return OneNoteSyncEngine(db, client, account).syncNow();
  }

  Future<OneNoteSyncResult> syncNow() async {
    _authFailure = false;
    try {
      return await OneNoteEngine(
        db: _db,
        client: _client,
        account: account,
      ).run();
    } on MicrosoftGraphException catch (e) {
      if (e.isUnauthorized || e.isForbidden) {
        _authFailure = true;
        return OneNoteSyncResult(
          notebookId: '',
          sections: 0,
          pagesPulled: 0,
          pagesPushed: 0,
          authFailure: true,
        );
      }
      rethrow;
    }
  }

  String newIdValue() => newId();

  // --- Markdown <-> OneNote HTML conversion ---

  static String markdownToHtml(String markdown) => _markdownToHtml(markdown);

  static String htmlToMarkdown(String html) => _htmlToMarkdown(html);

  static String _markdownToHtml(String markdown) {
    final lines = markdown.split('\n');
    final out = StringBuffer();
    bool inUl = false;
    bool inOl = false;
    bool inQuote = false;
    bool inPre = false;
    void closeBlocks() {
      if (inUl) {
        out.write('</ul>');
        inUl = false;
      }
      if (inOl) {
        out.write('</ol>');
        inOl = false;
      }
      if (inQuote) {
        out.write('</blockquote>');
        inQuote = false;
      }
    }

    for (final rawLine in lines) {
      final line = rawLine;
      final trimmed = line.trim();
      if (trimmed.startsWith('```')) {
        closeBlocks();
        if (!inPre) {
          out.write('<pre><code>');
          inPre = true;
        } else {
          out.write('</code></pre>');
          inPre = false;
        }
        continue;
      }
      if (inPre) {
        out.write(_escape(line));
        out.write('\n');
        continue;
      }
      if (trimmed.isEmpty) {
        closeBlocks();
        continue;
      }
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
      if (heading != null) {
        closeBlocks();
        final level = heading.group(1)!.length;
        out.write('<h$level>${_inline(heading.group(2)!)}</h$level>');
        continue;
      }
      if (trimmed.startsWith('>')) {
        if (!inQuote) {
          closeBlocks();
          out.write('<blockquote>');
          inQuote = true;
        }
        out.write(_inline(trimmed.substring(1).trim()));
        out.write('<br>');
        continue;
      } else if (inQuote) {
        out.write('</blockquote>');
        inQuote = false;
      }
      final ulMatch = RegExp(r'^[-*]\s+(.*)$').firstMatch(trimmed);
      if (ulMatch != null) {
        if (!inUl) {
          closeBlocks();
          out.write('<ul>');
          inUl = true;
        }
        out.write('<li>${_inline(ulMatch.group(1)!)}</li>');
        continue;
      }
      final olMatch = RegExp(r'^\d+\.\s+(.*)$').firstMatch(trimmed);
      if (olMatch != null) {
        if (!inOl) {
          closeBlocks();
          out.write('<ol>');
          inOl = true;
        }
        out.write('<li>${_inline(olMatch.group(1)!)}</li>');
        continue;
      }
      closeBlocks();
      out.write('<p>${_inline(line)}</p>');
    }
    closeBlocks();
    if (inPre) out.write('</code></pre>');
    return out.toString();
  }

  static String _inline(String text) {
    var s = _escape(text);
    s = s.replaceAllMapped(
      RegExp(r'`([^`]+)`'),
      (m) => '<code>${m.group(1)}</code>',
    );
    s = s.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => '<a href="${m.group(2)}">${m.group(1)}</a>',
    );
    s = s.replaceAllMapped(
      RegExp(r'\*\*([^*]+)\*\*'),
      (m) => '<strong>${m.group(1)}</strong>',
    );
    s = s.replaceAllMapped(
      RegExp(r'__([^_]+)__'),
      (m) => '<strong>${m.group(1)}</strong>',
    );
    s = s.replaceAllMapped(
      RegExp(r'\*([^*]+)\*'),
      (m) => '<em>${m.group(1)}</em>',
    );
    s = s.replaceAllMapped(
      RegExp(r'_([^_]+)_'),
      (m) => '<em>${m.group(1)}</em>',
    );
    return s;
  }

  static String _htmlToMarkdown(String html) {
    var s = html;
    s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    s = s.replaceAllMapped(
      RegExp(r'<h([1-6])[^>]*>(.*?)</h\1>', dotAll: true, caseSensitive: false),
      (m) => '${'#' * int.parse(m.group(1)!)} ${m.group(2)!.trim()}\n\n',
    );
    // Ordered lists keep their numbering.
    s = s.replaceAllMapped(
      RegExp(r'<ol[^>]*>(.*?)</ol>', dotAll: true, caseSensitive: false),
      (m) {
        final items = RegExp(
          r'<li[^>]*>(.*?)</li>',
          dotAll: true,
          caseSensitive: false,
        ).allMatches(m.group(1)!).toList();
        final buf = StringBuffer();
        var i = 1;
        for (final it in items) {
          buf.write('$i. ${it.group(1)!.trim()}\n');
          i++;
        }
        return buf.toString();
      },
    );
    s = s.replaceAllMapped(
      RegExp(r'<li[^>]*>(.*?)</li>', dotAll: true, caseSensitive: false),
      (m) => '- ${m.group(1)!.trim()}\n',
    );
    s = s.replaceAll(RegExp(r'</?(ul|ol)[^>]*>', caseSensitive: false), '');
    s = s.replaceAllMapped(
      RegExp(
        r'<blockquote[^>]*>(.*?)</blockquote>',
        dotAll: true,
        caseSensitive: false,
      ),
      (m) => '> ${m.group(1)!.trim()}\n\n',
    );
    s = s.replaceAllMapped(
      RegExp(r'<p[^>]*>(.*?)</p>', dotAll: true, caseSensitive: false),
      (m) => '${m.group(1)!.trim()}\n\n',
    );
    s = s.replaceAllMapped(
      RegExp(
        r'<a[^>]*href="([^"]*)"[^>]*>(.*?)</a>',
        dotAll: true,
        caseSensitive: false,
      ),
      (m) => '[${m.group(2)}](${m.group(1)})',
    );
    s = s.replaceAllMapped(
      RegExp(
        r'<(strong|b)[^>]*>(.*?)</\1>',
        dotAll: true,
        caseSensitive: false,
      ),
      (m) => '**${m.group(2)}**',
    );
    s = s.replaceAllMapped(
      RegExp(r'<(em|i)[^>]*>(.*?)</\1>', dotAll: true, caseSensitive: false),
      (m) => '*${m.group(2)}*',
    );
    s = s.replaceAllMapped(
      RegExp(r'<code[^>]*>(.*?)</code>', dotAll: true, caseSensitive: false),
      (m) => '`${m.group(1)}`',
    );
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    s = _unescape(s);
    // Collapse 3+ newlines.
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return s.trim();
  }

  static String _escape(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
  }

  static String _unescape(String text) {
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
}

// Top-level conversion entry points.
String markdownToHtml(String markdown) =>
    OneNoteSyncEngine.markdownToHtml(markdown);
String htmlToMarkdown(String html) => OneNoteSyncEngine.htmlToMarkdown(html);
