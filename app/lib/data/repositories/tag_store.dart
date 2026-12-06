import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';

/// Ensures a tag row exists for [name] (trimmed, lowercased) and returns its
/// id. Reuses an existing row when present; creates one otherwise.
Future<String> ensureTagRow(
  AppDatabase db,
  String name, {
  String? color,
}) async {
  final clean = name.trim().toLowerCase();
  final existing = await (db.select(
    db.tags,
  )..where((g) => g.name.equals(clean))).getSingleOrNull();
  if (existing != null) return existing.id;
  final id = newId();
  final now = nowMs();
  await db
      .into(db.tags)
      .insert(
        TagsCompanion.insert(
          id: id,
          name: clean,
          color: Value(color),
          createdAt: now,
          updatedAt: now,
        ),
      );
  return id;
}
