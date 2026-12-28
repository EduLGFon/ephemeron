part of '../../sync_engine.dart';

extension on SyncEngine {
  Future<({int calendars, int events, int full, int incremental, int skipped})>
  _pullCalendars(GoogleApiClient client) async {
    await _cleanupLegacyCalendarTokens();
    final calendars =
        await (_db.select(_db.calendars)..where(
              (c) =>
                  c.source.equals('google') &
                  c.enabled.equals(true) &
                  c.deletedAt.isNull(),
            ))
            .get();
    var events = 0;
    var full = 0;
    var incremental = 0;
    var skipped = 0;
    for (final cal in calendars) {
      if (!await _pullableCalendar(cal)) {
        skipped++;
        continue;
      }
      if (await _isCalendarGoneCooldownActive(cal.id)) {
        // Respect the cooldown but do not stamp a fresh error: the previous
        // failed resync already recorded one, and a recovered calendar should
        // not look like it just failed on every sync.
        debugPrint(
          '[sync] calendar pull skipped status=410 kind=not_found cooldown=true',
        );
        skipped++;
        continue;
      }
      if (_verboseSyncLog) {
        debugPrint(
          '[sync] pulling calendar id=${cal.id} enabled=${cal.enabled}',
        );
      }
      final token = await _syncValue('cal:v2:${cal.id}:token');
      final remoteId = cal.remoteId;
      if (remoteId == null) {
        if (_verboseSyncLog) {
          debugPrint('[sync] skip calendar with null remoteId');
        }
        skipped++;
        continue;
      }
      try {
        if (token == null) {
          events += await _fullCalendarResync(cal, client, keepDirty: true);
          full++;
        } else {
          final page = await client.eventsList(remoteId, syncToken: token);
          if (_verboseSyncLog) {
            debugPrint(
              '[sync] incremental pull got ${page.items.length} items (has remoteId=${cal.remoteId != null})',
            );
          }
          events += await _mergeEvents(cal, page.items);
          incremental++;
          if (page.nextSyncToken != null) {
            await _setSyncValue('cal:v2:${cal.id}:token', page.nextSyncToken!);
            // Best-effort cleanup of legacy token key.
            await (_db.delete(
              _db.syncState,
            )..where((s) => s.key.equals('cal:${cal.id}:token'))).go();
          }
          await _clearCalendarGoneAt(cal.id);
        }
        await _setSyncMeta('cal:${cal.id}', error: null);
        // 404 stays enabled (fail-open) to avoid hiding shared calendars; transient
        // non-auth per-calendar failures are recorded in syncState meta and retried
        // next run instead of aborting the whole account.
      } on GoogleApiException catch (e) {
        debugPrint('[sync] calendar pull failed${_syncErrorLogSuffix(e)}');
        if (e.isGone) {
          final inCooldown = await _isCalendarGoneCooldownActive(cal.id);
          if (!inCooldown) {
            // Drop the stale token before retrying: if the resync itself fails,
            // a surviving token would repeat 410 forever. A successful resync
            // writes a fresh token.
            await (_db.delete(
              _db.syncState,
            )..where((s) => s.key.equals('cal:v2:${cal.id}:token'))).go();
            await _setSyncValue(_calendarGoneAtKey(cal.id), _now().toString());
            // Full resync from inside a catch must not escape this calendar and
            // abort the remaining pull.
            try {
              events += await _fullCalendarResync(cal, client, keepDirty: true);
              full++;
              await _setSyncMeta('cal:${cal.id}', error: null);
              // The fresh token replaces the stale one; end the cooldown so
              // the next sync pulls instead of reporting "Google 410" again.
              await _clearCalendarGoneAt(cal.id);
            } on Exception catch (retryError) {
              debugPrint(
                '[sync] calendar resync failed${_syncErrorLogSuffix(retryError)}',
              );
              _recordFailure(retryError);
              await _clearReaderClaim(remoteId);
              await _clearCalendarGoneAt(cal.id);
              await _setSyncMeta('cal:${cal.id}', error: 'sync failed');
            }
          } else {
            await _clearReaderClaim(remoteId);
            await _setSyncMeta('cal:${cal.id}', error: 'Google 410');
          }
        } else if (e.isAuthFailure) {
          _recordFailure(e);
          await _clearReaderClaim(remoteId);
          await _setSyncMeta('cal:${cal.id}', error: 'Google auth');
        } else if (e.isRateLimited) {
          _recordFailure(e);
          await _clearReaderClaim(remoteId);
          await _setSyncMeta('cal:${cal.id}', error: 'rate limited');
        } else if (e.isForbidden) {
          // Permanently inaccessible calendar (for example freeBusyReader or
          // a shared calendar this account cannot read). Record and skip; do
          // not demand reconnect for the whole account.
          await _clearReaderClaim(remoteId);
          await _setSyncMeta('cal:${cal.id}', error: 'forbidden');
        } else if (e.status == 404) {
          await _clearReaderClaim(remoteId);
          await _setSyncMeta('cal:${cal.id}', error: 'Google 404');
        } else {
          _recordFailure(e);
          await _clearReaderClaim(remoteId);
          await _setSyncMeta('cal:${cal.id}', error: googleApiErrorLabel(e));
        }
      } on Exception catch (e) {
        debugPrint('[sync] calendar pull failed${_syncErrorLogSuffix(e)}');
        _recordFailure(e);
        await _clearReaderClaim(remoteId);
        await _setSyncMeta('cal:${cal.id}', error: 'sync failed');
      }
    }
    return (
      calendars: calendars.length,
      events: events,
      full: full,
      incremental: incremental,
      skipped: skipped,
    );
  }

  Future<int> _fullCalendarResync(
    Calendar cal,
    GoogleApiClient client, {
    required bool keepDirty,
  }) async {
    final page = await client.eventsList(cal.remoteId ?? cal.id);
    if (_verboseSyncLog) {
      debugPrint(
        '[sync] full resync got ${page.items.length} items (has remoteId=${cal.remoteId != null})',
      );
    }
    return _db.transaction(() async {
      // Drop synced rows in the window; keep dirty local rows.
      final local =
          await (_db.select(_db.events)..where(
                (e) => e.calendarId.equals(cal.id) & e.deletedAt.isNull(),
              ))
              .get();
      final removedIds = [
        for (final e in local)
          if (e.remoteId != null && !(keepDirty && e.dirty)) e.id,
      ];
      // event_attendees.event_id and event_attachments.event_id both
      // reference events.id without ON DELETE CASCADE, and foreign keys are
      // enforced. Deleting a parent that still has either kind of dependent
      // aborts the whole resync transaction, so clear them first, inside the
      // same transaction as the parent delete.
      await _deleteEventChildrenForEvents(removedIds);
      for (final id in removedIds) {
        // Keep occurrence rows until the single post-pull rebuild replaces
        // the window atomically; deleting per calendar makes events flicker
        // out mid-sync.
        await (_db.delete(_db.events)..where((x) => x.id.equals(id))).go();
      }
      final n = await _mergeEvents(cal, page.items);
      if (_verboseSyncLog) {
        debugPrint('[sync] full resync merged $n events');
      }
      if (page.nextSyncToken != null) {
        await _setSyncValue('cal:v2:${cal.id}:token', page.nextSyncToken!);
      }
      // Best-effort cleanup of legacy token key.
      await (_db.delete(
        _db.syncState,
      )..where((s) => s.key.equals('cal:${cal.id}:token'))).go();
      return n;
    });
  }

  /// Deletes attendee and attachment rows for events about to be hard-deleted.
  ///
  /// Both tables hold a foreign key to events.id, so the dependents must go
  /// before their parent. Chunked to stay below SQLite's host-parameter limit;
  /// an empty list is a no-op.
  Future<void> _deleteEventChildrenForEvents(List<String> eventIds) async {
    const chunkSize = 500;
    for (var i = 0; i < eventIds.length; i += chunkSize) {
      final end = min(i + chunkSize, eventIds.length);
      final chunk = eventIds.sublist(i, end);
      await (_db.delete(
        _db.eventAttendees,
      )..where((a) => a.eventId.isIn(chunk))).go();
      await (_db.delete(
        _db.eventAttachments,
      )..where((a) => a.eventId.isIn(chunk))).go();
    }
  }
}
