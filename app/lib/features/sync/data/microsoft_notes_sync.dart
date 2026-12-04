// Opt-in OneNote note sync. Maps local folders to OneNote sections and local
// notes to pages, converting Markdown <-> OneNote HTML. Offline-first: only
// runs when the user enables it and a Microsoft account is signed in.
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/ids/ids.dart';
import '../../../core/time/time.dart';
import '../../../data/drift/app_database.dart';
import 'microsoft_graph_client.dart';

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
      return await _run();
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

  Future<OneNoteSyncResult> _run() async {
    // 1. Notebook.
    final notebooksResp = await _client.requestJson(
      'GET',
      '/me/onenote/notebooks',
    );
    final notebooks = _list(notebooksResp);
    Map<String, dynamic>? notebook;
    for (final n in notebooks) {
      if (n['displayName'] == 'Ephemeron') {
        notebook = n;
        break;
      }
    }
    notebook ??= await _client.requestJson(
      'POST',
      '/me/onenote/notebooks',
      body: const {'displayName': 'Ephemeron'},
    );
    final notebookId = notebook['id'] as String;

    // 2. Remote sections.
    final sectionsResp = await _client.requestJson(
      'GET',
      '/me/onenote/notebooks/$notebookId/sections',
    );
    final remoteSections = _list(sectionsResp);
    final sectionByName = <String, Map<String, dynamic>>{};
    for (final s in remoteSections) {
      final name = (s['displayName'] as String?) ?? '';
      if (name.isNotEmpty) sectionByName[name] = s;
    }

    Future<String> ensureSection(String name) async {
      final existing = sectionByName[name];
      if (existing != null) return existing['id'] as String;
      final created = await _client.requestJson(
        'POST',
        '/me/onenote/notebooks/$notebookId/sections',
        body: {'displayName': name},
      );
      sectionByName[name] = created;
      remoteSections.add(created);
      return created['id'] as String;
    }

    const notesSectionName = 'Notes';
    final notesSectionId = await ensureSection(notesSectionName);

    // 3. Local folders.
    var folders = await _allFolders();
    final byId = <String, Folder>{for (final f in folders) f.id: f};

    // Flattening limitation: OneNote sections are flat, so nested local
    // folders are flattened into a single "Parent / Child" section name.
    // Deep nesting is not represented as nested sections.
    String sectionNameForFolder(String folderId) {
      final parts = <String>[];
      String? cur = folderId;
      final seen = <String>{};
      while (cur != null && !seen.contains(cur)) {
        seen.add(cur);
        final f = byId[cur];
        if (f == null) break;
        parts.insert(0, f.name);
        cur = f.parentId;
      }
      if (parts.isEmpty) return notesSectionName;
      return parts.join(' / ');
    }

    // Ensure a section for every local folder.
    final folderSectionId = <String, String>{};
    for (final f in folders) {
      // Account guard: only stamp folders owned by this account or unowned.
      // Never clobber another account's folder stamp.
      if (f.microsoftAccount != null && f.microsoftAccount != account) continue;
      final name = sectionNameForFolder(f.id);
      final sid = await ensureSection(name);
      folderSectionId[f.id] = sid;
      final desiredRemoteId = f.remoteId ?? sid;
      final changed =
          f.microsoftAccount != account ||
          f.remoteId != desiredRemoteId ||
          f.onenoteNotebookId != notebookId ||
          f.onenoteSectionId != sid;
      if (changed) {
        await (_db.update(_db.folders)..where((t) => t.id.equals(f.id))).write(
          FoldersCompanion(
            microsoftAccount: Value(account),
            remoteId: Value(desiredRemoteId),
            remoteEtag: Value(f.remoteEtag),
            onenoteNotebookId: Value(notebookId),
            onenoteSectionId: Value(sid),
            updatedAt: Value(nowMs()),
          ),
        );
      }
    }

    // Remote sections without a local folder -> top-level local folder.
    for (final s in List<Map<String, dynamic>>.from(remoteSections)) {
      final sid = s['id'] as String;
      final name = (s['displayName'] as String?) ?? '';
      if (name.isEmpty || name == notesSectionName) continue;
      final exists =
          folders.any((f) => f.onenoteSectionId == sid || f.remoteId == sid) ||
          folders.any((f) => sectionNameForFolder(f.id) == name);
      if (exists) continue;
      final newId = newIdValue();
      await _db
          .into(_db.folders)
          .insert(
            FoldersCompanion.insert(
              id: newId,
              parentId: const Value(null),
              name: name,
              createdAt: nowMs(),
              updatedAt: nowMs(),
              microsoftAccount: Value(account),
              remoteId: Value(sid),
              remoteEtag: Value(
                s['@odata.etag'] as String? ?? s['etag'] as String?,
              ),
              onenoteNotebookId: Value(notebookId),
              onenoteSectionId: Value(sid),
            ),
          );
    }

    // Refresh folders after imports.
    folders = await _allFolders();
    byId
      ..clear()
      ..addAll({for (final f in folders) f.id: f});
    for (final f in folders) {
      if (!folderSectionId.containsKey(f.id)) {
        final name = sectionNameForFolder(f.id);
        folderSectionId[f.id] =
            sectionByName[name]?['id'] as String? ?? await ensureSection(name);
      }
    }

    // 4. Pull remote pages.
    var pagesPulled = 0;
    for (final s in remoteSections) {
      final sid = s['id'] as String;
      final name = (s['displayName'] as String?) ?? '';
      String? folderId;
      if (name == notesSectionName) {
        folderId = null;
      } else {
        final f = folders.firstWhere(
          (x) => x.onenoteSectionId == sid || x.remoteId == sid,
          orElse: () => folders.firstWhere(
            (x) => sectionNameForFolder(x.id) == name,
            orElse: () => Folder(
              id: '',
              parentId: null,
              name: name,
              sortOrder: 0,
              createdAt: 0,
              updatedAt: 0,
              deletedAt: null,
              microsoftAccount: null,
              remoteId: null,
              remoteEtag: null,
              onenoteNotebookId: null,
              onenoteSectionId: null,
            ),
          ),
        );
        folderId = f.id.isEmpty ? null : f.id;
      }

      final pagesResp = await _client.requestJson(
        'GET',
        '/me/onenote/sections/$sid/pages',
      );
      final pages = _list(pagesResp);
      for (final p in pages) {
        final pageId = p['id'] as String;
        final title = (p['title'] as String?) ?? '';
        final html = await _client.requestText(
          'GET',
          '/me/onenote/pages/$pageId/content',
        );
        final markdown = htmlToMarkdown(html);
        final etag = p['@odata.etag'] as String? ?? p['etag'] as String?;

        final existing =
            await (_db.select(_db.notes)..where(
                  (t) =>
                      t.microsoftAccount.equals(account) &
                      t.remoteId.equals(pageId),
                ))
                .getSingleOrNull();
        if (existing != null) {
          if (existing.dirty) continue; // dirty local wins
          final changed =
              existing.title != title ||
              existing.body != markdown ||
              existing.folderId != folderId ||
              existing.remoteEtag != etag ||
              existing.onenoteNotebookId != notebookId ||
              existing.onenoteSectionId != sid;
          if (changed) {
            await (_db.update(
              _db.notes,
            )..where((t) => t.id.equals(existing.id))).write(
              NotesCompanion(
                title: Value(title),
                body: Value(markdown),
                folderId: Value(folderId),
                updatedAt: Value(nowMs()),
                dirty: const Value(false),
                remoteEtag: Value(etag),
                onenoteNotebookId: Value(notebookId),
                onenoteSectionId: Value(sid),
              ),
            );
          }
        } else {
          await _db
              .into(_db.notes)
              .insert(
                NotesCompanion.insert(
                  id: newIdValue(),
                  folderId: Value(folderId),
                  title: Value(title),
                  body: Value(markdown),
                  createdAt: nowMs(),
                  updatedAt: nowMs(),
                  dirty: const Value(false),
                  remoteId: Value(pageId),
                  remoteEtag: Value(etag),
                  microsoftAccount: Value(account),
                  onenoteNotebookId: Value(notebookId),
                  onenoteSectionId: Value(sid),
                ),
              );
        }
        pagesPulled++;
      }
    }

    // 5. Push local changes.
    var pagesPushed = 0;
    final localFolders = await _allFolders();
    for (final f in localFolders) {
      if (!folderSectionId.containsKey(f.id)) {
        final name = sectionNameForFolder(f.id);
        folderSectionId[f.id] = await ensureSection(name);
      }
    }
    final localNotes = await _allNotesForPush();
    var deleteFailures = 0;
    for (final note in localNotes) {
      if (note.deletedAt != null) {
        if (note.remoteId != null &&
            (note.microsoftAccount == null ||
                note.microsoftAccount == account)) {
          var deleted = false;
          try {
            await _client.requestJson(
              'DELETE',
              '/me/onenote/pages/${note.remoteId}',
            );
            deleted = true;
          } on MicrosoftGraphException catch (e) {
            // A page that is already gone counts as a successful delete so
            // retries do not keep failing or re-issuing the same request.
            if (e.isNotFound ||
                e.message.toLowerCase().contains('erroritemnotfound') ||
                e.message.toLowerCase().contains('itemnotfound')) {
              deleted = true;
            } else {
              deleteFailures++;
            }
          } catch (_) {
            deleteFailures++;
          }
          if (deleted) {
            await (_db.update(
              _db.notes,
            )..where((t) => t.id.equals(note.id))).write(
              const NotesCompanion(
                remoteId: Value(null),
                remoteEtag: Value(null),
              ),
            );
          }
        }
        continue;
      }
      if (note.microsoftAccount != null && note.microsoftAccount != account) {
        continue;
      }
      final sectionId = note.folderId == null
          ? notesSectionId
          : (folderSectionId[note.folderId!] ?? notesSectionId);

      final fullHtml =
          '<html><head><title>${_escape(note.title)}</title></head>'
          '<body>${markdownToHtml(note.body ?? '')}</body></html>';

      if (note.remoteId == null) {
        final respText = await _client.requestText(
          'POST',
          '/me/onenote/sections/$sectionId/pages',
          body: fullHtml,
          contentType: 'text/html',
        );
        Map<String, dynamic> page = const {};
        try {
          final decoded = jsonDecode(respText);
          if (decoded is Map<String, dynamic>) page = decoded;
        } catch (_) {}
        final pageId = page['id'] as String? ?? '';
        final etag = page['@odata.etag'] as String? ?? page['etag'] as String?;
        if (pageId.isNotEmpty) {
          await (_db.update(
            _db.notes,
          )..where((t) => t.id.equals(note.id))).write(
            NotesCompanion(
              remoteId: Value(pageId),
              remoteEtag: Value(etag),
              microsoftAccount: Value(account),
              onenoteNotebookId: Value(notebookId),
              onenoteSectionId: Value(sectionId),
              dirty: const Value(false),
              updatedAt: Value(nowMs()),
            ),
          );
          pagesPushed++;
        }
      } else if (note.dirty) {
        final bodyHtml = markdownToHtml(note.body ?? '');
        final newEtag = await _updatePage(
          note.remoteId!,
          note.title,
          bodyHtml,
          note.remoteEtag,
        );
        await (_db.update(_db.notes)..where((t) => t.id.equals(note.id))).write(
          NotesCompanion(
            remoteEtag: Value(newEtag ?? note.remoteEtag),
            dirty: const Value(false),
            microsoftAccount: Value(account),
            onenoteNotebookId: Value(notebookId),
            onenoteSectionId: Value(sectionId),
            updatedAt: Value(nowMs()),
          ),
        );
        pagesPushed++;
      }
    }

    return OneNoteSyncResult(
      notebookId: notebookId,
      sections: remoteSections.length,
      pagesPulled: pagesPulled,
      pagesPushed: pagesPushed,
      authFailure: false,
      deleteFailures: deleteFailures,
    );
  }

  Future<String?> _updatePage(
    String pageId,
    String title,
    String html,
    String? etag,
  ) async {
    final body = <Map<String, dynamic>>[
      {'target': 'title', 'action': 'replace', 'content': title},
      {'target': 'body', 'action': 'replace', 'content': html},
    ];
    final headers = etag == null ? null : <String, String>{'If-Match': etag};
    try {
      final respText = await _client.requestText(
        'PATCH',
        '/me/onenote/pages/$pageId/content',
        body: jsonEncode(body),
        contentType: 'application/json',
        headers: headers,
      );
      Map<String, dynamic> resp = const {};
      try {
        final decoded = jsonDecode(respText);
        if (decoded is Map<String, dynamic>) resp = decoded;
      } catch (_) {}
      return resp['@odata.etag'] as String? ?? resp['etag'] as String? ?? etag;
    } on MicrosoftGraphException catch (e) {
      if (e.status != 412) rethrow;
      final meta = await _client.requestJson(
        'GET',
        '/me/onenote/pages/$pageId',
      );
      final newEtag = meta['@odata.etag'] as String? ?? meta['etag'] as String?;
      final headers2 = newEtag == null
          ? null
          : <String, String>{'If-Match': newEtag};
      final respText = await _client.requestText(
        'PATCH',
        '/me/onenote/pages/$pageId/content',
        body: jsonEncode(body),
        contentType: 'application/json',
        headers: headers2,
      );
      Map<String, dynamic> resp = const {};
      try {
        final decoded = jsonDecode(respText);
        if (decoded is Map<String, dynamic>) resp = decoded;
      } catch (_) {}
      return resp['@odata.etag'] as String? ??
          resp['etag'] as String? ??
          newEtag ??
          etag;
    }
  }

  Future<List<Folder>> _allFolders() async {
    return (_db.select(_db.folders)..where((t) => t.deletedAt.isNull())).get();
  }

  Future<List<Note>> _allNotesForPush() async {
    // Include soft-deleted rows so their remote OneNote pages can be deleted.
    return _db.select(_db.notes).get();
  }

  List<Map<String, dynamic>> _list(Map<String, dynamic> body) {
    final value = body['value'];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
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
    return text
        .replaceAll('&quot;', '"')
        .replaceAll('&gt;', '>')
        .replaceAll('&lt;', '<')
        .replaceAll('&amp;', '&');
  }
}

// Top-level conversion entry points.
String markdownToHtml(String markdown) =>
    OneNoteSyncEngine.markdownToHtml(markdown);
String htmlToMarkdown(String html) => OneNoteSyncEngine.htmlToMarkdown(html);
