// Shared outbox enqueue helper. Single source of truth for queuing
// mutations for sync.
import 'package:drift/drift.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';

Future<void> enqueueOutbox(
  AppDatabase db, {
  required String entity,
  required String entityId,
  required String op,
  String? payload,
}) {
  // Strictly monotonic createdAt preserves FIFO when several writes land in
  // the same millisecond (push sorts by createdAt ascending).
  return db.transaction(() async {
    final latest =
        await (db.select(db.outbox)
              ..orderBy([(o) => OrderingTerm.desc(o.createdAt)])
              ..limit(1))
            .getSingleOrNull();
    final now = nowMs();
    final createdAt = latest != null && latest.createdAt >= now
        ? latest.createdAt + 1
        : now;
    await db
        .into(db.outbox)
        .insert(
          OutboxCompanion.insert(
            id: newId(),
            entity: entity,
            entityId: entityId,
            op: op,
            payload: Value(payload),
            createdAt: createdAt,
          ),
        );
  });
}
