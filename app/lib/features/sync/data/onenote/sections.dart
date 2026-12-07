import '../../../../core/ids/ids.dart';
import '../../../../core/time/time.dart';

import 'package:drift/drift.dart';

import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Module for OneNote section/section-group hierarchy (wave W1a).
class OneNoteSectionsModule {
  OneNoteSectionsModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<List<OneNoteSectionModel>> discover(String notebookId) async {
    final resolved = await _resolveNotebook(notebookId);
    final remoteNotebookId = resolved[0];
    final localNotebookId = resolved[1];
    final collected = <_Node>[];
    await _collect(remoteNotebookId, null, collected, isGroup: false, depth: 0);
    await _collect(remoteNotebookId, null, collected, isGroup: true, depth: 0);

    // Process parents before children.
    collected.sort((a, b) => a.depth.compareTo(b.depth));

    final folderIdByGroupRemote = <String, String>{};
    final models = <OneNoteSectionModel>[];

    for (final node in collected) {
      final item = node.item;
      final remoteId = item['id'] as String;
      final displayName = (item['displayName'] as String?) ?? '';
      final isGroup = node.isGroup;
      final parentGroupId = node.parentGroupId;
      final etag = item['@odata.etag'] as String? ?? item['etag'] as String?;
      final now = nowMs();

      // Determine parent folder id from group chain.
      String? parentFolderId;
      if (parentGroupId != null) {
        parentFolderId = folderIdByGroupRemote[parentGroupId];
      }

      // Upsert OneNoteSections.
      final existingSection =
          await (db.select(db.oneNoteSections)..where(
                (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
              ))
              .getSingleOrNull();
      String sectionRowId;
      if (existingSection != null) {
        sectionRowId = existingSection.id;
        await (db.update(
          db.oneNoteSections,
        )..where((t) => t.id.equals(existingSection.id))).write(
          OneNoteSectionsCompanion(
            notebookId: Value(localNotebookId),
            parentGroupId: Value(parentGroupId),
            displayName: Value(
              displayName.isEmpty ? existingSection.displayName : displayName,
            ),
            isSectionGroup: Value(isGroup),
            etag: Value(etag ?? existingSection.etag),
            lastSyncedUtc: Value(now),
          ),
        );
      } else {
        sectionRowId = newId();
        await db
            .into(db.oneNoteSections)
            .insert(
              OneNoteSectionsCompanion.insert(
                id: sectionRowId,
                account: account,
                notebookId: localNotebookId,
                parentGroupId: Value(parentGroupId),
                remoteId: remoteId,
                displayName: Value(displayName),
                isSectionGroup: Value(isGroup),
                localFolderId: const Value(null),
                etag: Value(etag),
                lastSyncedUtc: Value(now),
              ),
            );
      }

      // Mirror into Folders.
      final existingFolder =
          await (db.select(db.folders)..where(
                (t) =>
                    t.microsoftAccount.equals(account) &
                    (t.onenoteSectionId.equals(remoteId) |
                        t.remoteId.equals(remoteId)),
              ))
              .getSingleOrNull();
      String folderId;
      if (existingFolder != null) {
        folderId = existingFolder.id;
        await (db.update(
          db.folders,
        )..where((t) => t.id.equals(existingFolder.id))).write(
          FoldersCompanion(
            parentId: Value(parentFolderId),
            name: Value(
              displayName.isEmpty ? existingFolder.name : displayName,
            ),
            updatedAt: Value(now),
            microsoftAccount: Value(account),
            remoteId: Value(remoteId),
            remoteEtag: Value(etag ?? existingFolder.remoteEtag),
            onenoteNotebookId: Value(notebookId),
            onenoteSectionId: Value(remoteId),
          ),
        );
      } else {
        folderId = newId();
        await db
            .into(db.folders)
            .insert(
              FoldersCompanion.insert(
                id: folderId,
                parentId: Value(parentFolderId),
                name: displayName,
                createdAt: now,
                updatedAt: now,
                microsoftAccount: Value(account),
                remoteId: Value(remoteId),
                remoteEtag: Value(etag),
                onenoteNotebookId: Value(notebookId),
                onenoteSectionId: Value(remoteId),
              ),
            );
      }

      // Link section row to folder.
      await (db.update(db.oneNoteSections)
            ..where((t) => t.id.equals(sectionRowId)))
          .write(OneNoteSectionsCompanion(localFolderId: Value(folderId)));

      if (isGroup) {
        folderIdByGroupRemote[remoteId] = folderId;
      }

      models.add(
        OneNoteSectionModel(
          id: sectionRowId,
          account: account,
          notebookId: localNotebookId,
          remoteId: remoteId,
          parentGroupId: parentGroupId,
          displayName: displayName,
          isSectionGroup: isGroup,
          localFolderId: folderId,
          etag: etag,
          lastSyncedUtc: now,
        ),
      );
    }

    return models;
  }

  Future<String> ensure(String notebookId, String displayName) async {
    final resolved = await _resolveNotebook(notebookId);
    final remoteNotebookId = resolved[0];
    final created = await client.requestJson(
      'POST',
      '/me/onenote/notebooks/$remoteNotebookId/sections',
      body: {'displayName': displayName},
    );
    final remoteId = created['id'] as String;
    final etag =
        created['@odata.etag'] as String? ?? created['etag'] as String?;
    await _upsertOne(remoteNotebookId, created, null, false, etag);
    return remoteId;
  }

  Future<void> _upsertOne(
    String notebookId,
    Map<String, dynamic> item,
    String? parentGroupId,
    bool isGroup,
    String? etagOverride,
  ) async {
    final resolved = await _resolveNotebook(notebookId);
    final localNotebookId = resolved[1];
    final remoteId = item['id'] as String;
    final displayName = (item['displayName'] as String?) ?? '';
    final etag =
        etagOverride ??
        (item['@odata.etag'] as String? ?? item['etag'] as String?);
    final now = nowMs();
    final existingSection =
        await (db.select(db.oneNoteSections)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
            ))
            .getSingleOrNull();
    String sectionRowId;
    if (existingSection != null) {
      sectionRowId = existingSection.id;
      await (db.update(
        db.oneNoteSections,
      )..where((t) => t.id.equals(existingSection.id))).write(
        OneNoteSectionsCompanion(
          notebookId: Value(localNotebookId),
          parentGroupId: Value(parentGroupId),
          displayName: Value(
            displayName.isEmpty ? existingSection.displayName : displayName,
          ),
          isSectionGroup: Value(isGroup),
          etag: Value(etag ?? existingSection.etag),
          lastSyncedUtc: Value(now),
        ),
      );
    } else {
      sectionRowId = newId();
      await db
          .into(db.oneNoteSections)
          .insert(
            OneNoteSectionsCompanion.insert(
              id: sectionRowId,
              account: account,
              notebookId: localNotebookId,
              parentGroupId: Value(parentGroupId),
              remoteId: remoteId,
              displayName: Value(displayName),
              isSectionGroup: Value(isGroup),
              localFolderId: const Value(null),
              etag: Value(etag),
              lastSyncedUtc: Value(now),
            ),
          );
    }
    final existingFolder =
        await (db.select(db.folders)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  (t.onenoteSectionId.equals(remoteId) |
                      t.remoteId.equals(remoteId)),
            ))
            .getSingleOrNull();
    String folderId;
    if (existingFolder != null) {
      folderId = existingFolder.id;
      await (db.update(
        db.folders,
      )..where((t) => t.id.equals(existingFolder.id))).write(
        FoldersCompanion(
          parentId: const Value(null),
          name: Value(displayName.isEmpty ? existingFolder.name : displayName),
          updatedAt: Value(now),
          microsoftAccount: Value(account),
          remoteId: Value(remoteId),
          remoteEtag: Value(etag ?? existingFolder.remoteEtag),
          onenoteNotebookId: Value(notebookId),
          onenoteSectionId: Value(remoteId),
        ),
      );
    } else {
      folderId = newId();
      await db
          .into(db.folders)
          .insert(
            FoldersCompanion.insert(
              id: folderId,
              parentId: const Value(null),
              name: displayName,
              createdAt: now,
              updatedAt: now,
              microsoftAccount: Value(account),
              remoteId: Value(remoteId),
              remoteEtag: Value(etag),
              onenoteNotebookId: Value(notebookId),
              onenoteSectionId: Value(remoteId),
            ),
          );
    }
    await (db.update(db.oneNoteSections)
          ..where((t) => t.id.equals(sectionRowId)))
        .write(OneNoteSectionsCompanion(localFolderId: Value(folderId)));
  }

  Future<List<OneNoteSectionModel>> sectionsForNotebook(
    String notebookId,
  ) async {
    final resolved = await _resolveNotebook(notebookId);
    final localNotebookId = resolved[1];
    final rows =
        await (db.select(db.oneNoteSections)..where(
              (t) =>
                  t.account.equals(account) &
                  t.notebookId.equals(localNotebookId) &
                  t.isSectionGroup.equals(false),
            ))
            .get();
    return rows
        .map(
          (r) => OneNoteSectionModel(
            id: r.id,
            account: r.account,
            notebookId: r.notebookId,
            remoteId: r.remoteId,
            parentGroupId: r.parentGroupId,
            displayName: r.displayName,
            isSectionGroup: r.isSectionGroup,
            localFolderId: r.localFolderId,
            etag: r.etag,
            lastSyncedUtc: r.lastSyncedUtc,
          ),
        )
        .toList();
  }

  Future<List<String>> _resolveNotebook(String id) async {
    final byId =
        await (db.select(db.oneNoteNotebooks)
              ..where((t) => t.id.equals(id) & t.account.equals(account)))
            .getSingleOrNull();
    if (byId != null) return <String>[byId.remoteId, byId.id];
    final byRemote =
        await (db.select(db.oneNoteNotebooks)
              ..where((t) => t.remoteId.equals(id) & t.account.equals(account)))
            .getSingleOrNull();
    if (byRemote != null) return <String>[id, byRemote.id];
    final now = nowMs();
    final localId = newId();
    try {
      await db
          .into(db.oneNoteNotebooks)
          .insert(
            OneNoteNotebooksCompanion.insert(
              id: localId,
              account: account,
              remoteId: id,
              displayName: const Value(''),
              isSelected: const Value(false),
              isDefault: const Value(false),
              lastSyncedUtc: Value(now),
            ),
            mode: InsertMode.insertOrIgnore,
          );
    } catch (_) {
      // ignore duplicate
    }
    final row =
        await (db.select(db.oneNoteNotebooks)
              ..where((t) => t.remoteId.equals(id) & t.account.equals(account)))
            .getSingleOrNull();
    return <String>[id, row?.id ?? localId];
  }

  Future<void> _collect(
    String notebookId,
    String? parentGroupId,
    List<_Node> acc, {
    required bool isGroup,
    required int depth,
  }) async {
    if (depth > 8) return;
    String path;
    if (parentGroupId == null) {
      path = isGroup
          ? '/me/onenote/notebooks/$notebookId/sectionGroups'
          : '/me/onenote/notebooks/$notebookId/sections';
    } else {
      path = isGroup
          ? '/me/onenote/sectionGroups/$parentGroupId/sectionGroups'
          : '/me/onenote/sectionGroups/$parentGroupId/sections';
    }
    Map<String, dynamic> resp;
    try {
      resp = await client.requestJson('GET', path);
    } catch (_) {
      return;
    }
    final list = _list(resp);
    for (final item in list) {
      acc.add(
        _Node(
          item: item,
          parentGroupId: parentGroupId,
          isGroup: isGroup,
          depth: depth,
        ),
      );
      if (isGroup) {
        final gid = item['id'] as String;
        await _collect(notebookId, gid, acc, isGroup: false, depth: depth + 1);
        await _collect(notebookId, gid, acc, isGroup: true, depth: depth + 1);
      }
    }
  }

  List<Map<String, dynamic>> _list(Map<String, dynamic> body) {
    final value = body['value'];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
  }
}

class _Node {
  _Node({
    required this.item,
    required this.parentGroupId,
    required this.isGroup,
    required this.depth,
  });
  final Map<String, dynamic> item;
  final String? parentGroupId;
  final bool isGroup;
  final int depth;
}
