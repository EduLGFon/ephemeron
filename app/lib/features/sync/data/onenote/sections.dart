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
      String? previousParentGroupId;
      String? previousDisplayName;

      // Determine parent folder id from group chain.
      String? parentFolderId;
      if (parentGroupId != null) {
        parentFolderId = folderIdByGroupRemote[parentGroupId];
      }

      // Upsert OneNoteSections (converge duplicates).
      final sectionCandidates =
          await (db.select(db.oneNoteSections)..where(
                (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
              ))
              .get();
      sectionCandidates.sort((a, b) => a.id.compareTo(b.id));
      String sectionRowId;
      if (sectionCandidates.isNotEmpty) {
        // Prefer a row that already links a folder.
        var canonical = sectionCandidates.reduce((a, b) {
          final aLinked = a.localFolderId != null;
          final bLinked = b.localFolderId != null;
          if (aLinked != bLinked) return aLinked ? a : b;
          return a.id.compareTo(b.id) <= 0 ? a : b;
        });
        // Merge duplicates: preserve a folder link, then drop the duplicate row.
        for (final dup in sectionCandidates) {
          if (dup.id == canonical.id) continue;
          if (dup.localFolderId != null && canonical.localFolderId == null) {
            await (db.update(
              db.oneNoteSections,
            )..where((t) => t.id.equals(canonical.id))).write(
              OneNoteSectionsCompanion(localFolderId: Value(dup.localFolderId)),
            );
            canonical = canonical.copyWith(
              localFolderId: Value(dup.localFolderId),
            );
          }
          await (db.delete(
            db.oneNoteSections,
          )..where((t) => t.id.equals(dup.id))).go();
        }
        sectionRowId = canonical.id;
        previousParentGroupId = canonical.parentGroupId;
        previousDisplayName = canonical.displayName;
        await (db.update(
          db.oneNoteSections,
        )..where((t) => t.id.equals(canonical.id))).write(
          OneNoteSectionsCompanion(
            notebookId: Value(localNotebookId),
            parentGroupId: Value(parentGroupId),
            displayName: Value(
              displayName.isEmpty ? canonical.displayName : displayName,
            ),
            isSectionGroup: Value(isGroup),
            etag: Value(etag ?? canonical.etag),
            lastSyncedUtc: Value(now),
          ),
        );
      } else {
        sectionRowId = newId();
        previousParentGroupId = null;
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

      // Mirror into Folders (converge duplicates first).
      final canonicalFolder = await _convergeFolders(remoteId);
      String folderId;
      if (canonicalFolder != null) {
        folderId = canonicalFolder.id;
        final remoteParentChanged = previousParentGroupId != parentGroupId;
        final parentIdToWrite = remoteParentChanged
            ? parentFolderId
            : canonicalFolder.parentId;
        await (db.update(
          db.folders,
        )..where((t) => t.id.equals(canonicalFolder.id))).write(
          FoldersCompanion(
            parentId: Value(parentIdToWrite),
            name: Value(
              (previousDisplayName != null &&
                      previousDisplayName == displayName)
                  ? canonicalFolder.name
                  : (displayName.isEmpty ? canonicalFolder.name : displayName),
            ),
            updatedAt: Value(now),
            microsoftAccount: Value(account),
            remoteId: Value(remoteId),
            remoteEtag: Value(etag ?? canonicalFolder.remoteEtag),
            onenoteNotebookId: Value(notebookId),
            onenoteSectionId: Value(remoteId),
          ),
        );
      } else {
        // D65 migration: a legacy flat section name ("A - B - C") can map to
        // an existing nested local folder chain instead of creating a duplicate
        // "A - B - C" folder.
        String? pathFolderId;
        if (displayName.contains(' - ')) {
          final segments = displayName
              .split(' - ')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          if (segments.length >= 2) {
            String? parentId;
            String? currentId;
            var ok = true;
            for (final seg in segments) {
              final cands =
                  await (db.select(db.folders)..where(
                        (t) =>
                            t.deletedAt.isNull() &
                            t.name.equals(seg) &
                            (parentId == null
                                ? t.parentId.isNull()
                                : t.parentId.equals(parentId)),
                      ))
                      .get();
              if (cands.isEmpty) {
                ok = false;
                break;
              }
              cands.sort((a, b) {
                final c = a.createdAt.compareTo(b.createdAt);
                if (c != 0) return c;
                return a.id.compareTo(b.id);
              });
              currentId = cands.first.id;
              parentId = currentId;
            }
            if (ok) pathFolderId = currentId;
          }
        }

        if (pathFolderId != null) {
          final adopted = await (db.select(
            db.folders,
          )..where((t) => t.id.equals(pathFolderId!))).getSingle();
          final remoteParentChanged = previousParentGroupId != parentGroupId;
          final parentIdToWrite = remoteParentChanged
              ? parentFolderId
              : adopted.parentId;
          folderId = adopted.id;
          await (db.update(
            db.folders,
          )..where((t) => t.id.equals(adopted.id))).write(
            FoldersCompanion(
              parentId: Value(parentIdToWrite),
              name: Value(adopted.name),
              updatedAt: Value(now),
              microsoftAccount: Value(account),
              remoteId: Value(remoteId),
              remoteEtag: Value(etag ?? adopted.remoteEtag),
              onenoteNotebookId: Value(notebookId),
              onenoteSectionId: Value(remoteId),
            ),
          );
        } else {
          // Adopt a pre-existing unmapped local folder with the same name and
          // parent context instead of inserting a duplicate mirror folder.
          final nameForMatch = displayName.isEmpty ? '' : displayName;
          final adoptCandidates =
              await (db.select(db.folders)..where(
                    (t) =>
                        (t.microsoftAccount.equals(account) |
                            t.microsoftAccount.isNull()) &
                        t.deletedAt.isNull() &
                        (t.onenoteNotebookId.equals(notebookId) |
                            t.onenoteNotebookId.isNull()) &
                        t.name.equals(nameForMatch) &
                        (parentFolderId == null
                            ? t.parentId.isNull()
                            : t.parentId.equals(parentFolderId)) &
                        t.remoteId.isNull() &
                        t.onenoteSectionId.isNull(),
                  ))
                  .get();
          adoptCandidates.sort((a, b) {
            final c = a.createdAt.compareTo(b.createdAt);
            if (c != 0) return c;
            return a.id.compareTo(b.id);
          });
          if (adoptCandidates.isNotEmpty) {
            final adopted = adoptCandidates.first;
            folderId = adopted.id;
            await (db.update(
              db.folders,
            )..where((t) => t.id.equals(adopted.id))).write(
              FoldersCompanion(
                parentId: Value(parentFolderId),
                name: Value(displayName.isEmpty ? adopted.name : displayName),
                updatedAt: Value(now),
                microsoftAccount: Value(account),
                remoteId: Value(remoteId),
                remoteEtag: Value(etag ?? adopted.remoteEtag),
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
        } // close pathFolderId else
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

  Future<String> ensure(
    String notebookId,
    String displayName, {
    String? localFolderId,
    String? parentGroupId,
    bool isGroup = false,
  }) async {
    final resolved = await _resolveNotebook(notebookId);
    final remoteNotebookId = resolved[0];
    final String path;
    if (parentGroupId == null) {
      path = isGroup
          ? '/me/onenote/notebooks/$remoteNotebookId/sectionGroups'
          : '/me/onenote/notebooks/$remoteNotebookId/sections';
    } else {
      path = isGroup
          ? '/me/onenote/sectionGroups/$parentGroupId/sectionGroups'
          : '/me/onenote/sectionGroups/$parentGroupId/sections';
    }
    Map<String, dynamic> created;
    try {
      created = await client.requestJson(
        'POST',
        path,
        body: {'displayName': displayName},
      );
    } on MicrosoftGraphException catch (e) {
      if (e.status != 409) rethrow;
      // Graph answers 409 when a section/group with this name already exists
      // under the same parent (for example from a concurrent or prior sync).
      // Re-discover and adopt the existing remote section instead of failing.
      final existing = (await discover(notebookId)).where(
        (s) =>
            s.isSectionGroup == isGroup &&
            s.parentGroupId == parentGroupId &&
            s.displayName == displayName,
      );
      if (existing.isEmpty) rethrow;
      final remoteId = existing.first.remoteId;
      await _upsertOne(
        remoteNotebookId,
        {'id': remoteId, 'displayName': displayName},
        parentGroupId,
        isGroup,
        existing.first.etag,
        localFolderId: localFolderId,
      );
      return remoteId;
    }
    final remoteId = created['id'] as String;
    final etag =
        created['@odata.etag'] as String? ?? created['etag'] as String?;
    await _upsertOne(
      remoteNotebookId,
      created,
      parentGroupId,
      isGroup,
      etag,
      localFolderId: localFolderId,
    );
    return remoteId;
  }

  Future<void> rename(
    String remoteId,
    String displayName, {
    bool? isGroup,
  }) async {
    final rows =
        await (db.select(db.oneNoteSections)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
            ))
            .get();
    final group =
        isGroup ?? (rows.isNotEmpty ? rows.first.isSectionGroup : false);
    final path = group
        ? '/me/onenote/sectionGroups/$remoteId'
        : '/me/onenote/sections/$remoteId';
    final response = await client.requestJson(
      'PATCH',
      path,
      body: {'displayName': displayName},
    );
    final etag =
        response['@odata.etag'] as String? ?? response['etag'] as String?;
    final now = nowMs();
    await (db.update(db.oneNoteSections)..where(
          (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
        ))
        .write(
          OneNoteSectionsCompanion(
            displayName: Value(displayName),
            etag: etag == null ? const Value.absent() : Value(etag),
            lastSyncedUtc: Value(now),
          ),
        );
    final folders =
        await (db.select(db.folders)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.deletedAt.isNull() &
                  (t.remoteId.equals(remoteId) |
                      t.onenoteSectionId.equals(remoteId)),
            ))
            .get();
    for (final folder in folders) {
      await (db.update(db.folders)..where((t) => t.id.equals(folder.id))).write(
        FoldersCompanion(
          remoteEtag: etag == null ? const Value.absent() : Value(etag),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<void> delete(String remoteId, {bool? isGroup}) async {
    final rows =
        await (db.select(db.oneNoteSections)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
            ))
            .get();
    final group =
        isGroup ?? (rows.isNotEmpty ? rows.first.isSectionGroup : false);
    final path = group
        ? '/me/onenote/sectionGroups/$remoteId'
        : '/me/onenote/sections/$remoteId';
    try {
      await client.requestJson('DELETE', path);
    } on MicrosoftGraphException catch (e) {
      if (!(e.isNotFound || e.isGone)) rethrow;
    }
    await (db.delete(db.oneNoteSections)..where(
          (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
        ))
        .go();
  }

  Future<void> _upsertOne(
    String notebookId,
    Map<String, dynamic> item,
    String? parentGroupId,
    bool isGroup,
    String? etagOverride, {
    String? localFolderId,
  }) async {
    final resolved = await _resolveNotebook(notebookId);
    final localNotebookId = resolved[1];
    final remoteId = item['id'] as String;
    final displayName = (item['displayName'] as String?) ?? '';
    final etag =
        etagOverride ??
        (item['@odata.etag'] as String? ?? item['etag'] as String?);
    final now = nowMs();

    // Converge OneNoteSections rows.
    final sectionCandidates =
        await (db.select(db.oneNoteSections)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
            ))
            .get();
    sectionCandidates.sort((a, b) => a.id.compareTo(b.id));
    String sectionRowId;
    if (sectionCandidates.isNotEmpty) {
      var canonical = sectionCandidates.reduce((a, b) {
        final aLinked = a.localFolderId != null;
        final bLinked = b.localFolderId != null;
        if (aLinked != bLinked) return aLinked ? a : b;
        return a.id.compareTo(b.id) <= 0 ? a : b;
      });
      for (final dup in sectionCandidates) {
        if (dup.id == canonical.id) continue;
        if (dup.localFolderId != null && canonical.localFolderId == null) {
          await (db.update(
            db.oneNoteSections,
          )..where((t) => t.id.equals(canonical.id))).write(
            OneNoteSectionsCompanion(localFolderId: Value(dup.localFolderId)),
          );
          canonical = canonical.copyWith(
            localFolderId: Value(dup.localFolderId),
          );
        }
        await (db.delete(
          db.oneNoteSections,
        )..where((t) => t.id.equals(dup.id))).go();
      }
      sectionRowId = canonical.id;
      await (db.update(
        db.oneNoteSections,
      )..where((t) => t.id.equals(canonical.id))).write(
        OneNoteSectionsCompanion(
          notebookId: Value(localNotebookId),
          parentGroupId: Value(parentGroupId),
          displayName: Value(
            displayName.isEmpty ? canonical.displayName : displayName,
          ),
          isSectionGroup: Value(isGroup),
          etag: Value(etag ?? canonical.etag),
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

    // Resolve parent folder id from parentGroupId (section group) if present.
    String? parentFolderId;
    if (parentGroupId != null) {
      final parentCanonical = await _convergeFolders(parentGroupId);
      parentFolderId = parentCanonical?.id;
    }

    // Resolve which local folder to mirror/link.
    String? folderId = localFolderId;
    if (folderId != null) {
      final row = await (db.select(
        db.folders,
      )..where((t) => t.id.equals(folderId!))).getSingleOrNull();
      if (row == null) folderId = null;
    }
    if (folderId == null) {
      // Look up an existing local folder by parent + name, including
      // unmapped local folders (no account/mapping) that can be adopted.
      final byName =
          await (db.select(db.folders)..where(
                (t) =>
                    (t.microsoftAccount.equals(account) |
                        t.microsoftAccount.isNull()) &
                    t.deletedAt.isNull() &
                    t.remoteId.isNull() &
                    t.onenoteSectionId.isNull() &
                    (t.onenoteNotebookId.equals(notebookId) |
                        t.onenoteNotebookId.isNull()) &
                    t.name.equals(displayName.isEmpty ? '' : displayName) &
                    (parentFolderId == null
                        ? t.parentId.isNull()
                        : t.parentId.equals(parentFolderId)),
              ))
              .get();
      if (byName.isNotEmpty) {
        byName.sort((a, b) {
          final c = a.createdAt.compareTo(b.createdAt);
          if (c != 0) return c;
          return a.id.compareTo(b.id);
        });
        folderId = byName.first.id;
      }
    }
    if (folderId == null) {
      final canonical = await _convergeFolders(remoteId);
      folderId = canonical?.id;
    }

    if (folderId == null) {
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

    final existingFolder = await (db.select(
      db.folders,
    )..where((t) => t.id.equals(folderId!))).getSingleOrNull();
    await (db.update(db.folders)..where((t) => t.id.equals(folderId!))).write(
      FoldersCompanion(
        parentId: parentFolderId == null
            ? const Value.absent()
            : Value(parentFolderId),
        name: Value(
          displayName.isEmpty ? (existingFolder?.name ?? '') : displayName,
        ),
        updatedAt: Value(now),
        microsoftAccount: Value(account),
        remoteId: Value(remoteId),
        remoteEtag: Value(etag ?? existingFolder?.remoteEtag),
        onenoteNotebookId: Value(notebookId),
        onenoteSectionId: Value(remoteId),
      ),
    );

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
    final byIdRows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.id.equals(id) & t.account.equals(account))).get();
    final byId = byIdRows.isEmpty
        ? null
        : (byIdRows..sort((a, b) => a.id.compareTo(b.id))).first;
    if (byId != null) return <String>[byId.remoteId, byId.id];
    final byRemoteRows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.remoteId.equals(id) & t.account.equals(account))).get();
    final byRemote = byRemoteRows.isEmpty
        ? null
        : (byRemoteRows..sort((a, b) => a.id.compareTo(b.id))).first;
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
    final rowRows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.remoteId.equals(id) & t.account.equals(account))).get();
    final row = rowRows.isEmpty
        ? null
        : (rowRows..sort((a, b) => a.id.compareTo(b.id))).first;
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

  Future<Folder?> _convergeFolders(String remoteId) async {
    final candidates =
        await (db.select(db.folders)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.deletedAt.isNull() &
                  (t.onenoteSectionId.equals(remoteId) |
                      t.remoteId.equals(remoteId)),
            ))
            .get();
    if (candidates.isEmpty) return null;
    final sectionRows = await (db.select(
      db.oneNoteSections,
    )..where((t) => t.account.equals(account))).get();
    final linkedFolderIds = <String>{
      for (final r in sectionRows)
        if (r.localFolderId != null) r.localFolderId!,
    };
    final sorted = [...candidates]
      ..sort((a, b) {
        final aLinked = linkedFolderIds.contains(a.id) ? 0 : 1;
        final bLinked = linkedFolderIds.contains(b.id) ? 0 : 1;
        if (aLinked != bLinked) return aLinked.compareTo(bLinked);
        final c = a.createdAt.compareTo(b.createdAt);
        if (c != 0) return c;
        return a.id.compareTo(b.id);
      });
    final canonical = sorted.first;
    for (final dup in sorted.skip(1)) {
      await (db.update(db.notes)..where((t) => t.folderId.equals(dup.id)))
          .write(NotesCompanion(folderId: Value(canonical.id)));
      await (db.update(db.folders)..where((t) => t.parentId.equals(dup.id)))
          .write(FoldersCompanion(parentId: Value(canonical.id)));
      await (db.update(db.oneNoteSections)
            ..where((t) => t.localFolderId.equals(dup.id)))
          .write(OneNoteSectionsCompanion(localFolderId: Value(canonical.id)));
      await (db.delete(db.folders)..where((t) => t.id.equals(dup.id))).go();
    }
    return canonical;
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
