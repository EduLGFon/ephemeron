// Durable cross-isolate sync lock backed by the `sync_locks` table.
//
// The in-memory `_running` guards in the sync engines and notifiers cannot see
// a WorkManager worker running in a separate isolate, so two runners can
// overlap on the same Drift database. A row in `sync_locks` is visible to every
// connection to that SQLite file and acts as a lease keyed by engine name
// (`google`, `microsoft`, `backend`).
//
// The lease is scheduling only: it never changes retries, backoff, auth handling,
// or user data. Expired leases are stealable so a killed owner cannot block the
// next run forever. Release is best-effort and never throws.
//
// PRIVACY: owner tokens are random scheduling handles. They are never logged.
import 'dart:math';


import '../../../data/drift/app_database.dart';

/// Lease handle bound to one [AppDatabase] connection.
class SyncLease {
  SyncLease(this._db);

  final AppDatabase _db;

  String? _token;
  String? _name;

  /// Attempts to acquire the named lease.
  ///
  /// Returns true when this caller now owns the lease. A held, unexpired lease
  /// owned by another caller makes this return false and the caller should skip
  /// its run. [ttl] controls how long the lease stays valid without renewal.
  Future<bool> tryAcquire(
    String name, {
    Duration ttl = const Duration(minutes: 30),
  }) async {
    // Reuse an already-held token for the same name so a repeated acquire by
    // the same instance stays idempotent and can re-steal its own expired row.
    final token = (_name == name && _token != null)
        ? _token!
        : '${DateTime.now().toUtc().microsecondsSinceEpoch}-'
              '${Random().nextInt(1 << 31)}';
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final expires = now + ttl.inMilliseconds;
    try {
      await _db.transaction(() async {
        await _db.customStatement(
          'INSERT INTO sync_locks (name, owner, expires_at_utc) VALUES (?, ?, ?) '
          'ON CONFLICT(name) DO UPDATE SET '
          'owner = excluded.owner, expires_at_utc = excluded.expires_at_utc '
          'WHERE sync_locks.expires_at_utc <= ? OR sync_locks.owner = excluded.owner',
          [name, token, expires, now],
        );
      });
      final row = await (_db.select(
        _db.syncLocks,
      )..where((t) => t.name.equals(name))).getSingleOrNull();
      if (row != null && row.owner == token) {
        _token = token;
        _name = name;
        return true;
      }
      return false;
    } catch (_) {
      // Fail closed: if the lease store is unavailable, do not start a run
      // that could overlap another isolate.
      return false;
    }
  }

  /// Releases the lease only when this instance still owns it.
  ///
  /// Best-effort: never throws. A lease that was stolen after expiry is left
  /// untouched.
  Future<void> release(String name) async {
    final token = _token;
    if (token == null || _name != name) return;
    _token = null;
    _name = null;
    try {
      await _db.customStatement(
        'DELETE FROM sync_locks WHERE name = ? AND owner = ?',
        [name, token],
      );
    } catch (_) {
      // Best-effort release; expiry covers a missed release.
    }
  }
}

final Expando<SyncLease> _syncLeaseHandle = Expando<SyncLease>(
  'ephemeron.syncLease',
);

/// Convenience extension so callers can use a database handle directly.
extension SyncLeaseDatabase on AppDatabase {
  SyncLease get syncLease => _syncLeaseHandle[this] ??= SyncLease(this);

  Future<bool> tryAcquire(
    String name, {
    Duration ttl = const Duration(minutes: 30),
  }) => syncLease.tryAcquire(name, ttl: ttl);

  Future<void> release(String name) => syncLease.release(name);
}

// Aliases for callers that prefer a different handle name.
typedef SyncLock = SyncLease;
typedef DbSyncLease = SyncLease;
typedef SyncLeaseManager = SyncLease;

/// Top-level helpers for callers that do not want to construct a handle.
Future<bool> tryAcquireSyncLease(
  AppDatabase db,
  String name, {
  Duration ttl = const Duration(minutes: 30),
}) => SyncLease(db).tryAcquire(name, ttl: ttl);

Future<void> releaseSyncLease(AppDatabase db, String name) =>
    SyncLease(db).release(name);
