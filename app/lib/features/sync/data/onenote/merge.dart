// OneNote 3-way merge for page title/body.
//
// Pure merge logic plus a small DB/client module. No Flutter/UI imports.
// The engine/pages layers may wire this in; this file does not edit them.
//
// Conflict policy (deterministic, no data loss):
// - One-sided edit (local==base, remote changed OR remote==base, local changed):
//   take the changed side.
// - Both changed to the same value: converge (no conflict).
// - Both changed to different values: keep the local (dirty) version in place
//   and create a conflict-copy note containing the remote version. The copy id
//   is derived from (account, remoteId, remote etag/content fingerprint) so the
//   same conflict never creates a duplicate on repeated sync. The local note
//   remains dirty so its edits are pushed on the next push pass.
// - Base unknown but local is dirty and differs from remote: treat as conflict
//   (keep both) rather than silently overwriting either side.

import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../../core/time/time.dart';
import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'html_markdown.dart';
import 'models.dart';

/// Inputs for a 3-way merge of one page's editable fields.
class OneNoteMergeInput {
  const OneNoteMergeInput({
    required this.baseTitle,
    required this.baseBody,
    required this.localTitle,
    required this.localBody,
    required this.remoteTitle,
    required this.remoteBody,
    required this.localDirty,
  });

  final String? baseTitle;
  final String? baseBody;
  final String localTitle;
  final String localBody;
  final String remoteTitle;
  final String remoteBody;
  final bool localDirty;
}

/// Outcome of a 3-way merge.
class OneNoteMergeOutcome {
  const OneNoteMergeOutcome({
    required this.mergedTitle,
    required this.mergedBody,
    required this.conflict,
    required this.takeRemote,
    required this.takeLocal,
    required this.localUnchanged,
  });

  /// Title to keep on the primary (local) note.
  final String mergedTitle;

  /// Body to keep on the primary (local) note.
  final String mergedBody;

  /// True when both sides changed differently.
  final bool conflict;

  /// True when the remote version should be applied to the local note.
  final bool takeRemote;

  /// True when the local version should be pushed (local wins).
  final bool takeLocal;

  /// True when nothing changed on either side (or local not dirty and equal).
  final bool localUnchanged;
}

/// Pure 3-way merge. No IO.
class OneNoteThreeWayMerge {
  const OneNoteThreeWayMerge();

  static String _norm(String s) => decodeHtmlEntities(s);

  static bool _eq(String a, String b) => _norm(a) == _norm(b);

  OneNoteMergeOutcome merge(OneNoteMergeInput input) {
    final baseTitle = input.baseTitle;
    final baseBody = input.baseBody;
    final localTitle = input.localTitle;
    final localBody = input.localBody;
    final remoteTitle = input.remoteTitle;
    final remoteBody = input.remoteBody;

    final localTitleChanged = baseTitle != null && !_eq(localTitle, baseTitle);
    final localBodyChanged = baseBody != null && !_eq(localBody, baseBody);
    final remoteTitleChanged =
        baseTitle != null && !_eq(remoteTitle, baseTitle);
    final remoteBodyChanged = baseBody != null && !_eq(remoteBody, baseBody);

    final localChanged = localTitleChanged || localBodyChanged;
    final remoteChanged = remoteTitleChanged || remoteBodyChanged;

    // No base snapshot: be conservative. If local is dirty and differs from
    // remote, keep both (conflict) to avoid silent overwrite.
    if (baseTitle == null || baseBody == null) {
      if (!input.localDirty) {
        return OneNoteMergeOutcome(
          mergedTitle: remoteTitle,
          mergedBody: remoteBody,
          conflict: false,
          takeRemote:
              !_eq(remoteTitle, localTitle) || !_eq(remoteBody, localBody),
          takeLocal: false,
          localUnchanged:
              _eq(remoteTitle, localTitle) && _eq(remoteBody, localBody),
        );
      }
      final same = _eq(localTitle, remoteTitle) && _eq(localBody, remoteBody);
      if (same) {
        return OneNoteMergeOutcome(
          mergedTitle: localTitle,
          mergedBody: localBody,
          conflict: false,
          takeRemote: false,
          takeLocal: false,
          localUnchanged: true,
        );
      }
      // Dirty local, no base, differs from remote: conflict, preserve local.
      return OneNoteMergeOutcome(
        mergedTitle: localTitle,
        mergedBody: localBody,
        conflict: true,
        takeRemote: false,
        takeLocal: true,
        localUnchanged: false,
      );
    }

    if (!localChanged && !remoteChanged) {
      final remoteDiffersRaw =
          remoteTitle != localTitle || remoteBody != localBody;
      if (remoteDiffersRaw && !input.localDirty) {
        // Semantically identical but encoding differs (e.g. entities decoded);
        // normalize stored content to the remote/canonical form.
        return OneNoteMergeOutcome(
          mergedTitle: remoteTitle,
          mergedBody: remoteBody,
          conflict: false,
          takeRemote: true,
          takeLocal: false,
          localUnchanged: false,
        );
      }
      return OneNoteMergeOutcome(
        mergedTitle: localTitle,
        mergedBody: localBody,
        conflict: false,
        takeRemote: false,
        takeLocal: false,
        localUnchanged: true,
      );
    }

    if (localChanged && !remoteChanged) {
      return OneNoteMergeOutcome(
        mergedTitle: localTitle,
        mergedBody: localBody,
        conflict: false,
        takeRemote: false,
        takeLocal: input.localDirty,
        localUnchanged: false,
      );
    }

    if (!localChanged && remoteChanged) {
      // If local is dirty but its content equals base, remote wins safely.
      return OneNoteMergeOutcome(
        mergedTitle: remoteTitle,
        mergedBody: remoteBody,
        conflict: false,
        takeRemote: true,
        takeLocal: false,
        localUnchanged: false,
      );
    }

    // Both changed.
    final same = _eq(localTitle, remoteTitle) && _eq(localBody, remoteBody);
    if (same) {
      return OneNoteMergeOutcome(
        mergedTitle: localTitle,
        mergedBody: localBody,
        conflict: false,
        takeRemote: false,
        takeLocal: input.localDirty,
        localUnchanged: false,
      );
    }

    // Conflict: keep local, caller creates a remote conflict copy.
    return OneNoteMergeOutcome(
      mergedTitle: localTitle,
      mergedBody: localBody,
      conflict: true,
      takeRemote: false,
      takeLocal: true,
      localUnchanged: false,
    );
  }

  /// Deterministic conflict-copy note id for a remote version.
  /// Same (account, remoteId, fingerprint) => same id => no duplicates.
  static String conflictCopyId({
    required String account,
    required String remoteId,
    required String remoteTitle,
    required String remoteBody,
    required String? remoteEtag,
  }) {
    final fp = fingerprint(remoteTitle, remoteBody, remoteEtag);
    final raw = 'onenote-conflict|$account|$remoteId|$fp';
    final hex = _stableHex(raw);
    return 'on-conflict-${hex.substring(0, 24)}';
  }

  /// Stable fingerprint for a remote version.
  /// Content-based so etag churn does not duplicate conflict copies.
  static String fingerprint(String title, String body, String? etag) {
    final raw = '$title\n---\n$body';
    final h = _stableHex(raw).substring(0, 16);
    return 'content:$h';
  }

  /// Deterministic conflict-copy title.
  static String conflictCopyTitle(String remoteTitle, String? remoteEtag) {
    final base = remoteTitle.trim().isEmpty ? 'Untitled' : remoteTitle.trim();
    final suffix = remoteEtag == null || remoteEtag.isEmpty
        ? 'conflict copy'
        : 'conflict ${_stableHex(remoteEtag).substring(0, 6)}';
    return '$base ($suffix)';
  }

  // FNV-1a 32-bit mixed, deterministic, no external package.
  static String _stableHex(String input) {
    var h1 = 0x811c9dc5;
    var h2 = 0x811c9dc5;
    const p1 = 0x01000193;
    const p2 = 0x01000193;
    final bytes = utf8.encode(input);
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      h1 ^= b;
      h1 = (h1 * p1) & 0xFFFFFFFF;
      h2 ^= b + i;
      h2 = (h2 * p2) & 0xFFFFFFFF;
    }
    // Second pass with different seed for spread.
    var h3 = 0x9e3779b1;
    for (final b in bytes) {
      h3 ^= b;
      h3 = ((h3 * 0x5bd1e995) + 1) & 0xFFFFFFFF;
    }
    var h4 = 0x7f4a7c15;
    for (var i = bytes.length - 1; i >= 0; i--) {
      h4 ^= bytes[i];
      h4 = (h4 * 0x27d4eb2d) & 0xFFFFFFFF;
    }
    String hex(int v) => v.toUnsigned(32).toRadixString(16).padLeft(8, '0');
    return hex(h1) + hex(h2) + hex(h3) + hex(h4);
  }
}

/// Result of applying a merge to DB state.
class OneNoteMergeApplyResult {
  const OneNoteMergeApplyResult({
    required this.outcome,
    required this.conflictCopyNoteId,
    required this.appliedRemote,
    required this.wroteConflictCopy,
    this.remoteDeleted = false,
  });

  final OneNoteMergeOutcome outcome;
  final String? conflictCopyNoteId;
  final bool appliedRemote;
  final bool wroteConflictCopy;

  /// True when the remote page returned 404 (remote gone). Local data is kept.
  final bool remoteDeleted;
}

/// DB/client module for OneNote 3-way merge.
///
/// Unit-testable with fakes (uses [MicrosoftGraphRequestClient] only).
/// Does not edit engine/pages wiring; callers can adopt these methods.
class OneNoteMergeModule {
  OneNoteMergeModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  static const OneNoteThreeWayMerge _merger = OneNoteThreeWayMerge();

  /// Compatibility shim for the original W2 stub signature.
  /// Prefer [OneNoteThreeWayMerge] / [mergeRemoteIntoLocal] for full behavior.
  Future<OneNoteMergeResult> merge({
    required String baseTitle,
    required String baseBody,
    required String localTitle,
    required String localBody,
    required String remoteTitle,
    required String remoteBody,
  }) async {
    final o = _merger.merge(
      OneNoteMergeInput(
        baseTitle: baseTitle,
        baseBody: baseBody,
        localTitle: localTitle,
        localBody: localBody,
        remoteTitle: remoteTitle,
        remoteBody: remoteBody,
        localDirty: localTitle != baseTitle || localBody != baseBody,
      ),
    );
    return OneNoteMergeResult(
      title: o.mergedTitle,
      body: o.mergedBody,
      conflict: o.conflict,
      conflictCopyTitle: o.conflict
          ? OneNoteThreeWayMerge.conflictCopyTitle(remoteTitle, null)
          : null,
    );
  }

  /// Fetches remote page content and merges it into the local note/page row.
  ///
  /// - Preserves dirty local content (never silent overwrite).
  /// - On conflict creates a deterministic conflict copy note.
  /// - Repeated calls with identical remote state converge with no duplicates.
  /// - Remote 404 (deleted): keeps local dirty note, no data loss.
  Future<OneNoteMergeApplyResult> mergeRemoteIntoLocal({
    required String noteId,
    required String remotePageId,
    String? remoteEtagHint,
  }) async {
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals(noteId))).getSingleOrNull();
    if (note == null) {
      throw StateError('OneNoteMergeModule: note not found: $noteId');
    }
    final page =
        await (db.select(db.oneNotePages)..where(
              (t) =>
                  t.account.equals(account) &
                  (t.noteId.equals(noteId) | t.remoteId.equals(remotePageId)),
            ))
            .getSingleOrNull();

    final _RemotePage remote;
    try {
      remote = await _fetchRemote(remotePageId, remoteEtagHint);
    } on MicrosoftGraphException catch (e) {
      if (e.status == 404) {
        // Remote page deleted. Keep dirty local content intact; do not
        // advance/clear base. Surface as remoteDeleted for caller handling.
        return OneNoteMergeApplyResult(
          outcome: OneNoteMergeOutcome(
            mergedTitle: note.title,
            mergedBody: note.body ?? '',
            conflict: false,
            takeRemote: false,
            takeLocal: note.dirty,
            localUnchanged: !note.dirty,
          ),
          conflictCopyNoteId: null,
          appliedRemote: false,
          wroteConflictCopy: false,
          remoteDeleted: true,
        );
      }
      rethrow;
    }
    final input = OneNoteMergeInput(
      baseTitle: page?.baseTitle,
      baseBody: page?.baseBody,
      localTitle: note.title,
      localBody: note.body ?? '',
      remoteTitle: remote.title,
      remoteBody: remote.body,
      localDirty: note.dirty,
    );
    final outcome = _merger.merge(input);

    if (outcome.localUnchanged) {
      // Still refresh base/etag metadata if remote etag changed but content same.
      await _refreshBaseIfNeeded(note: note, page: page, remote: remote);
      return OneNoteMergeApplyResult(
        outcome: outcome,
        conflictCopyNoteId: null,
        appliedRemote: false,
        wroteConflictCopy: false,
      );
    }

    if (outcome.conflict) {
      final copyId = await _ensureConflictCopy(
        note: note,
        page: page,
        remote: remote,
        remotePageId: remotePageId,
      );
      // Keep local dirty content intact. Advance base to remote so next sync
      // sees "local changed, remote unchanged" (one-sided) and does not create
      // another conflict copy.
      await _advanceBaseToRemote(
        note: note,
        page: page,
        remote: remote,
        remotePageId: remotePageId,
      );
      return OneNoteMergeApplyResult(
        outcome: outcome,
        conflictCopyNoteId: copyId,
        appliedRemote: false,
        wroteConflictCopy: copyId != null,
      );
    }

    if (outcome.takeRemote) {
      await _applyRemote(note: note, page: page, remote: remote);
      return OneNoteMergeApplyResult(
        outcome: outcome,
        conflictCopyNoteId: null,
        appliedRemote: true,
        wroteConflictCopy: false,
      );
    }

    // takeLocal: leave local dirty content for push; refresh remote etag/base
    // marker only if needed. Do not mark clean.
    await _refreshRemoteEtagOnly(note: note, page: page, remote: remote);
    return OneNoteMergeApplyResult(
      outcome: outcome,
      conflictCopyNoteId: null,
      appliedRemote: false,
      wroteConflictCopy: false,
    );
  }

  /// Pushes local note content with 412/If-Match handling.
  ///
  /// On 412: re-fetch remote, merge, retry once more. Converges without data
  /// loss. Returns the final etag (or null if not determinable).
  ///
  /// [maxConflictRetries] bounds refetch-merge-retry cycles (default 2).
  Future<String?> pushMerged({
    required String noteId,
    required String remotePageId,
    int maxConflictRetries = 2,
  }) async {
    var etag = await _currentEtag(noteId);
    for (var attempt = 0; attempt <= maxConflictRetries; attempt++) {
      final note = await (db.select(
        db.notes,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) throw StateError('note not found: $noteId');
      if (note.deletedAt != null) return etag;
      if (!note.dirty) return note.remoteEtag ?? etag;

      final bodyHtml = markdownToHtml(note.body ?? '');
      final patchBody = jsonEncode(<Map<String, dynamic>>[
        {'target': 'title', 'action': 'replace', 'content': note.title},
        {'target': 'body', 'action': 'replace', 'content': bodyHtml},
      ]);
      try {
        final resp = await client.requestText(
          'PATCH',
          '/me/onenote/pages/${Uri.encodeComponent(remotePageId)}/content',
          body: patchBody,
          contentType: 'application/json',
          headers: etag == null || etag.isEmpty ? null : {'If-Match': etag},
        );
        final newEtag = _extractEtag(resp) ?? etag;
        await _markPushed(noteId: noteId, etag: newEtag);
        return newEtag;
      } on MicrosoftGraphException catch (e) {
        if (e.status != 412 || attempt == maxConflictRetries) rethrow;
        // 412: re-fetch, merge, retry.
        await mergeRemoteIntoLocal(noteId: noteId, remotePageId: remotePageId);
        // merge may have resolved to remote (appliedRemote) or created a
        // conflict copy while keeping local dirty. Refresh etag for retry.
        final refreshed = await (db.select(
          db.notes,
        )..where((t) => t.id.equals(noteId))).getSingleOrNull();
        etag = refreshed?.remoteEtag ?? etag;
        if (refreshed != null && !refreshed.dirty) {
          // Merge decided remote wins / no-op; nothing to push.
          return etag;
        }
        // loop retries with merged local content.
      }
    }
    return etag;
  }

  Future<_RemotePage> _fetchRemote(
    String remotePageId,
    String? etagHint,
  ) async {
    final meta = await client.requestJson(
      'GET',
      '/me/onenote/pages/${Uri.encodeComponent(remotePageId)}',
    );
    final title = (meta['title'] as String?) ?? '';
    final etag =
        meta['@odata.etag'] as String? ?? meta['etag'] as String? ?? etagHint;
    final html = await client.requestText(
      'GET',
      '/me/onenote/pages/${Uri.encodeComponent(remotePageId)}/content',
    );
    final body = stripLeadingTitleHeading(htmlToMarkdown(html), title);
    return _RemotePage(title: title, body: body, etag: etag, html: html);
  }

  Future<void> _applyRemote({
    required Note note,
    required OneNotePage? page,
    required _RemotePage remote,
  }) async {
    final now = nowMs();
    await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
      NotesCompanion(
        title: Value(remote.title),
        body: Value(remote.body),
        remoteEtag: Value(remote.etag),
        dirty: const Value(false),
        updatedAt: Value(now),
      ),
    );
    if (page != null) {
      await (db.update(
        db.oneNotePages,
      )..where((t) => t.id.equals(page.id))).write(
        OneNotePagesCompanion(
          baseTitle: Value(remote.title),
          baseBody: Value(remote.body),
          remoteHtml: Value(remote.html),
          etag: Value(remote.etag),
          lastSyncedUtc: Value(now),
        ),
      );
    }
  }

  Future<void> _advanceBaseToRemote({
    required Note note,
    required OneNotePage? page,
    required _RemotePage remote,
    required String remotePageId,
  }) async {
    // Do NOT touch local title/body/dirty. Only move base snapshot to remote
    // so the conflict is recognized as resolved (local-vs-base becomes the
    // only delta) and no duplicate conflict copy is created.
    if (page != null) {
      await (db.update(
        db.oneNotePages,
      )..where((t) => t.id.equals(page.id))).write(
        OneNotePagesCompanion(
          baseTitle: Value(remote.title),
          baseBody: Value(remote.body),
          remoteHtml: Value(remote.html),
          etag: Value(remote.etag),
          lastSyncedUtc: Value(nowMs()),
        ),
      );
    }
    // Refresh etag on note so a future push uses latest If-Match.
    // Also ensure remoteId is coherent when it was missing.
    final needsRemoteId = note.remoteId == null || note.remoteId!.isEmpty;
    final needsEtag = note.remoteEtag != remote.etag;
    if (needsEtag || needsRemoteId) {
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(
          remoteEtag: Value(remote.etag),
          remoteId: needsRemoteId ? Value(remotePageId) : const Value.absent(),
        ),
      );
    }
  }

  Future<void> _refreshRemoteEtagOnly({
    required Note note,
    required OneNotePage? page,
    required _RemotePage remote,
  }) async {
    if (note.remoteEtag != remote.etag) {
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(remoteEtag: Value(remote.etag)),
      );
    }
    // Keep base as-is (local is the winner). No-op on page snapshot.
  }

  Future<void> _refreshBaseIfNeeded({
    required Note note,
    required OneNotePage? page,
    required _RemotePage remote,
  }) async {
    if (page == null) return;
    final same =
        page.etag == remote.etag &&
        page.baseTitle == remote.title &&
        page.baseBody == remote.body;
    if (same) return;
    await (db.update(
      db.oneNotePages,
    )..where((t) => t.id.equals(page.id))).write(
      OneNotePagesCompanion(
        baseTitle: Value(remote.title),
        baseBody: Value(remote.body),
        remoteHtml: Value(remote.html),
        etag: Value(remote.etag),
        lastSyncedUtc: Value(nowMs()),
      ),
    );
    if (note.remoteEtag != remote.etag) {
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(remoteEtag: Value(remote.etag)),
      );
    }
  }

  Future<String?> _ensureConflictCopy({
    required Note note,
    required OneNotePage? page,
    required _RemotePage remote,
    required String remotePageId,
  }) async {
    final remoteId = note.remoteId ?? page?.remoteId ?? remotePageId;
    final copyId = OneNoteThreeWayMerge.conflictCopyId(
      account: account,
      remoteId: remoteId,
      remoteTitle: remote.title,
      remoteBody: remote.body,
      remoteEtag: remote.etag,
    );
    final existing = await (db.select(
      db.notes,
    )..where((t) => t.id.equals(copyId))).getSingleOrNull();
    if (existing != null) {
      await _ensureRemoteKeysCoherent(
        note: note,
        page: page,
        remotePageId: remotePageId,
      );
      return null; // deterministic: already created for this remote version
    }
    final title = OneNoteThreeWayMerge.conflictCopyTitle(
      remote.title,
      remote.etag,
    );
    final now = nowMs();
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: copyId,
            folderId: Value(note.folderId),
            title: Value(title),
            body: Value(remote.body),
            createdAt: now,
            updatedAt: now,
            dirty: const Value(false),
            // Conflict copy is local-only (no remoteId) to avoid pushing it as
            // a page update. It preserves remote content for the user.
            remoteId: const Value(null),
            remoteEtag: const Value(null),
            microsoftAccount: Value(account),
            onenoteNotebookId: Value(note.onenoteNotebookId),
            onenoteSectionId: Value(note.onenoteSectionId),
          ),
        );
    await _ensureRemoteKeysCoherent(
      note: note,
      page: page,
      remotePageId: remotePageId,
    );
    return copyId;
  }

  Future<void> _ensureRemoteKeysCoherent({
    required Note note,
    required OneNotePage? page,
    required String remotePageId,
  }) async {
    if (note.remoteId == null || note.remoteId!.isEmpty) {
      await (db.update(db.notes)..where((t) => t.id.equals(note.id))).write(
        NotesCompanion(remoteId: Value(remotePageId)),
      );
    }
    if (page != null && page.remoteId != remotePageId) {
      await (db.update(db.oneNotePages)..where((t) => t.id.equals(page.id)))
          .write(OneNotePagesCompanion(remoteId: Value(remotePageId)));
    }
  }

  Future<void> _markPushed({
    required String noteId,
    required String? etag,
  }) async {
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals(noteId))).getSingleOrNull();
    if (note == null) return;
    final now = nowMs();
    await (db.update(db.notes)..where((t) => t.id.equals(noteId))).write(
      NotesCompanion(
        remoteEtag: Value(etag),
        dirty: const Value(false),
        updatedAt: Value(now),
      ),
    );
    final page =
        await (db.select(db.oneNotePages)..where(
              (t) => t.account.equals(account) & t.noteId.equals(noteId),
            ))
            .getSingleOrNull();
    if (page != null) {
      await (db.update(
        db.oneNotePages,
      )..where((t) => t.id.equals(page.id))).write(
        OneNotePagesCompanion(
          etag: Value(etag),
          baseTitle: Value(note.title),
          baseBody: Value(note.body ?? ''),
          lastSyncedUtc: Value(now),
        ),
      );
    }
  }

  Future<String?> _currentEtag(String noteId) async {
    final note = await (db.select(
      db.notes,
    )..where((t) => t.id.equals(noteId))).getSingleOrNull();
    return note?.remoteEtag;
  }

  static String? _extractEtag(String response) {
    try {
      final decoded = jsonDecode(response);
      if (decoded is Map<String, dynamic>) {
        final etag = decoded['@odata.etag'] ?? decoded['etag'];
        if (etag is String && etag.isNotEmpty) return etag;
      }
    } catch (_) {}
    return null;
  }
}

class _RemotePage {
  const _RemotePage({
    required this.title,
    required this.body,
    required this.etag,
    required this.html,
  });

  final String title;
  final String body;
  final String? etag;
  final String html;
}
