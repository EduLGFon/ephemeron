import '../../../../core/ids/ids.dart';
import '../../../../core/time/time.dart';

import 'package:drift/drift.dart';

import '../../../../data/drift/app_database.dart';
import '../microsoft_graph_client.dart';
import 'models.dart';

/// Module for OneNote notebook discovery and selection (wave W1a).
class OneNoteNotebooksModule {
  OneNoteNotebooksModule(this.db, this.client, this.account);

  final AppDatabase db;
  final MicrosoftGraphRequestClient client;
  final String account;

  Future<List<OneNoteNotebookModel>> discover() async {
    final resp = await client.requestJson('GET', '/me/onenote/notebooks');
    final remote = _list(resp);
    for (final n in remote) {
      await _upsert(n);
    }
    // Enforce exactly one default per account.
    final all = await _loadAccount();
    final defaults = all.where((r) => r.isDefault).toList();
    if (defaults.length > 1) {
      defaults.sort(_stableCompare);
      final keepId = defaults.first.id;
      for (final d in defaults) {
        if (d.id == keepId) continue;
        await (db.update(db.oneNoteNotebooks)..where((t) => t.id.equals(d.id)))
            .write(const OneNoteNotebooksCompanion(isDefault: Value(false)));
      }
    }
    final reloaded = await _loadAccount();
    if (reloaded.isNotEmpty && !reloaded.any((r) => r.isDefault)) {
      final sorted = [...reloaded]..sort(_stableCompare);
      await _markDefault(sorted.first.id, selectedToo: false);
    }
    return (await _loadAccount()).map(_toModel).toList();
  }

  /// Select or unselect a notebook.
  ///
  /// Multiple notebooks may be selected at once (isSelected is independent per
  /// row); this method never clears another notebook's isSelected flag. The
  /// "exactly one default" invariant is preserved: selecting marks this
  /// notebook as the sole default; unselecting moves the default to another
  /// notebook when this one held it.
  Future<void> select(String notebookId, {bool selected = true}) async {
    final row = await _find(notebookId);
    if (row == null) return;
    if (selected) {
      // This becomes the single default + selected.
      await (db.update(db.oneNoteNotebooks)
            ..where((t) => t.account.equals(account)))
          .write(const OneNoteNotebooksCompanion(isDefault: Value(false)));
      await (db.update(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals(row.id))).write(
        const OneNoteNotebooksCompanion(
          isSelected: Value(true),
          isDefault: Value(true),
        ),
      );
    } else {
      await (db.update(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals(row.id))).write(
        const OneNoteNotebooksCompanion(
          isSelected: Value(false),
          isDefault: Value(false),
        ),
      );
      // Keep exactly one default if possible, preferring a still-selected
      // notebook so the default tracks the remaining selection.
      final all = await _loadAccount();
      if (!all.any((r) => r.isDefault) && all.isNotEmpty) {
        final selected = all.where((r) => r.isSelected).toList();
        final pool = selected.isNotEmpty ? selected : all;
        final sorted = [...pool]..sort(_stableCompare);
        await _markDefault(sorted.first.id, selectedToo: false);
      }
    }
  }

  Future<List<OneNoteNotebookModel>> selected() async {
    var rows = await _loadAccount();
    if (rows.isEmpty) {
      await discover();
      rows = await _loadAccount();
    }
    var picked = rows.where((r) => r.isSelected).toList()..sort(_stableCompare);
    if (picked.isNotEmpty) return picked.map(_toModel).toList();
    picked = rows.where((r) => r.isDefault).toList()..sort(_stableCompare);
    if (picked.isNotEmpty) return picked.map(_toModel).toList();
    if (rows.isEmpty) {
      // Bootstrap "Ephemeron" when zero notebooks exist.
      final created = await client.requestJson(
        'POST',
        '/me/onenote/notebooks',
        body: const {'displayName': 'Ephemeron'},
      );
      final row = await _upsert(created);
      await _markDefault(row.id, selectedToo: true);
      final reloaded = await _loadAccount();
      final model = reloaded.firstWhere(
        (r) => r.id == row.id,
        orElse: () => row,
      );
      return [_toModel(model)];
    }
    // Fallback: mark first as default/selected.
    final sorted = [...rows]..sort(_stableCompare);
    await _markDefault(sorted.first.id, selectedToo: true);
    return (await _loadAccount())
        .where((r) => r.id == sorted.first.id)
        .map(_toModel)
        .toList();
  }

  // --- helpers ---

  Future<OneNoteNotebook> _upsert(Map<String, dynamic> n) async {
    final remoteId = n['id'] as String;
    final displayName = (n['displayName'] as String?) ?? '';
    final createdUtc = _parseUtc(n['createdUtc'] ?? n['createdDateTime']);
    final modifiedUtc = _parseUtc(
      n['modifiedUtc'] ?? n['lastModifiedDateTime'] ?? n['modifiedDateTime'],
    );
    final etag = n['@odata.etag'] as String? ?? n['etag'] as String?;
    final now = nowMs();
    final existingRows =
        await (db.select(db.oneNoteNotebooks)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(remoteId),
            ))
            .get();
    existingRows.sort((a, b) => a.id.compareTo(b.id));
    final existing = existingRows.isEmpty ? null : existingRows.first;
    if (existing != null) {
      await (db.update(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals(existing.id))).write(
        OneNoteNotebooksCompanion(
          displayName: Value(
            displayName.isEmpty ? existing.displayName : displayName,
          ),
          createdUtc: Value(createdUtc ?? existing.createdUtc),
          modifiedUtc: Value(modifiedUtc ?? existing.modifiedUtc),
          etag: Value(etag ?? existing.etag),
          lastSyncedUtc: Value(now),
        ),
      );
      return await (db.select(
        db.oneNoteNotebooks,
      )..where((t) => t.id.equals(existing.id))).getSingle();
    }
    final id = newId();
    await db
        .into(db.oneNoteNotebooks)
        .insert(
          OneNoteNotebooksCompanion.insert(
            id: id,
            account: account,
            remoteId: remoteId,
            displayName: Value(displayName),
            isSelected: const Value(false),
            isDefault: const Value(false),
            createdUtc: Value(createdUtc),
            modifiedUtc: Value(modifiedUtc),
            etag: Value(etag),
            lastSyncedUtc: Value(now),
          ),
        );
    return await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.id.equals(id))).getSingle();
  }

  Future<OneNoteNotebook?> _find(String idOrRemote) async {
    final byIdRows = await (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.id.equals(idOrRemote))).get();
    byIdRows.sort((a, b) => a.id.compareTo(b.id));
    final byId = byIdRows.isEmpty ? null : byIdRows.first;
    if (byId != null && byId.account == account) return byId;
    final byRemoteRows =
        await (db.select(db.oneNoteNotebooks)..where(
              (t) => t.account.equals(account) & t.remoteId.equals(idOrRemote),
            ))
            .get();
    byRemoteRows.sort((a, b) => a.id.compareTo(b.id));
    return byRemoteRows.isEmpty ? null : byRemoteRows.first;
  }

  Future<List<OneNoteNotebook>> _loadAccount() async {
    return (db.select(
      db.oneNoteNotebooks,
    )..where((t) => t.account.equals(account))).get();
  }

  Future<void> _markDefault(String id, {required bool selectedToo}) async {
    await (db.update(db.oneNoteNotebooks)
          ..where((t) => t.account.equals(account)))
        .write(const OneNoteNotebooksCompanion(isDefault: Value(false)));
    final companion = selectedToo
        ? const OneNoteNotebooksCompanion(
            isSelected: Value(true),
            isDefault: Value(true),
          )
        : const OneNoteNotebooksCompanion(isDefault: Value(true));
    await (db.update(
      db.oneNoteNotebooks,
    )..where((t) => t.id.equals(id))).write(companion);
  }

  int _stableCompare(OneNoteNotebook a, OneNoteNotebook b) {
    final c = a.remoteId.compareTo(b.remoteId);
    if (c != 0) return c;
    return (a.createdUtc ?? 0).compareTo(b.createdUtc ?? 0);
  }

  OneNoteNotebookModel _toModel(OneNoteNotebook r) => OneNoteNotebookModel(
    id: r.id,
    account: r.account,
    remoteId: r.remoteId,
    displayName: r.displayName,
    isSelected: r.isSelected,
    isDefault: r.isDefault,
    createdUtc: r.createdUtc,
    modifiedUtc: r.modifiedUtc,
    etag: r.etag,
    lastSyncedUtc: r.lastSyncedUtc,
  );

  List<Map<String, dynamic>> _list(Map<String, dynamic> body) {
    final value = body['value'];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  int? _parseUtc(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is String) {
      try {
        return DateTime.parse(v).toUtc().millisecondsSinceEpoch;
      } catch (_) {
        return int.tryParse(v);
      }
    }
    return null;
  }
}
