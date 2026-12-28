part of '../../sync_engine.dart';

extension on SyncEngine {
  Future<void> _applyEventOp(GoogleApiClient client, OutboxData op) async {
    final e = await (_db.select(
      _db.events,
    )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
    // Deleted locally and purged: nothing to push.
    if (e == null) return;
    final calId = await _remoteCalendarId(e.calendarId) ?? e.calendarId;
    // Single-occurrence exceptions are separate Google instances; they
    // need their own delete/patch instead of touching the series master.
    if (e.recurringMasterId != null) {
      await _applyExceptionOp(client, e, calId);
      return;
    }
    // Live row state beats a stale queued op: a queued delete followed by
    // restore must NOT delete the restored remote event.
    if (e.deletedAt != null) {
      if (e.remoteId != null) {
        await client.eventDelete(calId, e.remoteId!);
      }
      return;
    }
    if (op.op == 'move' && e.remoteId != null) {
      final p = _opPayload(op);
      final fromRemote =
          p['fromRemoteCalendarId'] as String? ??
          (p['fromCalendarId'] == null
              ? null
              : await _remoteCalendarId(p['fromCalendarId'] as String));
      final destinationRemote = await _remoteCalendarId(e.calendarId);
      if (fromRemote != null &&
          destinationRemote != null &&
          fromRemote != destinationRemote) {
        final moved = await client.eventMove(
          fromRemote,
          e.remoteId!,
          destinationRemote,
        );
        await _saveEventPushState(
          e,
          remoteId: Value(moved['id'] as String? ?? e.remoteId),
          remoteEtag: Value(moved['etag'] as String?),
        );
        return;
      }
    }
    if (e.remoteId == null) {
      await _insertRemoteEvent(client, e, calId);
    } else {
      final body = await _eventBody(e);
      try {
        final updated = await client.eventPatch(
          calId,
          e.remoteId!,
          body,
          etag: e.remoteEtag,
        );
        await _saveEventPushState(
          e,
          remoteEtag: Value(updated['etag'] as String?),
        );
      } on GoogleApiException catch (err) {
        if (!err.isConflict) rethrow;
        if (client is GoogleItemReader) {
          // Fetch ONLY this remote event's etag. Fetching a time-window page
          // missed events outside ±30/+90d and inserted duplicate copies.
          try {
            final remote = await (client as GoogleItemReader).eventGet(
              calId,
              e.remoteId!,
            );
            final updated = await client.eventPatch(
              calId,
              e.remoteId!,
              body,
              etag: remote['etag'] as String?,
            );
            await _saveEventPushState(
              e,
              remoteEtag: Value(updated['etag'] as String?),
            );
          } on GoogleApiException catch (getErr) {
            // Only insert a fresh copy when the remote event is genuinely gone.
            if (getErr.status != 404 && getErr.status != 410) rethrow;
            await _insertRemoteEvent(client, e, calId);
          }
          return;
        }
        final page = await client.eventsList(
          calId,
          timeMin: _iso(_now() - 30 * msPerDay),
          timeMax: _iso(_now() + 90 * msPerDay),
        );
        final remote = page.items
            .where((m) => m['id'] == e.remoteId)
            .firstOrNull;
        if (remote == null) {
          await _insertRemoteEvent(client, e, calId);
        } else {
          final updated = await client.eventPatch(
            calId,
            e.remoteId!,
            body,
            etag: remote['etag'] as String?,
          );
          await _saveEventPushState(
            e,
            remoteEtag: Value(updated['etag'] as String?),
          );
        }
      }
    }
  }

  /// Serializes an event with its attendees for Google patches/inserts.
  ///
  /// Event attachments are read-only in the Google API: they are pulled from
  /// the remote but must never be echoed back in an insert/patch payload.
  Future<Map<String, dynamic>> _eventBody(Event e) async {
    final body = eventToGoogle(e);
    final atts = await (_db.select(
      _db.eventAttendees,
    )..where((a) => a.eventId.equals(e.id))).get();
    if (atts.isNotEmpty) {
      body['attendees'] = atts.map((a) => {'email': a.email}).toList();
    }
    return body;
  }

  /// Persists push state without clearing [dirty] when a newer local edit
  /// landed while the network request was in flight.
  Future<void> _saveEventPushState(
    Event baseEvent, {
    Value<String?> remoteId = const Value.absent(),
    required Value<String?> remoteEtag,
  }) async {
    final current = await (_db.select(
      _db.events,
    )..where((t) => t.id.equals(baseEvent.id))).getSingleOrNull();
    await (_db.update(
      _db.events,
    )..where((t) => t.id.equals(baseEvent.id))).write(
      EventsCompanion(
        remoteId: remoteId,
        remoteEtag: remoteEtag,
        dirty: Value(current?.updatedAt != baseEvent.updatedAt),
      ),
    );
  }

  /// Inserts [e] and persists the returned remote id/etag. Shared by normal
  /// creates and by exception pushes that must materialize a local master.
  Future<String?> _insertRemoteEvent(
    GoogleApiClient client,
    Event e,
    String calId,
  ) async {
    final body = await _eventBody(e);
    final created = await client.eventInsert(calId, body);
    final remoteId = created['id'] as String?;
    await _saveEventPushState(
      e,
      remoteId: Value(remoteId),
      remoteEtag: Value(created['etag'] as String?),
    );
    return remoteId;
  }
}
