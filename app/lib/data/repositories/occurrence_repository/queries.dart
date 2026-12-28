part of '../occurrence_repository.dart';

// Rebuild, invalidation and watch/query methods over `occurrence_cache`.
mixin _CacheQueryOps
    on _OccurrenceRepositoryBase, _EventCacheOps, _TaskCacheOps {
  Expression<bool> _taskOccurrenceStateSuppressed($OccurrenceCacheTable c) {
    // Suppress task projections that have local per-occurrence completion state.
    // Joins through tasks to resolve series_id (recurrenceKey may differ only in
    // representation; occurrenceDate matches cache day_key).
    return const CustomExpression<bool>(
      "(occurrence_cache.source_type = 'event' OR NOT EXISTS ("
      'SELECT 1 FROM task_occurrence_states tos '
      'JOIN tasks t ON COALESCE(t.series_id, t.id) = tos.series_id '
      'WHERE t.id = occurrence_cache.event_id '
      'AND tos.occurrence_date = occurrence_cache.day_key))',
    );
  }

  /// Computes materialized occurrence rows for [windowStartUtc, windowEndUtc]
  /// from source tables without mutating occurrence_cache. Used by alarm
  /// planning so alarms never depend on which calendar range the user viewed.
  Future<List<OccurrenceCacheCompanion>> computeWindowRows({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) async {
    final fromMs = windowStartUtc.toUtc().millisecondsSinceEpoch;
    final toMs = windowEndUtc.toUtc().millisecondsSinceEpoch;
    final startKey = dateKey(windowStartUtc);
    final endKey = dateKey(windowEndUtc);

    // Load calendars once. Events in disabled calendars contribute no
    // occurrences; unknown calendar ids stay visible (fail open for
    // local/legacy rows whose calendar row is missing).
    final calendars = await _db.select(_db.calendars).get();
    final knownCalendarIds = <String>{for (final c in calendars) c.id};
    final enabledCalendarIds = <String>{
      for (final c in calendars)
        if (c.enabled) c.id,
    };
    bool calendarVisible(String calendarId) =>
        !knownCalendarIds.contains(calendarId) ||
        enabledCalendarIds.contains(calendarId);

    // Recurring masters and their exceptions always need expansion.
    final recurringEvents =
        (await (_db.select(_db.events)..where(
                  (e) =>
                      e.deletedAt.isNull() &
                      (e.recurringMasterId.isNotNull() |
                          (e.rrule.isNotNull() & e.rrule.isNotValue(''))),
                ))
                .get())
            .where((e) => calendarVisible(e.calendarId))
            .toList();
    // Only load single events that can overlap the range.
    final singleEvents =
        (await (_db.select(_db.events)..where(
                  (e) =>
                      e.deletedAt.isNull() &
                      e.recurringMasterId.isNull() &
                      (e.rrule.isNull() | e.rrule.equals('')) &
                      (((e.startUtc.isNotNull() &
                                  e.startUtc.isSmallerOrEqualValue(toMs)) &
                              ((e.endUtc.isNotNull() &
                                      e.endUtc.isBiggerOrEqualValue(fromMs)) |
                                  (e.endUtc.isNull() &
                                      e.startUtc.isBiggerOrEqualValue(
                                        fromMs,
                                      )))) |
                          ((e.startDate.isNotNull() &
                                  e.startDate.isSmallerOrEqualValue(endKey)) &
                              ((e.endDate.isNotNull() &
                                      e.endDate.isBiggerOrEqualValue(
                                        startKey,
                                      )) |
                                  (e.endDate.isNull() &
                                      e.startDate.isBiggerOrEqualValue(
                                        startKey,
                                      ))))),
                ))
                .get())
            .where((e) => calendarVisible(e.calendarId))
            .toList();

    final masters = <Event>[];
    final singles = <Event>[];
    final exceptionsByMaster = <String, List<Event>>{};
    for (final e in [...recurringEvents, ...singleEvents]) {
      if (e.recurringMasterId != null) {
        exceptionsByMaster.putIfAbsent(e.recurringMasterId!, () => []).add(e);
      } else if (e.rrule != null && e.rrule!.isNotEmpty) {
        masters.add(e);
      } else {
        singles.add(e);
      }
    }

    // Tasks: load all open tasks so overdue recurring series still project.
    final tasks =
        await (_db.select(_db.tasks)..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.completedAt.isNull() &
                  t.id.isNotInQuery(_pendingDeletes()),
            ))
            .get();

    final calColors = <String, String?>{};
    final calSources = <String, _SourceInfo>{};
    for (final c in calendars) {
      calColors[c.id] = c.color;
      calSources[c.id] = _SourceInfo(
        name: c.name,
        account: accountForSource(
          googleAccount: c.googleAccount,
          microsoftAccount: c.microsoftAccount,
        ),
        isLocal: c.source != 'google' && c.source != 'microsoft',
      );
    }
    final listColors = <String, String?>{};
    final listSources = <String, _SourceInfo>{};
    for (final l in await _db.select(_db.taskLists).get()) {
      listColors[l.id] = l.color;
      listSources[l.id] = _SourceInfo(
        name: l.name,
        account: accountForSource(
          googleAccount: l.googleAccount,
          microsoftAccount: l.microsoftAccount,
        ),
      );
    }

    final rows = <OccurrenceCacheCompanion>[];
    for (final m in masters) {
      _collectMaster(
        rows,
        m,
        exceptionsByMaster[m.id] ?? const [],
        windowStartUtc,
        windowEndUtc,
        calColors,
        calSources,
      );
    }
    for (final s in singles) {
      _collectSingle(
        rows,
        s,
        windowStartUtc,
        windowEndUtc,
        calColors,
        calSources,
      );
    }
    final siblings = <String>{};
    final allTasks = await _db.select(_db.tasks).get();
    for (final t in allTasks) {
      if (t.seriesId != null &&
          t.recurrenceKey != null &&
          t.completedAt != null) {
        siblings.add('${t.seriesId}|${t.recurrenceKey}');
      }
    }
    for (final t in tasks) {
      _collectTask(
        rows,
        t,
        windowStartUtc,
        windowEndUtc,
        listColors,
        listSources,
        siblings,
      );
    }

    // Dedupe rows before insert.
    final seen = <String>{};
    final deduped = <OccurrenceCacheCompanion>[];
    for (final r in rows) {
      final key =
          '${r.eventId.value}|${r.startUtc.value}|${r.endUtc.value}|${r.dayKey.value}|${r.sourceType.value}';
      if (seen.add(key)) deduped.add(r);
    }
    return deduped;
  }

  /// Rebuilds cache rows overlapping [windowStartUtc, windowEndUtc].
  /// Returns the number of rows inserted.
  Future<int> rebuildWindow({
    required DateTime windowStartUtc,
    required DateTime windowEndUtc,
  }) async {
    final deduped = await computeWindowRows(
      windowStartUtc: windowStartUtc,
      windowEndUtc: windowEndUtc,
    );
    final fromMs = windowStartUtc.toUtc().millisecondsSinceEpoch;
    final toMs = windowEndUtc.toUtc().millisecondsSinceEpoch;
    final startKeyPad = dateKey(
      windowStartUtc.toUtc().subtract(const Duration(days: 1)),
    );
    final endKeyPad = dateKey(
      windowEndUtc.toUtc().add(const Duration(days: 1)),
    );
    await _db.transaction(() async {
      await (_db.delete(_db.occurrenceCache)..where(
            (c) =>
                ((c.startUtc.isSmallerOrEqualValue(toMs) &
                    c.endUtc.isBiggerOrEqualValue(fromMs)) |
                (c.dayKey.isBiggerOrEqualValue(startKeyPad) &
                    c.dayKey.isSmallerOrEqualValue(endKeyPad))),
          ))
          .go();
      if (deduped.isNotEmpty) {
        await _db.batch(
          (batch) => batch.insertAll(_db.occurrenceCache, deduped),
        );
      }
    });
    return deduped.length;
  }

  /// Deletes all cached rows for a master and its exceptions.
  Future<void> invalidateEvent(String eventId) async {
    final ids =
        await (_db.select(_db.events)..where(
              (e) => e.id.equals(eventId) | e.recurringMasterId.equals(eventId),
            ))
            .map((e) => e.id)
            .get();
    await (_db.delete(
      _db.occurrenceCache,
    )..where((c) => c.eventId.isIn(ids))).go();
  }

  Stream<List<OccurrenceCacheData>> watchWindow(
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    return (_db.select(_db.occurrenceCache)
          ..where(
            (c) =>
                c.startUtc.isSmallerOrEqualValue(
                  toUtc.toUtc().millisecondsSinceEpoch,
                ) &
                c.endUtc.isBiggerOrEqualValue(
                  fromUtc.toUtc().millisecondsSinceEpoch,
                ) &
                c.eventId.isNotInQuery(_pendingDeletes()) &
                _taskOccurrenceStateSuppressed(c),
          )
          ..orderBy([(c) => OrderingTerm.asc(c.startUtc)]))
        .watch();
  }

  Stream<List<OccurrenceCacheData>> watchDay(String dayKey) {
    return (_db.select(_db.occurrenceCache)
          ..where(
            (c) =>
                c.dayKey.equals(dayKey) &
                c.eventId.isNotInQuery(_pendingDeletes()) &
                _taskOccurrenceStateSuppressed(c),
          )
          ..orderBy([(c) => OrderingTerm.asc(c.startUtc)]))
        .watch();
  }

  Future<List<OccurrenceCacheData>> occurrencesForDay(String dayKey) {
    return (_db.select(_db.occurrenceCache)
          ..where(
            (c) =>
                c.dayKey.equals(dayKey) &
                c.eventId.isNotInQuery(_pendingDeletes()) &
                _taskOccurrenceStateSuppressed(c),
          )
          ..orderBy([(c) => OrderingTerm.asc(c.startUtc)]))
        .get();
  }
}
