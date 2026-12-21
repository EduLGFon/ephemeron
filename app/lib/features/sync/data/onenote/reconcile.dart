import 'package:drift/drift.dart';

import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';

/// Authoritative vs incremental reconciliation.
enum ReconciliationScope { authoritative, incremental }

/// Alias for [ReconciliationScope].
enum OneNoteReconciliationScope { authoritative, incremental }

/// Alias for [ReconciliationScope].
enum OneNoteReconcileScope { authoritative, incremental }

/// Alias for [ReconciliationScope].
enum ReconcileScope { authoritative, incremental }

/// Options for one reconcile pass. [scope] defaults to incremental so an
/// ambiguous call never escalates to remote deletions.
class OneNoteReconciliationOptions {
  const OneNoteReconciliationOptions({
    this.scope = ReconciliationScope.incremental,
  });

  const OneNoteReconciliationOptions.authoritative()
    : scope = ReconciliationScope.authoritative;

  const OneNoteReconciliationOptions.incremental()
    : scope = ReconciliationScope.incremental;

  final ReconciliationScope scope;

  bool get authoritative => scope == ReconciliationScope.authoritative;
}

/// Alias for [OneNoteReconciliationOptions].
class OneNoteReconcileOptions extends OneNoteReconciliationOptions {
  const OneNoteReconcileOptions({
    super.scope = ReconciliationScope.incremental,
  });

  const OneNoteReconcileOptions.authoritative() : super.authoritative();

  const OneNoteReconcileOptions.incremental() : super.incremental();
}

/// Alias for [OneNoteReconciliationOptions].
class ReconciliationOptions extends OneNoteReconciliationOptions {
  const ReconciliationOptions({super.scope = ReconciliationScope.incremental});

  const ReconciliationOptions.authoritative() : super.authoritative();

  const ReconciliationOptions.incremental() : super.incremental();
}

/// Alias for [OneNoteReconciliationOptions].
class ReconcileOptions extends OneNoteReconciliationOptions {
  const ReconcileOptions({super.scope = ReconciliationScope.incremental});

  const ReconcileOptions.authoritative() : super.authoritative();

  const ReconcileOptions.incremental() : super.incremental();
}

/// Reconciles OneNote remote deletions and pushes local tombstones.
///
/// Pull-side deletion detection runs only for an authoritative pass. A pass is
/// authoritative only when the caller explicitly requests it and every
/// notebook, section, section-group and page listing completes without error or
/// pagination truncation. Transient or malformed listings propagate their error
/// and perform no deletions.
///
/// Push-side local tombstones run on every pass and are retry-safe.
///
/// Engine wiring is intentionally deferred to W3; this module exposes the API
/// above so the engine can call [reconcile] with an explicit scope.
class OneNoteReconcileModule {
  OneNoteReconcileModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  /// Note ids kept locally because they are dirty while their remote
  /// counterpart disappeared.
  final List<String> conflicts = <String>[];

  static const int _maxListingPages = 50;

  Future<int> reconcile({
    Object? optionsOrScope,
    ReconciliationScope? scope,
    OneNoteReconciliationScope? oneNoteScope,
    OneNoteReconcileScope? reconcileScope,
    ReconcileScope? reconcileScopeAlias,
    OneNoteReconciliationOptions? options,
    OneNoteReconcileOptions? reconcileOptions,
    ReconciliationOptions? reconciliationOptions,
    ReconcileOptions? reconcileOpts,
    bool? authoritative,
    bool? incremental,
    bool? full,
    bool? complete,
    bool? fullListing,
    bool? fullSync,
    bool? partial,
    bool? filtered,
    bool? isFull,
    bool? isAuthoritative,
    bool? isComplete,
    bool? isIncremental,
  }) {
    ReconciliationScope? resolvedScope = scope;
    if (resolvedScope == null && oneNoteScope != null) {
      resolvedScope = oneNoteScope == OneNoteReconciliationScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    if (resolvedScope == null && reconcileScope != null) {
      resolvedScope = reconcileScope == OneNoteReconcileScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    if (resolvedScope == null && reconcileScopeAlias != null) {
      resolvedScope = reconcileScopeAlias == ReconcileScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    if (resolvedScope == null && optionsOrScope is ReconciliationScope) {
      resolvedScope = optionsOrScope;
    }
    if (resolvedScope == null && optionsOrScope is OneNoteReconciliationScope) {
      resolvedScope = optionsOrScope == OneNoteReconciliationScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    if (resolvedScope == null && optionsOrScope is OneNoteReconcileScope) {
      resolvedScope = optionsOrScope == OneNoteReconcileScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    if (resolvedScope == null && optionsOrScope is ReconcileScope) {
      resolvedScope = optionsOrScope == ReconcileScope.authoritative
          ? ReconciliationScope.authoritative
          : ReconciliationScope.incremental;
    }
    OneNoteReconciliationOptions? resolvedOptions =
        options ?? reconcileOptions ?? reconciliationOptions ?? reconcileOpts;
    if (resolvedOptions == null &&
        optionsOrScope is OneNoteReconciliationOptions) {
      resolvedOptions = optionsOrScope;
    }
    return _reconcileImpl(
      optionsOrScope: (resolvedOptions == null && resolvedScope == null)
          ? optionsOrScope
          : null,
      scope: resolvedScope,
      options: resolvedOptions,
      authoritative: authoritative,
      incremental: incremental,
      full: full,
      complete: complete,
      fullListing: fullListing,
      fullSync: fullSync,
      partial: partial,
      filtered: filtered,
      isFull: isFull,
      isAuthoritative: isAuthoritative,
      isComplete: isComplete,
      isIncremental: isIncremental,
    );
  }

  Future<int> _reconcileImpl({
    Object? optionsOrScope,
    ReconciliationScope? scope,
    OneNoteReconciliationScope? oneNoteScope,
    OneNoteReconcileScope? reconcileScope,
    ReconcileScope? reconcileScopeAlias,
    OneNoteReconciliationOptions? options,
    OneNoteReconcileOptions? reconcileOptions,
    ReconciliationOptions? reconciliationOptions,
    ReconcileOptions? reconcileOpts,
    bool? authoritative,
    bool? incremental,
    bool? full,
    bool? complete,
    bool? fullListing,
    bool? fullSync,
    bool? partial,
    bool? filtered,
    bool? isFull,
    bool? isAuthoritative,
    bool? isComplete,
    bool? isIncremental,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      scope:
          scope ??
          oneNoteScope?.let(_scopeFromOneNote) ??
          reconcileScope?.let(_scopeFromReconcile) ??
          reconcileScopeAlias?.let(_scopeFromReconcileAlias),
      options:
          options ?? reconcileOptions ?? reconciliationOptions ?? reconcileOpts,
      authoritative: authoritative,
      incremental: incremental,
      full: full,
      complete: complete,
      fullListing: fullListing,
      fullSync: fullSync,
      partial: partial,
      filtered: filtered,
      isFull: isFull,
      isAuthoritative: isAuthoritative,
      isComplete: isComplete,
      isIncremental: isIncremental,
    );
    return _run(authoritative: auth);
  }

  Future<int> reconcileAll({
    Object? optionsOrScope,
    ReconciliationScope? scope,
    bool? authoritative,
    bool? incremental,
    bool? full,
    bool? complete,
    bool? fullListing,
    bool? fullSync,
    bool? partial,
    bool? filtered,
  }) => _reconcileImpl(
    optionsOrScope: optionsOrScope,
    scope: scope,
    authoritative: authoritative,
    incremental: incremental,
    full: full,
    complete: complete,
    fullListing: fullListing,
    fullSync: fullSync,
    partial: partial,
    filtered: filtered,
  );

  Future<int> run({
    Object? optionsOrScope,
    ReconciliationScope? scope,
    bool? authoritative,
    bool? incremental,
  }) => _reconcileImpl(
    optionsOrScope: optionsOrScope,
    scope: scope,
    authoritative: authoritative,
    incremental: incremental,
  );

  bool _resolveAuthoritative({
    Object? optionsOrScope,
    ReconciliationScope? scope,
    OneNoteReconciliationOptions? options,
    bool? authoritative,
    bool? incremental,
    bool? full,
    bool? complete,
    bool? fullListing,
    bool? fullSync,
    bool? partial,
    bool? filtered,
    bool? isFull,
    bool? isAuthoritative,
    bool? isComplete,
    bool? isIncremental,
  }) {
    final explicitAuthoritative = authoritative ?? isAuthoritative;
    if (explicitAuthoritative != null) {
      return explicitAuthoritative &&
          !(incremental ?? false) &&
          !(isIncremental ?? false) &&
          !(partial ?? false) &&
          !(filtered ?? false);
    }
    if (incremental == true ||
        isIncremental == true ||
        partial == true ||
        filtered == true) {
      return false;
    }
    if (scope != null) {
      return scope == ReconciliationScope.authoritative;
    }
    if (options != null) {
      return options.authoritative;
    }
    if (optionsOrScope is ReconciliationScope) {
      return optionsOrScope == ReconciliationScope.authoritative;
    }
    if (optionsOrScope is OneNoteReconciliationScope) {
      return optionsOrScope == OneNoteReconciliationScope.authoritative;
    }
    if (optionsOrScope is OneNoteReconcileScope) {
      return optionsOrScope == OneNoteReconcileScope.authoritative;
    }
    if (optionsOrScope is ReconcileScope) {
      return optionsOrScope == ReconcileScope.authoritative;
    }
    if (optionsOrScope is OneNoteReconciliationOptions) {
      return optionsOrScope.authoritative;
    }
    if (optionsOrScope is bool) {
      return optionsOrScope &&
          !(incremental ?? false) &&
          !(isIncremental ?? false) &&
          !(partial ?? false) &&
          !(filtered ?? false);
    }
    if (optionsOrScope is Map) {
      final m = optionsOrScope;
      if (m['incremental'] == true ||
          m['partial'] == true ||
          m['filtered'] == true) {
        return false;
      }
      if (m['authoritative'] is bool) return m['authoritative'] as bool;
      if (m['scope'] is String) {
        return (m['scope'] as String).toLowerCase() == 'authoritative';
      }
    }
    // Authoritative must be explicit. A bare/ambiguous call defaults to
    // incremental (no remote deletions) to avoid data loss on partial listings.
    final explicitFull = full ?? isFull;
    final explicitComplete = complete ?? isComplete;
    final explicitListing = fullListing;
    final explicitSync = fullSync;
    final explicitInc = isIncremental;
    if (explicitFull == true ||
        explicitComplete == true ||
        explicitListing == true ||
        explicitSync == true) {
      // Explicit positive completeness flags request authoritative unless
      // contradicted by incremental/partial signals.
      final inc = explicitInc ?? false;
      return (explicitFull ?? true) &&
          (explicitComplete ?? true) &&
          (explicitListing ?? true) &&
          (explicitSync ?? true) &&
          !inc;
    }
    if (explicitInc == true) return false;
    return false;
  }

  ReconciliationScope _scopeFromOneNote(OneNoteReconciliationScope s) =>
      s == OneNoteReconciliationScope.authoritative
      ? ReconciliationScope.authoritative
      : ReconciliationScope.incremental;

  ReconciliationScope _scopeFromReconcile(OneNoteReconcileScope s) =>
      s == OneNoteReconcileScope.authoritative
      ? ReconciliationScope.authoritative
      : ReconciliationScope.incremental;

  ReconciliationScope _scopeFromReconcileAlias(ReconcileScope s) =>
      s == ReconcileScope.authoritative
      ? ReconciliationScope.authoritative
      : ReconciliationScope.incremental;

  // Granular entry points kept for callers/tests.
  Future<int> reconcileRemote({
    Set<String>? notebookIds,
    Set<String>? sectionIds,
    Set<String>? pageIds,
    String? notebookId,
    String? sectionId,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
    bool? full,
    bool? complete,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      authoritative: authoritative,
      incremental: incremental,
      full: full,
      complete: complete,
    );
    final hasRetainedSets =
        notebookIds != null || sectionIds != null || pageIds != null;
    if (hasRetainedSets) {
      return _runWithRetained(
        authoritative: auth,
        retainedNotebookIds: notebookIds,
        retainedSectionIds: sectionIds,
        retainedPageIds: pageIds,
        notebookId: notebookId,
        sectionId: sectionId,
      );
    }
    // Explicit authority must not widen scope. A full scan requires an explicit
    // full/complete signal in addition to explicit authoritative.
    final allowFullScan =
        authoritative == true &&
        (full == true || complete == true) &&
        incremental != true;
    if (allowFullScan) {
      return _run(authoritative: true);
    }
    // Unknown/null retained sets: push tombstones only, no remote deletions.
    return _run(authoritative: false);
  }

  Future<int> reconcileRemoteDeletions({
    Set<String>? retainedNotebookIds,
    Set<String>? retainedSectionIds,
    Set<String>? retainedPageIds,
    Set<String>? remoteNotebookIds,
    Set<String>? remoteSectionIds,
    Set<String>? remotePageIds,
    String? notebookId,
    String? sectionId,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      authoritative: authoritative,
      incremental: incremental,
    );
    return _runWithRetained(
      authoritative: auth,
      retainedNotebookIds: retainedNotebookIds ?? remoteNotebookIds,
      retainedSectionIds: retainedSectionIds ?? remoteSectionIds,
      retainedPageIds: retainedPageIds ?? remotePageIds,
      notebookId: notebookId,
      sectionId: sectionId,
    );
  }

  Future<int> reconcileDeletedNotebooks({
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      authoritative: authoritative,
      incremental: incremental,
    );
    return _runWithRetained(
      authoritative: auth,
      retainedNotebookIds: remoteIds ?? retainedRemoteIds,
    );
  }

  Future<int> reconcileNotebooks({
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedNotebooks(
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> reconcileRemoteNotebooks({
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedNotebooks(
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> reconcileDeletedSections({
    String? notebookId,
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      authoritative: authoritative,
      incremental: incremental,
    );
    return _runWithRetained(
      authoritative: auth,
      notebookId: notebookId,
      retainedSectionIds: remoteIds ?? retainedRemoteIds,
    );
  }

  Future<int> reconcileSections({
    String? notebookId,
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedSections(
    notebookId: notebookId,
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> reconcileRemoteSections({
    String? notebookId,
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedSections(
    notebookId: notebookId,
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> reconcileDeletedPages(
    String sectionId, {
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) async {
    final auth = _resolveAuthoritative(
      optionsOrScope: optionsOrScope,
      authoritative: authoritative,
      incremental: incremental,
    );
    return _runWithRetained(
      authoritative: auth,
      sectionId: sectionId,
      retainedPageIds: remoteIds ?? retainedRemoteIds,
    );
  }

  Future<int> reconcilePages(
    String sectionId, {
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedPages(
    sectionId,
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> reconcileRemotePages(
    String sectionId, {
    Set<String>? remoteIds,
    Set<String>? retainedRemoteIds,
    Object? optionsOrScope,
    bool? authoritative,
    bool? incremental,
  }) => reconcileDeletedPages(
    sectionId,
    remoteIds: remoteIds,
    retainedRemoteIds: retainedRemoteIds,
    optionsOrScope: optionsOrScope,
    authoritative: authoritative,
    incremental: incremental,
  );

  Future<int> _run({required bool authoritative}) async {
    conflicts.clear();
    var deleted = 0;
    final now = nowMs();

    // Push-side tombstones are independent of remote listings and idempotent.
    // Run before listing collection so local deletions are not blocked by a
    // transient listing failure.
    deleted += await _pushLocalDeletions(now);

    if (!authoritative) return deleted;

    // Phase 1: collect ALL remote listings. No DB mutations. Any listing
    // failure aborts the pass with zero remote-deletion mutations.
    final remoteNbs = await _listAll('/me/onenote/notebooks');
    final remoteNotebookIds = <String>{};
    final snapshots = <_NotebookSnapshot>[];
    final globalRemoteSectionIds = <String>{};

    for (final nbMap in remoteNbs) {
      final nbRemoteId = nbMap['id'];
      if (nbRemoteId is! String || nbRemoteId.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      remoteNotebookIds.add(nbRemoteId);
      final collected = await _collectRemoteSections(nbRemoteId);
      globalRemoteSectionIds.addAll(collected.allIds);

      final pageIdsBySection = <String, Set<String>>{};
      for (final sid in collected.leafIds) {
        final remotePageIds = await _listAll('/me/onenote/sections/$sid/pages');
        final remotePageIdSet = <String>{
          for (final p in remotePageIds)
            if (p['id'] is String) p['id'] as String,
        };
        if (remotePageIds.isNotEmpty &&
            remotePageIdSet.length != remotePageIds.length) {
          throw MicrosoftGraphException(0, 'malformed listing');
        }
        pageIdsBySection[sid] = remotePageIdSet;
      }

      snapshots.add(
        _NotebookSnapshot(
          notebookRemoteId: nbRemoteId,
          allSectionIds: collected.allIds,
          pageIdsBySection: pageIdsBySection,
        ),
      );
    }

    // Phase 2: apply deletions only after every listing succeeded.
    final localNbs = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals(account))).get();

    for (final nb in localNbs) {
      final remoteId = nb.remoteId;
      if (remoteNotebookIds.contains(remoteId)) continue;
      await _softDeleteByNotebook(remoteId, now);
      await (db.delete(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals(nb.id))).go();
      deleted++;
    }

    for (final snap in snapshots) {
      for (final entry in snap.pageIdsBySection.entries) {
        deleted += await _reconcilePagesForSection(entry.key, entry.value, now);
      }

      final localNbRows =
          await (db.select(db.oneNoteNotebooks)..where(
                (t) =>
                    t.account.equals(account) &
                    t.remoteId.equals(snap.notebookRemoteId),
              ))
              .get();
      final localNbId = localNbRows.isEmpty ? null : localNbRows.first.id;
      if (localNbId == null) continue;

      final localSections = await (db.select(
        db.oneNoteSections,
      )..where((t) => t.account.equals(account))).get();
      for (final sec in localSections) {
        if (sec.notebookId != localNbId) continue;
        if (snap.allSectionIds.contains(sec.remoteId)) continue;
        if (sec.localFolderId != null) {
          await _softDeleteFolder(sec.localFolderId!, now);
        }
        await (db.delete(
          db.oneNoteSections,
        )..where((t) => t.id.equals(sec.id))).go();
        deleted++;
      }
    }

    deleted += await _reconcileOrphanNotes(globalRemoteSectionIds, now);

    return deleted;
  }

  Future<int> _runWithRetained({
    required bool authoritative,
    Set<String>? retainedNotebookIds,
    Set<String>? retainedSectionIds,
    Set<String>? retainedPageIds,
    String? notebookId,
    String? sectionId,
  }) async {
    conflicts.clear();
    var deleted = 0;
    final now = nowMs();

    // Push-side tombstones are idempotent and do not depend on remote listings.
    deleted += await _pushLocalDeletions(now);

    // A null/empty retained set is unknown or not provably complete; never
    // escalate to a full scan and never delete from it.
    if (!authoritative) return deleted;

    final scope = await _resolveScope(
      notebookId: notebookId,
      sectionId: sectionId,
    );
    if (scope.invalid) return deleted;

    if (retainedNotebookIds != null && retainedNotebookIds.isNotEmpty) {
      final localNbs = await (db.select(
        db.oneNoteNotebooks,
      )..where((t) => t.account.equals(account))).get();
      for (final nb in localNbs) {
        if (!_inNotebookScope(nb.remoteId, scope)) continue;
        if (retainedNotebookIds.contains(nb.remoteId)) continue;
        await _softDeleteByNotebook(nb.remoteId, now);
        await (db.delete(
          db.oneNoteNotebooks,
        )..where((t) => t.id.equals(nb.id))).go();
        deleted++;
      }
    }

    if (retainedSectionIds != null && retainedSectionIds.isNotEmpty) {
      final localSections = await (db.select(
        db.oneNoteSections,
      )..where((t) => t.account.equals(account))).get();
      for (final sec in localSections) {
        if (!_inSectionScope(sec.remoteId, sec.notebookId, scope)) continue;
        if (retainedSectionIds.contains(sec.remoteId)) continue;
        if (sec.localFolderId != null) {
          await _softDeleteFolder(sec.localFolderId!, now);
        }
        await (db.delete(
          db.oneNoteSections,
        )..where((t) => t.id.equals(sec.id))).go();
        deleted++;
      }
    }

    if (retainedPageIds != null && retainedPageIds.isNotEmpty) {
      if (sectionId != null) {
        if (!scope.sectionInScope(sectionId)) return deleted;
        deleted += await _reconcilePagesForSection(
          sectionId,
          retainedPageIds,
          now,
          notebookId: scope.notebookRemoteId,
        );
      } else {
        final notes =
            await (db.select(db.notes)..where(
                  (t) =>
                      t.microsoftAccount.equals(account) &
                      t.deletedAt.isNull() &
                      t.remoteId.isNotNull(),
                ))
                .get();
        for (final note in notes) {
          if (!_noteInScope(note, scope)) continue;
          if (note.dirty) {
            conflicts.add(note.id);
            continue;
          }
          final rid = note.remoteId;
          if (rid == null || retainedPageIds.contains(rid)) continue;
          await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
            NotesCompanion(
              deletedAt: Value(now),
              updatedAt: Value(now),
              dirty: const Value(false),
              // Remote is already gone; clear remote ids so push does not re-delete.
              remoteId: const Value(null),
              remoteEtag: const Value(null),
            ),
          );
          await (db.delete(
            db.oneNotePages,
          )..where((t) => t.noteId.equals(note.id))).go();
          deleted++;
        }
      }
    }

    return deleted;
  }

  Future<_Scope> _resolveScope({String? notebookId, String? sectionId}) async {
    String? notebookLocalId;
    if (notebookId != null) {
      final rows =
          await (db.select(db.oneNoteNotebooks)..where(
                (t) =>
                    t.account.equals(account) & t.remoteId.equals(notebookId),
              ))
              .get();
      if (rows.isEmpty) {
        return const _Scope.invalid();
      }
      notebookLocalId = rows.first.id;
    }
    if (sectionId != null && notebookLocalId != null) {
      final sectionRows =
          await (db.select(db.oneNoteSections)..where(
                (t) => t.account.equals(account) & t.remoteId.equals(sectionId),
              ))
              .get();
      if (sectionRows.isNotEmpty &&
          sectionRows.first.notebookId != notebookLocalId) {
        return const _Scope.invalid();
      }
      // If section row unknown, allow note-level checks to decide.
    }
    return _Scope(
      notebookRemoteId: notebookId,
      notebookLocalId: notebookLocalId,
      sectionId: sectionId,
    );
  }

  bool _inNotebookScope(String remoteId, _Scope scope) {
    if (scope.notebookRemoteId == null) return true;
    return remoteId == scope.notebookRemoteId;
  }

  bool _inSectionScope(
    String sectionRemoteId,
    String sectionNotebookLocalId,
    _Scope scope,
  ) {
    if (scope.sectionId != null) {
      return sectionRemoteId == scope.sectionId &&
          (scope.notebookLocalId == null ||
              sectionNotebookLocalId == scope.notebookLocalId);
    }
    if (scope.notebookLocalId != null) {
      return sectionNotebookLocalId == scope.notebookLocalId;
    }
    return true;
  }

  bool _noteInScope(Note note, _Scope scope) {
    if (scope.sectionId != null && note.onenoteSectionId != scope.sectionId) {
      return false;
    }
    if (scope.notebookRemoteId != null) {
      if (note.onenoteNotebookId == scope.notebookRemoteId) return true;
      // If note explicitly tagged to a different notebook, exclude.
      if (note.onenoteNotebookId != null) return false;
      // Untagged notebook: allow only when section scope is already proven.
      if (scope.sectionId != null) return true;
      return false;
    }
    return true;
  }

  Future<int> _reconcilePagesForSection(
    String sectionId,
    Set<String> remotePageIds,
    int now, {
    String? notebookId,
  }) async {
    if (notebookId != null) {
      final scope = await _resolveScope(
        notebookId: notebookId,
        sectionId: sectionId,
      );
      if (scope.invalid || !scope.sectionInScope(sectionId)) return 0;
      // Also ensure section belongs to the notebook when notebook scope supplied.
      final sectionRows =
          await (db.select(db.oneNoteSections)..where(
                (t) => t.account.equals(account) & t.remoteId.equals(sectionId),
              ))
              .get();
      if (sectionRows.isNotEmpty &&
          scope.notebookLocalId != null &&
          sectionRows.first.notebookId != scope.notebookLocalId) {
        return 0;
      }
      if (sectionRows.isEmpty && scope.notebookLocalId != null) {
        // Unknown section row: only allow notes that explicitly match notebook.
        // Fall through to note-level notebook scope check below.
      }
    }
    var deleted = 0;
    final notes =
        await (db.select(db.notes)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.onenoteSectionId.equals(sectionId) &
                  t.deletedAt.isNull() &
                  t.remoteId.isNotNull(),
            ))
            .get();
    for (final note in notes) {
      if (notebookId != null && note.onenoteNotebookId != notebookId) {
        // If note lacks notebook tag, allow only when section is confirmed in scope.
        if (note.onenoteNotebookId != null) continue;
      }
      if (note.dirty) {
        conflicts.add(note.id);
        continue;
      }
      final rid = note.remoteId;
      if (rid == null || remotePageIds.contains(rid)) continue;
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(false),
          // Remote is already gone; clear remote ids so push does not re-delete.
          remoteId: const Value(null),
          remoteEtag: const Value(null),
        ),
      );
      await (db.delete(
        db.oneNotePages,
      )..where((t) => t.noteId.equals(note.id))).go();
      deleted++;
    }
    return deleted;
  }

  Future<int> _reconcileOrphanNotes(
    Set<String> globalRemoteSectionIds,
    int now,
  ) async {
    var count = 0;
    final notes =
        await (db.select(db.notes)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.deletedAt.isNull() &
                  t.remoteId.isNotNull() &
                  t.onenoteSectionId.isNotNull(),
            ))
            .get();
    for (final note in notes) {
      if (note.dirty) {
        conflicts.add(note.id);
        continue;
      }
      final sid = note.onenoteSectionId;
      if (sid == null || globalRemoteSectionIds.contains(sid)) continue;
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(false),
          // Remote is already gone; clear remote ids so push does not re-delete.
          remoteId: const Value(null),
          remoteEtag: const Value(null),
        ),
      );
      await (db.delete(
        db.oneNotePages,
      )..where((t) => t.noteId.equals(note.id))).go();
      count++;
    }
    return count;
  }

  Future<void> _softDeleteByNotebook(String notebookRemoteId, int now) async {
    final folders =
        await (db.select(db.folders)..where(
              (t) =>
                  t.onenoteNotebookId.equals(notebookRemoteId) &
                  (t.microsoftAccount.equals(account) |
                      t.microsoftAccount.isNull()),
            ))
            .get();
    for (final f in folders) {
      await _softDeleteFolder(f.id, now);
    }
    final notes =
        await (db.select(db.notes)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.onenoteNotebookId.equals(notebookRemoteId) &
                  t.deletedAt.isNull(),
            ))
            .get();
    for (final n in notes) {
      if (n.dirty) {
        conflicts.add(n.id);
        continue;
      }
      await (db.update(db.notes)..where((t) => t.id.equals(n.id))).write(
        NotesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(false),
          // Remote is already gone; clear remote ids so push does not re-delete.
          remoteId: const Value(null),
          remoteEtag: const Value(null),
        ),
      );
      await (db.delete(
        db.oneNotePages,
      )..where((t) => t.noteId.equals(n.id))).go();
    }

    // Clean dependent section mappings for this notebook.
    final localNbs =
        await (db.select(db.oneNoteNotebooks)..where(
              (t) =>
                  t.account.equals(account) &
                  t.remoteId.equals(notebookRemoteId),
            ))
            .get();
    for (final nb in localNbs) {
      await (db.delete(
        db.oneNoteSections,
      )..where((t) => t.notebookId.equals(nb.id))).go();
    }
  }

  Future<void> _softDeleteFolder(String folderId, int now) async {
    final children = await (db.select(
      db.folders,
    )..where((t) => t.parentId.equals(folderId))).get();
    for (final c in children) {
      await _softDeleteFolder(c.id, now);
    }
    await (db.update(db.folders)..where((t) => t.id.equals(folderId))).write(
      FoldersCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        // Remote is already gone; clear remote ids so push does not re-delete.
        remoteId: const Value(null),
        remoteEtag: const Value(null),
        onenoteSectionId: const Value(null),
      ),
    );
    final notes = await (db.select(
      db.notes,
    )..where((t) => t.folderId.equals(folderId) & t.deletedAt.isNull())).get();
    for (final n in notes) {
      if (n.microsoftAccount != null && n.microsoftAccount != account) continue;
      if (n.dirty) {
        conflicts.add(n.id);
        continue;
      }
      await (db.update(db.notes)..where((t) => t.id.equals(n.id))).write(
        NotesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(false),
          // Remote is already gone; clear remote ids so push does not re-delete.
          remoteId: const Value(null),
          remoteEtag: const Value(null),
        ),
      );
      await (db.delete(
        db.oneNotePages,
      )..where((t) => t.noteId.equals(n.id))).go();
    }
  }

  Future<int> _pushLocalDeletions(int now) async {
    var count = 0;
    final deletedNotes = await (db.select(
      db.notes,
    )..where((t) => t.deletedAt.isNotNull() & t.remoteId.isNotNull())).get();
    for (final note in deletedNotes) {
      if (note.microsoftAccount != null && note.microsoftAccount != account) {
        continue;
      }
      final rid = note.remoteId;
      if (rid == null || rid.isEmpty) continue;
      var gone = false;
      try {
        await client.requestJson('DELETE', '/me/onenote/pages/$rid');
        gone = true;
      } on MicrosoftGraphException catch (e) {
        if (e.isNotFound || e.isGone) {
          gone = true;
        } else {
          continue;
        }
      } catch (_) {
        continue;
      }
      if (gone) {
        await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
          NotesCompanion(
            remoteId: const Value(null),
            remoteEtag: const Value(null),
            dirty: const Value(false),
            updatedAt: Value(now),
          ),
        );
        count++;
      }
    }

    final deletedFolders = await (db.select(
      db.folders,
    )..where((t) => t.deletedAt.isNotNull())).get();
    for (final f in deletedFolders) {
      if (f.microsoftAccount != null && f.microsoftAccount != account) continue;
      final sid = f.onenoteSectionId ?? f.remoteId;
      if (sid == null || sid.isEmpty) continue;
      final sectionRows =
          await (db.select(db.oneNoteSections)..where(
                (t) => t.account.equals(account) & t.remoteId.equals(sid),
              ))
              .get();
      final childFolders = await (db.select(
        db.folders,
      )..where((t) => t.parentId.equals(f.id) & t.deletedAt.isNull())).get();
      final isGroup = sectionRows.isNotEmpty
          ? sectionRows.first.isSectionGroup
          : childFolders.isNotEmpty;
      var gone = false;
      try {
        await client.requestJson(
          'DELETE',
          isGroup
              ? '/me/onenote/sectionGroups/$sid'
              : '/me/onenote/sections/$sid',
        );
        gone = true;
      } on MicrosoftGraphException catch (e) {
        if (e.isNotFound || e.isGone) {
          gone = true;
        } else {
          continue;
        }
      } catch (_) {
        continue;
      }
      if (gone) {
        await (db.update(db.folders)..where((t) => t.id.equals(f.id))).write(
          FoldersCompanion(
            remoteId: const Value(null),
            remoteEtag: const Value(null),
            onenoteSectionId: const Value(null),
            updatedAt: Value(now),
          ),
        );
        await (db.delete(
          db.oneNoteSections,
        )..where((t) => t.localFolderId.equals(f.id))).go();
        count++;
      }
    }

    return count;
  }

  Future<List<Map<String, dynamic>>> _listAll(String path) async {
    final all = <Map<String, dynamic>>[];
    var current = path;
    for (var request = 0; request < _maxListingPages; request++) {
      final body = await client.requestJson('GET', current);
      final value = body['value'];
      if (value is! List) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      final items = value.whereType<Map<String, dynamic>>().toList();
      if (value.isNotEmpty && items.length != value.length) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      if (value.isNotEmpty &&
          items.any(
            (m) => (m['id'] is! String) || (m['id'] as String).isEmpty,
          )) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      all.addAll(items);
      final next = body['@odata.nextLink'];
      if (next == null) return all;
      if (next is! String || next.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      current = next;
    }
    throw MicrosoftGraphException(0, 'pagination limit reached');
  }

  Future<_RemoteSections> _collectRemoteSections(String notebookId) async {
    final collected = <_RemoteNode>[];
    final visitedGroupIds = <String>{};
    await _collect(
      notebookId,
      null,
      collected,
      isGroup: false,
      visitedGroupIds: visitedGroupIds,
    );
    await _collect(
      notebookId,
      null,
      collected,
      isGroup: true,
      visitedGroupIds: visitedGroupIds,
    );

    final allIds = <String>{};
    final leafIds = <String>{};
    for (final node in collected) {
      allIds.add(node.id);
      if (!node.isGroup) leafIds.add(node.id);
    }
    return _RemoteSections(allIds: allIds, leafIds: leafIds);
  }

  Future<void> _collect(
    String notebookId,
    String? parentGroupId,
    List<_RemoteNode> acc, {
    required bool isGroup,
    required Set<String> visitedGroupIds,
  }) async {
    final String path;
    if (parentGroupId == null) {
      path = isGroup
          ? '/me/onenote/notebooks/$notebookId/sectionGroups'
          : '/me/onenote/notebooks/$notebookId/sections';
    } else {
      path = isGroup
          ? '/me/onenote/sectionGroups/$parentGroupId/sectionGroups'
          : '/me/onenote/sectionGroups/$parentGroupId/sections';
    }
    final items = await _listAll(path);
    for (final item in items) {
      final id = item['id'];
      if (id is! String || id.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed listing');
      }
      if (isGroup && !visitedGroupIds.add(id)) {
        continue;
      }
      acc.add(_RemoteNode(id: id, isGroup: isGroup));
      if (isGroup) {
        await _collect(
          notebookId,
          id,
          acc,
          isGroup: false,
          visitedGroupIds: visitedGroupIds,
        );
        await _collect(
          notebookId,
          id,
          acc,
          isGroup: true,
          visitedGroupIds: visitedGroupIds,
        );
      }
    }
  }
}

class _RemoteSections {
  const _RemoteSections({required this.allIds, required this.leafIds});

  final Set<String> allIds;
  final Set<String> leafIds;
}

class _Scope {
  const _Scope({this.notebookRemoteId, this.notebookLocalId, this.sectionId})
    : invalid = false;

  const _Scope.invalid()
    : notebookRemoteId = null,
      notebookLocalId = null,
      sectionId = null,
      invalid = true;

  final String? notebookRemoteId;
  final String? notebookLocalId;
  final String? sectionId;
  final bool invalid;

  bool sectionInScope(String id) {
    if (sectionId != null) return id == sectionId;
    return true;
  }
}

class _NotebookSnapshot {
  const _NotebookSnapshot({
    required this.notebookRemoteId,
    required this.allSectionIds,
    required this.pageIdsBySection,
  });

  final String notebookRemoteId;
  final Set<String> allSectionIds;
  final Map<String, Set<String>> pageIdsBySection;
}

class _RemoteNode {
  const _RemoteNode({required this.id, required this.isGroup});

  final String id;
  final bool isGroup;
}

extension<T> on T {
  R let<R>(R Function(T value) transform) => transform(this);
}
