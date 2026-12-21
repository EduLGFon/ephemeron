// OneNote sync engine. Owns the orchestration phases; the facade in
// `microsoft_notes_sync.dart` delegates to [OneNoteEngine.run].
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../../core/ids/ids.dart';
import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import '../microsoft_notes_sync.dart';
import 'models.dart';
import 'notebooks.dart';
import 'sections.dart';

/// Engine that runs one OneNote sync pass for a single account.
class OneNoteEngine {
  OneNoteEngine({
    required this.db,
    required this.client,
    required this.account,
  });

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<OneNoteSyncResult> run() async {
    final notebooksModule = OneNoteNotebooksModule(db, client, account);
    final sectionsModule = OneNoteSectionsModule(db, client, account);

    // Phase 1: discover notebooks and resolve the selected set.
    await notebooksModule.discover();
    final selectedNotebooks = await notebooksModule.selected();
    if (selectedNotebooks.isEmpty) {
      return const OneNoteSyncResult(
        notebookId: '',
        sections: 0,
        pagesPulled: 0,
        pagesPushed: 0,
        authFailure: false,
      );
    }

    var totalSections = 0;
    var pagesPulled = 0;
    var pagesPushed = 0;
    var deleteFailures = 0;
    String primaryNotebookId = selectedNotebooks.first.remoteId;

    // Local folder -> remote section id bindings, scoped per notebook: the
    // same folder name can mirror a different section in each notebook.
    final folderSectionId = <String, String>{};
    String sectionBindingKey(String notebookId, String folderId) =>
        '$notebookId|$folderId';

    for (final nb in selectedNotebooks) {
      final notebookId = nb.remoteId;
      if (primaryNotebookId.isEmpty) primaryNotebookId = notebookId;

      // Phase 2: discover remote sections (groups + sections) via module.
      final discovered = await sectionsModule.discover(notebookId);
      totalSections += discovered.length;

      final remoteSections = discovered
          .where((s) => !s.isSectionGroup)
          .map(
            (s) => <String, dynamic>{
              'id': s.remoteId,
              'displayName': s.displayName,
              '@odata.etag': s.etag,
            },
          )
          .toList();

      final sectionByName = <String, Map<String, dynamic>>{};
      for (final s in remoteSections) {
        final name = (s['displayName'] as String?) ?? '';
        if (name.isNotEmpty) sectionByName[name] = s;
      }

      Future<String> ensureSection(
        String name, {
        String? folderId,
        String? parentGroupId,
        bool isGroup = false,
      }) async {
        if (parentGroupId == null && !isGroup) {
          final existing = sectionByName[name];
          if (existing != null) return existing['id'] as String;
        }
        final sid = await sectionsModule.ensure(
          notebookId,
          name,
          localFolderId: folderId,
          parentGroupId: parentGroupId,
          isGroup: isGroup,
        );
        if (parentGroupId == null && !isGroup) {
          final created = <String, dynamic>{'id': sid, 'displayName': name};
          sectionByName[name] = created;
          remoteSections.add(created);
        }
        return sid;
      }

      const notesSectionName = 'Notes';
      final notesSectionId = await ensureSection(notesSectionName);

      // Phase 3: local folders (true hierarchy).
      var folders = await _allFolders(db);
      final byId = <String, Folder>{for (final f in folders) f.id: f};

      final sectionRows = await (db.select(
        db.oneNoteSections,
      )..where((t) => t.account.equals(account))).get();
      final sectionByFolder = <String, OneNoteSection>{};
      for (final r in sectionRows) {
        if (r.localFolderId == null) continue;
        final linkedFolder = byId[r.localFolderId!];
        if (linkedFolder == null) continue;
        if (linkedFolder.onenoteNotebookId != null &&
            linkedFolder.onenoteNotebookId != notebookId) {
          continue;
        }
        sectionByFolder[r.localFolderId!] = r;
      }

      final childrenOf = <String?, List<Folder>>{};
      for (final f in folders) {
        childrenOf.putIfAbsent(f.parentId, () => <Folder>[]).add(f);
      }
      bool isContainer(String id) => (childrenOf[id]?.isNotEmpty ?? false);

      int depthOf(String id, Set<String> seen) {
        final f = byId[id];
        if (f == null || f.parentId == null || seen.contains(id)) return 0;
        seen.add(id);
        return 1 + depthOf(f.parentId!, seen);
      }

      final orderedFolders = [...folders]
        ..sort(
          (a, b) =>
              depthOf(a.id, <String>{}).compareTo(depthOf(b.id, <String>{})),
        );

      final folderRemoteId = <String, String?>{};
      final oldNodesToDelete = <Map<String, dynamic>>[];

      String? parentRemoteGroupIdOf(Folder f) {
        if (f.parentId == null) return null;
        return folderRemoteId[f.parentId];
      }

      for (final f in orderedFolders) {
        if (f.microsoftAccount != null && f.microsoftAccount != account) {
          continue;
        }
        if (f.onenoteNotebookId != null && f.onenoteNotebookId != notebookId) {
          continue;
        }

        final container = isContainer(f.id);
        final desiredName = oneNoteSectionNameForPath(<String>[f.name]);
        final pRemote = parentRemoteGroupIdOf(f);
        final row = sectionByFolder[f.id];

        String sid;
        if (row == null) {
          sid = await ensureSection(
            desiredName,
            folderId: f.id,
            parentGroupId: pRemote,
            isGroup: container,
          );
        } else {
          final typeMismatch = row.isSectionGroup != container;
          final parentChanged = row.parentGroupId != pRemote;
          if (typeMismatch || parentChanged) {
            sid = await sectionsModule.ensure(
              notebookId,
              desiredName,
              localFolderId: f.id,
              parentGroupId: pRemote,
              isGroup: container,
            );
            await (db.update(
              db.oneNoteSections,
            )..where((t) => t.id.equals(row.id))).write(
              const OneNoteSectionsCompanion(localFolderId: Value(null)),
            );
            await (db.delete(
              db.oneNoteSections,
            )..where((t) => t.id.equals(row.id))).go();
            oldNodesToDelete.add(<String, dynamic>{
              'id': row.remoteId,
              'isGroup': row.isSectionGroup,
              'folderId': f.id,
            });
          } else {
            sid = row.remoteId;
            if (row.displayName != desiredName) {
              await sectionsModule.rename(
                row.remoteId,
                desiredName,
                isGroup: container,
              );
            }
            final changed =
                f.microsoftAccount != account ||
                f.remoteId != sid ||
                f.onenoteNotebookId != notebookId ||
                f.onenoteSectionId != sid;
            if (changed) {
              await (db.update(
                db.folders,
              )..where((t) => t.id.equals(f.id))).write(
                FoldersCompanion(
                  microsoftAccount: Value(account),
                  remoteId: Value(sid),
                  remoteEtag: Value(f.remoteEtag),
                  onenoteNotebookId: Value(notebookId),
                  onenoteSectionId: Value(sid),
                  updatedAt: Value(nowMs()),
                ),
              );
            }
          }
        }
        folderRemoteId[f.id] = sid;
        if (!container) {
          folderSectionId[sectionBindingKey(notebookId, f.id)] = sid;
        }
      }

      folders = await _allFolders(db);
      byId
        ..clear()
        ..addAll({for (final f in folders) f.id: f});

      final oldRemoteIds = <String>{
        for (final old in oldNodesToDelete) old['id'] as String,
      };

      // Mirror any remote leaf sections not already mapped into local folders.
      for (final s in List<Map<String, dynamic>>.from(remoteSections)) {
        final sid = s['id'] as String;
        if (oldRemoteIds.contains(sid)) continue;
        final name = (s['displayName'] as String?) ?? '';
        if (name.isEmpty || name == notesSectionName) continue;
        final exists = folders.any(
          (f) =>
              (f.onenoteNotebookId == null ||
                  f.onenoteNotebookId == notebookId) &&
              (f.onenoteSectionId == sid || f.remoteId == sid),
        );
        if (exists) continue;
        final newId = newIdValue();
        await db
            .into(db.folders)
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

      folders = await _allFolders(db);
      byId
        ..clear()
        ..addAll({for (final f in folders) f.id: f});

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
        return oneNoteSectionNameForPath(parts);
      }

      final oldFolderByRemoteId = <String, String>{
        for (final old in oldNodesToDelete)
          old['id'] as String: old['folderId'] as String,
      };

      // Phase 4: pull remote pages.
      for (final s in remoteSections) {
        final sid = s['id'] as String;
        final name = (s['displayName'] as String?) ?? '';
        String? folderId = oldFolderByRemoteId[sid];
        if (folderId != null) {
          // Pages from a replaced remote node stay bound to their original
          // local folder while matching existing notes by remote id.
        } else if (name == notesSectionName) {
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

        final pagesResp = await client.requestJson(
          'GET',
          '/me/onenote/sections/$sid/pages',
        );
        final pages = _list(pagesResp);
        for (final p in pages) {
          final pageId = p['id'] as String;
          final title = (p['title'] as String?) ?? '';
          final html = await client.requestText(
            'GET',
            '/me/onenote/pages/$pageId/content',
          );
          final markdown = htmlToMarkdown(html);
          final etag = p['@odata.etag'] as String? ?? p['etag'] as String?;

          final existing =
              await (db.select(db.notes)..where(
                    (t) =>
                        t.microsoftAccount.equals(account) &
                        t.remoteId.equals(pageId),
                  ))
                  .getSingleOrNull();
          if (existing != null) {
            if (existing.dirty) continue;
            final changed =
                existing.title != title ||
                existing.body != markdown ||
                existing.folderId != folderId ||
                existing.remoteEtag != etag ||
                existing.onenoteNotebookId != notebookId ||
                existing.onenoteSectionId != sid;
            if (changed) {
              await (db.update(
                db.notes,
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
            await db
                .into(db.notes)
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

      // Clear bindings for notes in replaced folders so Phase 5 re-creates
      // them under the new section after their old pages were pulled above.
      for (final old in oldNodesToDelete) {
        final folderId = old['folderId'] as String;
        await (db.update(
          db.notes,
        )..where((t) => t.folderId.equals(folderId))).write(
          const NotesCompanion(
            remoteId: Value(null),
            remoteEtag: Value(null),
            onenoteSectionId: Value(null),
          ),
        );
      }

      // Delete old remote nodes after Phase 4 pulled their pages.
      for (final old in oldNodesToDelete) {
        final oid = old['id'] as String;
        final isGroup = old['isGroup'] as bool;
        try {
          await client.requestJson(
            'DELETE',
            isGroup
                ? '/me/onenote/sectionGroups/$oid'
                : '/me/onenote/sections/$oid',
          );
        } on MicrosoftGraphException catch (e) {
          if (!(e.isNotFound || e.isGone)) rethrow;
        }
      }

      // Phase 5: push local changes.
      final localFolders = await _allFolders(db);
      final phase5ById = <String, Folder>{
        for (final f in localFolders) f.id: f,
      };

      final localNotes = await _allNotesForPush(db);
      for (final note in localNotes) {
        // A note owned by another selected notebook must not be pushed,
        // patched, or deleted again in this notebook's pass.
        final noteFolder = note.folderId == null
            ? null
            : phase5ById[note.folderId!];
        if (noteFolder != null &&
            noteFolder.onenoteNotebookId != null &&
            noteFolder.onenoteNotebookId != notebookId) {
          continue;
        }
        if (note.onenoteNotebookId != null &&
            note.onenoteNotebookId != notebookId) {
          continue;
        }
        if (note.deletedAt != null) {
          if (note.remoteId != null &&
              (note.microsoftAccount == null ||
                  note.microsoftAccount == account)) {
            var deleted = false;
            try {
              await client.requestJson(
                'DELETE',
                '/me/onenote/pages/${note.remoteId}',
              );
              deleted = true;
            } on MicrosoftGraphException catch (e) {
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
              await (db.update(
                db.notes,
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
            : (folderSectionId[sectionBindingKey(notebookId, note.folderId!)] ??
                  notesSectionId);

        final fullHtml =
            '<html><head><title>${_escape(note.title)}</title></head>'
            '<body>${markdownToHtml(note.body ?? '')}</body></html>';

        if (note.remoteId == null) {
          final respText = await client.requestText(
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
          final etag =
              page['@odata.etag'] as String? ?? page['etag'] as String?;
          if (pageId.isNotEmpty) {
            await (db.update(
              db.notes,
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
            client,
            note.remoteId!,
            note.title,
            bodyHtml,
            note.remoteEtag,
          );
          await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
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
    }

    return OneNoteSyncResult(
      notebookId: primaryNotebookId,
      sections: totalSections,
      pagesPulled: pagesPulled,
      pagesPushed: pagesPushed,
      authFailure: false,
      deleteFailures: deleteFailures,
    );
  }

  Future<String?> _updatePage(
    MicrosoftGraphRequestClient client,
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
      final respText = await client.requestText(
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
      final meta = await client.requestJson('GET', '/me/onenote/pages/$pageId');
      final newEtag = meta['@odata.etag'] as String? ?? meta['etag'] as String?;
      final headers2 = newEtag == null
          ? null
          : <String, String>{'If-Match': newEtag};
      final respText = await client.requestText(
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

  Future<List<Folder>> _allFolders(AppDatabase db) async {
    return (db.select(db.folders)..where((t) => t.deletedAt.isNull())).get();
  }

  Future<List<Note>> _allNotesForPush(AppDatabase db) async {
    return db.select(db.notes).get();
  }

  List<Map<String, dynamic>> _list(Map<String, dynamic> body) {
    final value = body['value'];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  String newIdValue() => newId();

  String _escape(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
  }
}
