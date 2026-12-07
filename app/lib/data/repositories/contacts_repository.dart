// Local read-only contact cache. Rows are imported from providers and never
// written back. PII (names, emails, phones) must not be logged.
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/ids/ids.dart';
import '../../core/search/sanitize.dart';
import '../../core/time/time.dart';
import '../drift/app_database.dart';

/// Input for a provider contact row. Only [remoteId] is required; all PII
/// fields are optional and may be absent depending on provider/scope.
class ContactUpsert {
  const ContactUpsert({
    required this.remoteId,
    this.email,
    this.name,
    this.photoUrl,
    this.phones = const <String>[],
    this.company,
    this.updatedAt,
  });

  final String remoteId;
  final String? email;
  final String? name;
  final String? photoUrl;
  final List<String> phones;
  final String? company;
  final int? updatedAt;
}

class ContactsRepository {
  ContactsRepository(this._db);

  final AppDatabase _db;

  /// Upserts one contact by (account, source, remoteId). Preserves the local
  /// row id when a match exists; clears [deletedAt] when the contact reappears.
  Future<void> upsert(
    String account,
    String source,
    ContactUpsert input,
  ) async {
    final existing = await _find(account, source, input.remoteId);
    final phonesJson = input.phones.isEmpty ? null : jsonEncode(input.phones);
    if (existing == null) {
      await _db
          .into(_db.contacts)
          .insert(
            ContactsCompanion.insert(
              id: newId(),
              account: account,
              source: source,
              remoteId: input.remoteId,
              email: Value(_norm(input.email)),
              name: Value(_norm(input.name)),
              photoUrl: Value(_norm(input.photoUrl)),
              phonesJson: Value(phonesJson),
              company: Value(_norm(input.company)),
              updatedAt: Value(input.updatedAt ?? nowMs()),
              deletedAt: const Value(null),
            ),
          );
      return;
    }
    await (_db.update(
      _db.contacts,
    )..where((c) => c.id.equals(existing.id))).write(
      ContactsCompanion(
        email: Value(_norm(input.email)),
        name: Value(_norm(input.name)),
        photoUrl: Value(_norm(input.photoUrl)),
        phonesJson: Value(phonesJson),
        company: Value(_norm(input.company)),
        updatedAt: Value(input.updatedAt ?? nowMs()),
        deletedAt: const Value(null),
      ),
    );
  }

  /// Upserts [inputs] in order. Each item is an independent upsert.
  Future<void> upsertAll(
    String account,
    String source,
    List<ContactUpsert> inputs,
  ) async {
    for (final input in inputs) {
      final remoteId = input.remoteId.trim();
      if (remoteId.isEmpty) continue;
      await upsert(
        account,
        source,
        ContactUpsert(
          remoteId: remoteId,
          email: input.email,
          name: input.name,
          photoUrl: input.photoUrl,
          phones: input.phones,
          company: input.company,
          updatedAt: input.updatedAt,
        ),
      );
    }
  }

  /// Soft-deletes live rows for [account]/[source] whose remoteId was not seen
  /// in the latest remote listing. Returns the number of rows marked deleted.
  Future<int> softDeleteMissing({
    required String account,
    required String source,
    required Set<String> seenRemoteIds,
  }) async {
    final live =
        await (_db.select(_db.contacts)..where(
              (c) =>
                  c.account.equals(account) &
                  c.source.equals(source) &
                  c.deletedAt.isNull(),
            ))
            .get();
    final missing = live
        .where((c) => !seenRemoteIds.contains(c.remoteId))
        .map((c) => c.id)
        .toList();
    if (missing.isEmpty) return 0;
    await (_db.update(_db.contacts)..where((c) => c.id.isIn(missing))).write(
      ContactsCompanion(deletedAt: Value(nowMs()), updatedAt: Value(nowMs())),
    );
    return missing.length;
  }

  /// Lists live contacts, optionally filtered by source/account.
  Future<List<Contact>> listAll({String? source, String? account}) {
    final q = _db.select(_db.contacts)
      ..where((c) {
        Expression<bool> expr = c.deletedAt.isNull();
        if (source != null) expr = expr & c.source.equals(source);
        if (account != null) expr = expr & c.account.equals(account);
        return expr;
      })
      ..orderBy([
        (c) => OrderingTerm.asc(c.name),
        (c) => OrderingTerm.asc(c.email),
      ]);
    return q.get();
  }

  /// Watches live contacts, optionally filtered by source/account.
  Stream<List<Contact>> watchAll({String? source, String? account}) {
    final q = _db.select(_db.contacts)
      ..where((c) {
        Expression<bool> expr = c.deletedAt.isNull();
        if (source != null) expr = expr & c.source.equals(source);
        if (account != null) expr = expr & c.account.equals(account);
        return expr;
      })
      ..orderBy([
        (c) => OrderingTerm.asc(c.name),
        (c) => OrderingTerm.asc(c.email),
      ]);
    return q.watch();
  }

  /// Case-insensitive substring search over name/email/company. Empty query
  /// returns no rows.
  Future<List<Contact>> search(String query, {int limit = 20}) async {
    final q = query.trim();
    if (q.isEmpty) return const <Contact>[];
    final stripped = sanitizeSearch(q);
    if (stripped.isEmpty) return const <Contact>[];
    final like = '%$stripped%';
    return (_db.select(_db.contacts)
          ..where(
            (c) =>
                c.deletedAt.isNull() &
                (c.name.like(like) | c.email.like(like) | c.company.like(like)),
          )
          ..orderBy([
            (c) => OrderingTerm.asc(c.name),
            (c) => OrderingTerm.asc(c.email),
          ])
          ..limit(limit))
        .get();
  }

  Future<Contact?> _find(String account, String source, String remoteId) {
    return (_db.select(_db.contacts)
          ..where(
            (c) =>
                c.account.equals(account) &
                c.source.equals(source) &
                c.remoteId.equals(remoteId),
          )
          ..limit(1))
        .getSingleOrNull();
  }

  static String? _norm(String? v) {
    final t = v?.trim();
    if (t == null || t.isEmpty) return null;
    return t;
  }
}
