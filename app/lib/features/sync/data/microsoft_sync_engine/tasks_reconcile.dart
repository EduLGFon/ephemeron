part of '../microsoft_sync_engine.dart';

extension on MicrosoftSyncEngine {
  Future<({int count, Map<String, String> idsByRemote})> _syncTaskLists(
    List<MsTodoList> todoLists,
    int now,
  ) async {
    // Two-way sync: upload local creates/updates/deletes first so the
    // merge below sees freshly minted remote ids. Push failures are recorded
    // on the outbox rows; pull still runs so one bad op never blocks it.
    final requestClient = _client is MicrosoftGraphRequestClient
        ? _client as MicrosoftGraphRequestClient
        : null;
    if (requestClient != null) {
      final push = await MicrosoftTaskPushEngine.pushPending(
        _db,
        requestClient,
        account,
      );
      if (push.authFailure) _authFailure = true;
    }
    final listIdByRemote = <String, String>{};
    var listCount = 0;
    var listIndex = 0;
    for (final l in todoLists) {
      // D10: shared To Do lists are API-limited. Detect and skip them.
      if (l.isShared) {
        debugPrint(
          '[ms-sync] shared To Do list detected (API-limited, not synced): '
          '${l.id}',
        );
        continue;
      }
      final remoteId = l.id;
      if (remoteId.isEmpty) continue;
      listIndex++;
      final existing =
          await (_db.select(_db.taskLists)..where(
                (t) =>
                    t.microsoftAccount.equals(account) &
                    t.remoteId.equals(remoteId),
              ))
              .getSingleOrNull();
      if (existing == null) {
        final id = 'mstl_${account}_$remoteId';
        await _db
            .into(_db.taskLists)
            .insert(
              TaskListsCompanion.insert(
                id: id,
                remoteId: Value(remoteId),
                name: l.displayName.isEmpty ? remoteId : l.displayName,
                color: const Value(null),
                sortOrder: Value(listIndex - 1),
                microsoftAccount: Value(account),
                createdAt: now,
                updatedAt: now,
              ),
            );
        listIdByRemote[remoteId] = id;
        listCount++;
      } else if (!existing.dirty) {
        // A dirty list has a queued push: never clobber the pending rename.
        await (_db.update(
          _db.taskLists,
        )..where((t) => t.id.equals(existing.id))).write(
          TaskListsCompanion(
            name: Value(l.displayName.isEmpty ? existing.name : l.displayName),
            microsoftAccount: Value(account),
            dirty: const Value(false),
            // A remote list reappeared in a complete fetch, so revive a
            // reconciliation tombstone.
            deletedAt: const Value(null),
            updatedAt: Value(now),
            sortOrder: Value(listIndex - 1),
          ),
        );
        listIdByRemote[remoteId] = existing.id;
      } else {
        listIdByRemote[remoteId] = existing.id;
      }
    }
    return (count: listCount, idsByRemote: listIdByRemote);
  }

  Future<int> _syncTasks(
    List<MsTodoList> todoLists,
    Map<String, String> listIdByRemote,
    int now,
  ) async {
    var taskCount = 0;
    for (final l in todoLists) {
      if (l.isShared) continue;
      final remoteListId = l.id;
      if (remoteListId.isEmpty) continue;
      final localListId = listIdByRemote[remoteListId];
      if (localListId == null) continue;
      late final List<MsTodoTask> tasks;
      try {
        tasks = await _client.listTodoTasks(remoteListId);
      } on MicrosoftGraphException catch (e) {
        // One unreadable To Do list must not abort the remaining lists or the
        // rest of sync. Only 401 means the account credential is bad.
        if (e.isUnauthorized) _authFailure = true;
        debugPrint('[ms-sync] listTodoTasks failed status=${e.status}');
        continue;
      } on Exception catch (e) {
        debugPrint('[ms-sync] listTodoTasks failed type=${e.runtimeType}');
        continue;
      }
      final remoteTaskIds = {
        for (final t in tasks)
          if (t.id.isNotEmpty) t.id,
      };
      for (final t in tasks) {
        final remoteId = t.id;
        if (remoteId.isEmpty) continue;
        final existing =
            await (_db.select(_db.tasks)..where(
                  (x) =>
                      x.microsoftAccount.equals(account) &
                      x.remoteId.equals(remoteId),
                ))
                .getSingleOrNull();
        final dueUtc = t.dueDateTime?.utc;
        final dueDate = dueUtc != null ? _dateStr(dueUtc) : null;
        final dueTime = dueUtc != null
            ? dueUtc.hour * 60 + dueUtc.minute
            : null;
        final completedAt = (t.status == 'completed')
            ? t.completedDateTime?.utc?.millisecondsSinceEpoch
            : null;
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        final startUtc = t.startDateTime?.utc;
        final startDate = startUtc != null ? _dateStr(startUtc) : null;
        // plannedStart/plannedDate are local wall-time fields app-wide while
        // Graph sends a UTC instant. Convert before deriving them so the push
        // path (local parse -> toUtc) round-trips the same instant on any
        // device timezone.
        final startLocal = t.startLocal;
        final plannedDate = startLocal != null ? _dateStr(startLocal) : null;
        final plannedStartIso = startLocal != null
            ? '${_dateStr(startLocal)}T${startLocal.hour.toString().padLeft(2, '0')}:${startLocal.minute.toString().padLeft(2, '0')}'
            : null;
        final bodyContentType = t.bodyContentType;
        // Reminders are local-only minute offsets. Convert the remote single
        // reminder datetime into offsets relative to the reminder base (due
        // date if present, else start date). Never store an ISO string.
        final reminderBaseUtc = dueUtc ?? startUtc;
        final reminderUtc = t.reminderDateTime?.utc;
        int? reminderOffset;
        if (t.reminderPresent &&
            t.isReminderOn == true &&
            reminderUtc != null &&
            reminderBaseUtc != null) {
          final mins = reminderBaseUtc.difference(reminderUtc).inMinutes;
          if (mins >= 0 && mins <= 40320) reminderOffset = mins;
        }
        final reminderOffsetsJson = reminderOffset != null
            ? _encodeReminderOffsets(<int>[reminderOffset])
            : null;
        final previousRaw = existing?.remoteRecurrenceJson;
        dynamic previousRecurrence;
        var previousPresence = <String, dynamic>{};
        if (previousRaw != null && previousRaw.trim().isNotEmpty) {
          final decoded = _jsonDecode(previousRaw);
          if (decoded is Map<String, dynamic> &&
              decoded.containsKey('presence') &&
              decoded.containsKey('recurrence')) {
            previousRecurrence = decoded['recurrence'];
            final storedPresence = decoded['presence'];
            if (storedPresence is Map<String, dynamic>) {
              previousPresence = storedPresence;
            }
          } else {
            previousRecurrence = decoded;
            // Legacy raw payload: only recurrence presence is implied.
            if (decoded is Map<String, dynamic>) {
              previousPresence = <String, dynamic>{'recurrence': true};
            }
          }
        }
        final recurrenceForStorage = t.recurrencePresent
            ? t.recurrence
            : previousRecurrence;
        // Presence is monotonic for absent keys: a partial To Do response
        // must not forget a field an earlier pull imported. Only an explicit
        // null/empty value in the response clears a previously known field.
        bool mergedPresence(String key, bool present, bool cleared) {
          if (present) return !cleared;
          return previousPresence[key] == true;
        }

        final storedRecurrenceJson = _jsonEncode(<String, dynamic>{
          'recurrence': recurrenceForStorage,
          'presence': <String, dynamic>{
            'startDateTime': mergedPresence(
              'startDateTime',
              t.startDateTimePresent,
              t.startDateTimePresent && t.startDateTime == null,
            ),
            'bodyContentType': mergedPresence(
              'bodyContentType',
              t.bodyContentTypePresent,
              t.bodyContentTypePresent &&
                  t.body == null &&
                  t.bodyContentType == null,
            ),
            'reminder': mergedPresence(
              'reminder',
              t.reminderPresent,
              t.reminderPresent &&
                  (t.isReminderOn != true || t.reminderDateTime?.utc == null),
            ),
            'recurrence': mergedPresence(
              'recurrence',
              t.recurrencePresent,
              t.recurrencePresent && t.recurrence == null,
            ),
            'categories': mergedPresence(
              'categories',
              t.categoriesPresent,
              t.categoriesPresent && t.categories.isEmpty,
            ),
            'checklistItems': mergedPresence(
              'checklistItems',
              t.checklistItemsPresent,
              t.checklistItemsPresent &&
                  (t.checklistItems ?? const <Map<String, dynamic>>[]).isEmpty,
            ),
          },
        });
        String? rrule;
        if (t.recurrencePresent && t.recurrence is Map<String, dynamic>) {
          try {
            rrule = graphToRrule(
              MsRecurrence.fromMap(t.recurrence as Map<String, dynamic>),
            );
          } on UnsupportedRecurrenceException {
            rrule = null;
          } catch (_) {
            rrule = null;
          }
        }
        final localTaskId = existing?.id ?? 'mstask_${account}_$remoteId';
        if (existing == null) {
          await _db
              .into(_db.tasks)
              .insert(
                TasksCompanion.insert(
                  id: 'mstask_${account}_$remoteId',
                  listId: Value(localListId),
                  title: Value(t.title),
                  notes: Value(t.body),
                  priority: Value(_todoPriority(t.importance)),
                  dueDate: Value(dueDate),
                  dueTime: Value(dueTime),
                  completedAt: Value(completedAt),
                  microsoftAccount: Value(account),
                  remoteId: Value(remoteId),
                  dirty: const Value(false),
                  createdAt: nowMs,
                  updatedAt: nowMs,
                  startDate: Value(startDate),
                  bodyContentType: Value(bodyContentType),
                  plannedDate: Value(plannedDate),
                  plannedStart: Value(plannedStartIso),
                  reminders: Value(reminderOffsetsJson),
                  remoteRecurrenceJson: Value(storedRecurrenceJson),
                  rrule: Value(rrule),
                ),
              );
          taskCount++;
        } else if (!existing.dirty) {
          // A dirty task has a queued push: pull must not overwrite it.
          await (_db.update(
            _db.tasks,
          )..where((x) => x.id.equals(existing.id))).write(
            TasksCompanion(
              listId: Value(localListId),
              title: Value(t.title),
              notes: Value(t.body),
              dueDate: Value(dueDate),
              dueTime: Value(dueTime),
              completedAt: Value(completedAt),
              microsoftAccount: Value(account),
              remoteId: Value(remoteId),
              dirty: const Value(false),
              // A remote task reappeared in a complete fetch, so revive a
              // reconciliation tombstone.
              deletedAt: const Value(null),
              updatedAt: Value(nowMs),
              startDate: t.startDateTimePresent
                  ? Value(startDate)
                  : const Value.absent(),
              bodyContentType: t.bodyContentTypePresent
                  ? Value(bodyContentType)
                  : const Value.absent(),
              plannedDate: t.startDateTimePresent
                  ? Value(plannedDate)
                  : const Value.absent(),
              plannedStart: t.startDateTimePresent
                  ? Value(plannedStartIso)
                  : const Value.absent(),
              plannedEnd: Value(existing.plannedEnd),
              reminders:
                  (t.reminderPresent &&
                      t.isReminderOn == true &&
                      reminderOffset != null)
                  ? Value(reminderOffsetsJson)
                  : const Value.absent(),
              remoteRecurrenceJson: Value(storedRecurrenceJson),
              // Explicit recurrence:null (or an unsupported pattern) clears
              // the local rule so it matches the stored raw payload.
              rrule: t.recurrencePresent ? Value(rrule) : const Value.absent(),
              // Preserve local-only fields.
              seriesId: Value(existing.seriesId),
              recurrenceKey: Value(existing.recurrenceKey),
              priority: Value(existing.priority),
              durationMin: Value(existing.durationMin),
              repeatMode: Value(existing.repeatMode),
              pinned: Value(existing.pinned),
              wontDo: Value(existing.wontDo),
              alarmPreset: Value(existing.alarmPreset),
            ),
          );
          taskCount++;
        }
        if (existing == null || !existing.dirty) {
          await _syncTaskChecklistItems(localTaskId, t, nowMs);
          await _syncTaskAttachments(localTaskId, t, nowMs);
          if (t.categoriesPresent) {
            await _syncTaskCategories(localTaskId, t.categories, nowMs);
          }
        }
      }
      // Reconcile task deletions only after a complete, successful fetch for
      // this list. calendarView is time-windowed, so event deletion
      // reconciliation is not attempted (fail-safe).
      await _reconcileDeletedTasks(localListId, remoteTaskIds, now);
    }
    return taskCount;
  }

  Future<void> _reconcileDeletedTaskLists(
    Set<String> remoteListIds,
    int nowMs,
  ) async {
    final candidates =
        await (_db.select(_db.taskLists)..where(
              (t) =>
                  t.microsoftAccount.equals(account) &
                  t.remoteId.isNotNull() &
                  t.deletedAt.isNull() &
                  t.dirty.equals(false),
            ))
            .get();
    for (final list in candidates) {
      final remoteId = list.remoteId;
      if (remoteId == null || remoteId.isEmpty) continue;
      if (remoteListIds.contains(remoteId)) continue;
      // List disappeared from Graph; soft-delete list and its MS-synced tasks.
      await (_db.update(
        _db.taskLists,
      )..where((t) => t.id.equals(list.id))).write(
        TaskListsCompanion(
          deletedAt: Value(nowMs),
          updatedAt: Value(nowMs),
          dirty: const Value(false),
        ),
      );
      await (_db.update(_db.tasks)..where(
            (t) =>
                t.listId.equals(list.id) &
                t.microsoftAccount.equals(account) &
                t.remoteId.isNotNull() &
                t.deletedAt.isNull() &
                t.dirty.equals(false),
          ))
          .write(
            TasksCompanion(
              deletedAt: Value(nowMs),
              updatedAt: Value(nowMs),
              dirty: const Value(false),
            ),
          );
    }
  }

  Future<void> _reconcileDeletedTasks(
    String localListId,
    Set<String> remoteTaskIds,
    int nowMs,
  ) async {
    final candidates =
        await (_db.select(_db.tasks)..where(
              (t) =>
                  t.listId.equals(localListId) &
                  t.microsoftAccount.equals(account) &
                  t.remoteId.isNotNull() &
                  t.deletedAt.isNull() &
                  t.dirty.equals(false),
            ))
            .get();
    for (final task in candidates) {
      final remoteId = task.remoteId;
      if (remoteId == null || remoteId.isEmpty) continue;
      if (remoteTaskIds.contains(remoteId)) continue;
      await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
        TasksCompanion(
          deletedAt: Value(nowMs),
          updatedAt: Value(nowMs),
          dirty: const Value(false),
        ),
      );
    }
  }

  /// Maps Graph importance to the local priority wheel for fresh rows.
  /// Updates preserve the local priority (see _syncTasks); only newly
  /// pulled tasks are mapped.
  int _todoPriority(String? importance) {
    switch (importance?.toLowerCase()) {
      case 'high':
        return 4;
      case 'normal':
        return 2;
      case 'low':
        return 1;
      default:
        return 0;
    }
  }

  Future<void> _syncTaskChecklistItems(
    String taskId,
    MsTodoTask t,
    int now,
  ) async {
    if (!t.checklistItemsPresent) return;
    final items = t.checklistItems ?? const <Map<String, dynamic>>[];
    final remoteIds = <String>{};
    var order = 0;
    for (final m in items) {
      final rid = (m['id'] as String?) ?? (m['remoteId'] as String?) ?? '';
      if (rid.isEmpty) continue;
      remoteIds.add(rid);
      final displayName =
          (m['displayName'] as String?) ?? (m['title'] as String?) ?? '';
      final isChecked =
          m['isChecked'] as bool? ?? (m['checkedDateTime'] != null);
      final sortOrder = m['sortOrder'] is int ? m['sortOrder'] as int : order;
      final existing =
          await (_db.select(
                _db.taskChecklistItems,
              )..where((c) => c.taskId.equals(taskId) & c.remoteId.equals(rid)))
              .getSingleOrNull();
      if (existing == null) {
        await _db
            .into(_db.taskChecklistItems)
            .insert(
              TaskChecklistItemsCompanion.insert(
                id: 'mscli_${taskId}_$rid',
                taskId: taskId,
                remoteId: Value(rid),
                displayName: Value(displayName),
                isChecked: Value(isChecked),
                sortOrder: Value(sortOrder),
                updatedAt: now,
              ),
            );
      } else {
        await (_db.update(
          _db.taskChecklistItems,
        )..where((c) => c.id.equals(existing.id))).write(
          TaskChecklistItemsCompanion(
            displayName: Value(displayName),
            isChecked: Value(isChecked),
            sortOrder: Value(sortOrder),
            updatedAt: Value(now),
          ),
        );
      }
      order++;
    }
    final rows = await (_db.select(
      _db.taskChecklistItems,
    )..where((c) => c.taskId.equals(taskId) & c.remoteId.isNotNull())).get();
    for (final r in rows) {
      if (r.remoteId != null && !remoteIds.contains(r.remoteId)) {
        await (_db.delete(
          _db.taskChecklistItems,
        )..where((c) => c.id.equals(r.id))).go();
      }
    }
  }

  Future<void> _syncTaskAttachments(
    String taskId,
    MsTodoTask t,
    int now,
  ) async {
    if (!t.attachmentsPresent) return;
    final items = t.attachments ?? const <Map<String, dynamic>>[];
    final remoteIds = <String>{};
    for (final m in items) {
      final rid = (m['id'] as String?) ?? (m['remoteId'] as String?) ?? '';
      if (rid.isEmpty) continue;
      remoteIds.add(rid);
      final name = m['name'] as String?;
      final contentType = m['contentType'] as String?;
      final size = m['size'] is int ? m['size'] as int : null;
      final url = (m['url'] ?? m['contentUrl']) as String?;
      final etag = (m['etag'] ?? m['@odata.etag']) as String?;
      final existing =
          await (_db.select(
                _db.taskAttachments,
              )..where((a) => a.taskId.equals(taskId) & a.remoteId.equals(rid)))
              .getSingleOrNull();
      if (existing == null) {
        await _db
            .into(_db.taskAttachments)
            .insert(
              TaskAttachmentsCompanion.insert(
                id: 'msta_${taskId}_$rid',
                taskId: taskId,
                remoteId: Value(rid),
                name: Value(name),
                contentType: Value(contentType),
                size: Value(size),
                url: Value(url),
                provider: const Value('microsoft'),
                etag: Value(etag),
              ),
            );
      } else {
        await (_db.update(
          _db.taskAttachments,
        )..where((a) => a.id.equals(existing.id))).write(
          TaskAttachmentsCompanion(
            name: Value(name),
            contentType: Value(contentType),
            size: Value(size),
            url: Value(url),
            provider: const Value('microsoft'),
            etag: Value(etag),
          ),
        );
      }
    }
    final rows = await (_db.select(
      _db.taskAttachments,
    )..where((a) => a.taskId.equals(taskId) & a.remoteId.isNotNull())).get();
    for (final r in rows) {
      if (r.remoteId != null && !remoteIds.contains(r.remoteId)) {
        await (_db.delete(
          _db.taskAttachments,
        )..where((a) => a.id.equals(r.id))).go();
      }
    }
  }

  Future<void> _syncTaskCategories(
    String taskId,
    List<String> categories,
    int now,
  ) async {
    final desiredTagIds = <String>{};
    for (final cat in categories) {
      final clean = cat.trim();
      if (clean.isEmpty) continue;
      var tag =
          await (_db.select(_db.tags)..where(
                (t) => t.source.equals('microsoft') & t.remoteId.equals(clean),
              ))
              .getSingleOrNull();
      if (tag == null) {
        final id = 'mstag_${clean.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')}';
        await _db
            .into(_db.tags)
            .insert(
              TagsCompanion.insert(
                id: id,
                name: clean.toLowerCase(),
                source: const Value('microsoft'),
                remoteId: Value(clean),
                createdAt: now,
                updatedAt: now,
              ),
            );
        tag = await (_db.select(
          _db.tags,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
      }
      if (tag == null) continue;
      desiredTagIds.add(tag.id);
      final link =
          await (_db.select(_db.taskTags)..where(
                (tt) => tt.taskId.equals(taskId) & tt.tagId.equals(tag!.id),
              ))
              .getSingleOrNull();
      if (link == null) {
        await _db
            .into(_db.taskTags)
            .insert(TaskTagsCompanion.insert(taskId: taskId, tagId: tag.id));
      }
    }
    final links = await (_db.select(
      _db.taskTags,
    )..where((tt) => tt.taskId.equals(taskId))).get();
    for (final link in links) {
      final tag = await (_db.select(
        _db.tags,
      )..where((t) => t.id.equals(link.tagId))).getSingleOrNull();
      if (tag != null &&
          tag.source == 'microsoft' &&
          !desiredTagIds.contains(tag.id)) {
        await (_db.delete(_db.taskTags)..where(
              (tt) => tt.taskId.equals(taskId) & tt.tagId.equals(tag.id),
            ))
            .go();
      }
    }
  }
}

// Two-way Microsoft To Do push. Uploads locally created, edited,
// completed and deleted tasks and task lists to Graph for one account.
//
// Runs at the start of the To Do pull (see tasks_reconcile.dart) so freshly
// minted remote ids are visible to the merge that follows. Only outbox rows
// whose local row is stamped with the active account are pushed; local-only
// and other-account rows are left for their own loop. Failures are recorded
// on the outbox row (attempts/nextTryAt/lastError) and pull still runs, so
// one bad op never blocks a sync. Never logs titles, bodies, ids or tokens:
// failures record only the status code.
//
// Follow-up: Graph recurrence is not pushed; local rrule/repeatMode stay
// device-local and pull preserves them untouched.

/// Outcome of one [MicrosoftTaskPushEngine.pushPending] run.
class MicrosoftTaskPushResult {
  const MicrosoftTaskPushResult({
    required this.pushed,
    required this.authFailure,
    required this.retriedConflicts,
  });

  /// Outbox rows resolved (remote write accepted or remote already gone).
  final int pushed;

  /// True when Graph answered 401/403: the credential needs a reconnect.
  final bool authFailure;

  /// PATCHes that hit 412, refetched the remote etag and retried once.
  final int retriedConflicts;
}

/// Pushes due `task`/`task_list` outbox rows to Microsoft To Do.
class MicrosoftTaskPushEngine {
  MicrosoftTaskPushEngine._();

  static int _nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

  static int _backoffMs(int attempts) {
    final base = 5000 * (1 << attempts.clamp(0, 5));
    return base + (DateTime.now().microsecondsSinceEpoch % 1000);
  }

  static Map<String, String>? _matchHeader(String? etag) =>
      (etag == null || etag.isEmpty)
      ? null
      : <String, String>{'If-Match': etag};

  static String? _etagOf(Map<String, dynamic> body) {
    // Graph surfaces etags under different keys depending on endpoint;
    // requestJson only returns the decoded body, so probe the known ones.
    for (final key in const <String>['eTag', 'cTag', '@odata.etag']) {
      final v = body[key];
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  /// Reads the same due outbox rows as the Google push (ordered by
  /// createdAt) but only applies Microsoft-owned `task`/`task_list` ops.
  /// List ops run before task ops so a new list remote id exists before
  /// its tasks are posted.
  static Future<MicrosoftTaskPushResult> pushPending(
    AppDatabase db,
    MicrosoftGraphRequestClient client,
    String account,
  ) async {
    final now = _nowMs();
    final ops =
        await (db.select(db.outbox)
              ..where(
                (o) =>
                    o.nextTryAt.isNull() |
                    o.nextTryAt.isSmallerOrEqualValue(now),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.createdAt)]))
            .get();
    final ordered = <OutboxData>[
      for (final op in ops)
        if (op.entity == 'task_list') op,
      for (final op in ops)
        if (op.entity == 'task') op,
    ];
    var pushed = 0;
    var authFailure = false;
    var retried = 0;
    for (final op in ordered) {
      try {
        final owned = await _ownedByActiveAccount(db, op, account);
        if (!owned) continue;
        if (await _applyOp(db, client, op)) retried++;
        await _deleteOp(db, op);
        pushed++;
      } on MicrosoftGraphException catch (e) {
        // Status only: never log payloads or identifiers.
        if (e.status == 401 || e.status == 403) {
          authFailure = true;
          await _defer(
            db,
            op,
            _backoffMs(op.attempts),
            'auth error: reconnect Microsoft',
          );
        } else if (e.status == 404 || e.status == 410) {
          await _handleGone(db, op);
          pushed++;
        } else if (e.status == 429) {
          await _defer(db, op, (e.retryAfterSec ?? 60) * 1000, 'rate limited');
        } else if (e.status >= 500 && e.status <= 599) {
          await _defer(db, op, _backoffMs(op.attempts), 'server error');
        } else {
          await _defer(db, op, _backoffMs(op.attempts), 'push failed');
        }
      } on Exception {
        await _defer(db, op, _backoffMs(op.attempts), 'sync failed');
      }
    }
    return MicrosoftTaskPushResult(
      pushed: pushed,
      authFailure: authFailure,
      retriedConflicts: retried,
    );
  }

  /// Whether [op]s local row is stamped with [account]. Missing rows are
  /// treated as owned so the op is dropped. Local-only and other-account
  /// rows belong to another loop and are skipped without touching them.
  static Future<bool> _ownedByActiveAccount(
    AppDatabase db,
    OutboxData op,
    String account,
  ) async {
    if (op.entity == 'task_list') {
      final list = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals(op.entityId))).getSingleOrNull();
      if (list == null) return true;
      if (list.microsoftAccount == account) return true;
      // Local-only rows (no source stamp) stay pushable under the active
      // account. Google-backed rows (googleAccount set, microsoftAccount null)
      // must never be treated as Microsoft-owned.
      return list.microsoftAccount == null && list.googleAccount == null;
    }
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
    if (task == null) return true;
    if (task.microsoftAccount == account) return true;
    return task.microsoftAccount == null && task.googleAccount == null;
  }

  static Future<void> _deleteOp(AppDatabase db, OutboxData op) async {
    await (db.delete(db.outbox)..where((o) => o.id.equals(op.id))).go();
  }

  static Future<void> _defer(
    AppDatabase db,
    OutboxData op,
    int waitMs,
    String error,
  ) async {
    await (db.update(db.outbox)..where((o) => o.id.equals(op.id))).write(
      OutboxCompanion(
        attempts: Value(op.attempts + 1),
        nextTryAt: Value(_nowMs() + waitMs),
        lastError: Value(error),
      ),
    );
  }

  /// Applies one outbox row. Returns true when a 412 conflict was
  /// refetched and retried.
  static Future<bool> _applyOp(
    AppDatabase db,
    MicrosoftGraphRequestClient client,
    OutboxData op,
  ) async {
    if (op.entity == 'task_list') {
      final list = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals(op.entityId))).getSingleOrNull();
      if (list == null) return false;
      return _applyListOp(db, client, op, list);
    }
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
    if (task == null) return false;
    return _applyTaskOp(db, client, op, task);
  }

  static Future<bool> _applyListOp(
    AppDatabase db,
    MicrosoftGraphRequestClient client,
    OutboxData op,
    TaskList list,
  ) async {
    final now = _nowMs();
    if (op.op == 'delete' || list.deletedAt != null) {
      final remoteId = list.remoteId;
      if (remoteId != null && remoteId.isNotEmpty) {
        await client.requestJson(
          'DELETE',
          '/me/todo/lists/${Uri.encodeComponent(remoteId)}',
        );
      }
      // Remote delete accepted: detach remaining tasks (including trashed
      // ones) so the foreign key stays valid, then drop the local list so
      // discovery cannot revive it.
      await (db.update(db.tasks)..where((t) => t.listId.equals(list.id))).write(
        const TasksCompanion(listId: Value(null)),
      );
      await (db.delete(db.taskLists)..where((l) => l.id.equals(list.id))).go();
      return false;
    }
    if (list.remoteId == null || list.remoteId!.isEmpty) {
      final created = await client.requestJson(
        'POST',
        '/me/todo/lists',
        body: <String, dynamic>{'displayName': list.name},
      );
      final id = created['id'];
      if (id is! String || id.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed create response');
      }
      await (db.update(db.taskLists)..where((l) => l.id.equals(list.id))).write(
        TaskListsCompanion(
          remoteId: Value(id),
          remoteEtag: Value(_etagOf(created)),
          dirty: const Value(false),
          updatedAt: Value(now),
        ),
      );
      return false;
    }
    final path = '/me/todo/lists/${Uri.encodeComponent(list.remoteId!)}';
    final outcome = await _patchWithEtagRetry(
      client,
      path,
      <String, dynamic>{'displayName': list.name},
      list.remoteEtag,
      () => client.requestJson('GET', path),
    );
    await (db.update(db.taskLists)..where((l) => l.id.equals(list.id))).write(
      TaskListsCompanion(
        remoteEtag: Value(outcome.etag),
        dirty: const Value(false),
        updatedAt: Value(now),
      ),
    );
    return outcome.retried;
  }

  static Future<bool> _applyTaskOp(
    AppDatabase db,
    MicrosoftGraphRequestClient client,
    OutboxData op,
    Task task,
  ) async {
    final now = _nowMs();
    if (op.op == 'delete' || task.deletedAt != null) {
      final remoteId = task.remoteId;
      final listRemote = await _remoteListId(db, task.listId);
      if (remoteId != null && remoteId.isNotEmpty && listRemote != null) {
        await client.requestJson(
          'DELETE',
          '/me/todo/lists/${Uri.encodeComponent(listRemote)}/tasks/${Uri.encodeComponent(remoteId)}',
        );
      }
      // Keep the tombstone for Trash/undo, but detach it from the remote
      // row and mark it clean so pull reconciliation treats it as settled.
      await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
        TasksCompanion(
          remoteId: const Value(null),
          remoteEtag: const Value(null),
          dirty: const Value(false),
          updatedAt: Value(now),
        ),
      );
      return false;
    }
    final listRemote = await _remoteListId(db, task.listId);
    if (listRemote == null) {
      // The parent list has no remote id (local list or parked outside any
      // Microsoft list). Back off instead of hot-looping; list ops run
      // first, so this only happens for tasks with no remote parent.
      throw MicrosoftGraphException(0, 'missing remote list');
    }
    if (task.remoteId == null || task.remoteId!.isEmpty) {
      final created = await client.requestJson(
        'POST',
        '/me/todo/lists/${Uri.encodeComponent(listRemote)}/tasks',
        body: await _taskBody(task, forCreate: true, db: db),
      );
      final id = created['id'];
      if (id is! String || id.isEmpty) {
        throw MicrosoftGraphException(0, 'malformed create response');
      }
      await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
        TasksCompanion(
          remoteId: Value(id),
          remoteEtag: Value(_etagOf(created)),
          dirty: const Value(false),
          updatedAt: Value(now),
        ),
      );
      return false;
    }
    final path =
        '/me/todo/lists/${Uri.encodeComponent(listRemote)}/tasks/${Uri.encodeComponent(task.remoteId!)}';
    final outcome = await _patchWithEtagRetry(
      client,
      path,
      await _taskBody(task, forCreate: false, db: db),
      task.remoteEtag,
      () => client.requestJson('GET', path),
    );
    await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        remoteEtag: Value(outcome.etag),
        dirty: const Value(false),
        updatedAt: Value(now),
      ),
    );
    return outcome.retried;
  }

  /// PATCHes [path] with If-Match when [etag] is present. On 412 the remote
  /// row is refetched once via [refetch], its etag adopted, and the PATCH
  /// retried once; then last-writer-wins and the outcome is recorded.
  static Future<({String? etag, bool retried})> _patchWithEtagRetry(
    MicrosoftGraphRequestClient client,
    String path,
    Map<String, dynamic> body,
    String? etag,
    Future<Map<String, dynamic>> Function() refetch,
  ) async {
    try {
      final updated = await client.requestJson(
        'PATCH',
        path,
        body: body,
        headers: _matchHeader(etag),
      );
      return (etag: _etagOf(updated) ?? etag, retried: false);
    } on MicrosoftGraphException catch (e) {
      if (e.status != 412) rethrow;
      final fresh = await refetch();
      final freshEtag = _etagOf(fresh);
      final retried = await client.requestJson(
        'PATCH',
        path,
        body: body,
        headers: _matchHeader(freshEtag),
      );
      return (etag: _etagOf(retried) ?? freshEtag, retried: true);
    }
  }

  /// The remote id of [listId], or null when the list is local-only or the
  /// task is parked outside any list.
  static Future<String?> _remoteListId(AppDatabase db, String? listId) async {
    if (listId == null) return null;
    final list = await (db.select(
      db.taskLists,
    )..where((l) => l.id.equals(listId))).getSingleOrNull();
    final remoteId = list?.remoteId;
    return (remoteId == null || remoteId.isEmpty) ? null : remoteId;
  }

  /// Builds the Graph todoTask payload. Mirrors the pull derivation:
  /// dueDate/dueTime are UTC fields, completedAt maps to status plus
  /// completedDateTime, and priority maps to importance.
  static Future<Map<String, dynamic>> _taskBody(
    Task task, {
    required bool forCreate,
    required AppDatabase db,
  }) async {
    final contentType = task.bodyContentType ?? 'text';
    final bodyImported = _presenceFromStored(
      task.remoteRecurrenceJson,
      'bodyContentType',
    );
    final hasLocalBody =
        (task.notes != null && task.notes!.trim().isNotEmpty) ||
        (task.bodyContentType != null && task.bodyContentType!.isNotEmpty);
    final body = <String, dynamic>{
      'title': task.title,
      'importance': task.priority >= 3
          ? 'high'
          : task.priority == 2
          ? 'normal'
          : 'low',
    };
    if (hasLocalBody || bodyImported) {
      body['body'] = <String, dynamic>{
        'contentType': contentType,
        'content': task.notes ?? '',
      };
    }
    final due = _dueUtc(task);
    if (due != null) {
      body['dueDateTime'] = <String, dynamic>{
        'dateTime': _graphTime(due),
        'timeZone': 'UTC',
      };
    } else if (!forCreate) {
      body['dueDateTime'] = null;
    }
    // startDateTime: only push fields the remote knows, or a local value.
    final startPresence = _presenceFromStored(
      task.remoteRecurrenceJson,
      'startDateTime',
    );
    final start = _startUtc(task);
    if (start != null) {
      body['startDateTime'] = <String, dynamic>{
        'dateTime': _graphTime(start),
        'timeZone': 'UTC',
      };
    } else if (!forCreate && startPresence) {
      body['startDateTime'] = null;
    }
    final completedAt = task.completedAt;
    if (completedAt != null) {
      body['status'] = 'completed';
      body['completedDateTime'] = <String, dynamic>{
        'dateTime': _graphTime(
          DateTime.fromMillisecondsSinceEpoch(completedAt, isUtc: true),
        ),
        'timeZone': 'UTC',
      };
    } else {
      body['status'] = 'notStarted';
      if (!forCreate) body['completedDateTime'] = null;
    }
    // reminder fields: local minute offsets -> remote single reminder.
    final reminderPresence = _presenceFromStored(
      task.remoteRecurrenceJson,
      'reminder',
    );
    final reminderOffsets = _parseReminderOffsets(task.reminders);
    final reminderBase = _dueUtc(task) ?? _startUtc(task);
    DateTime? reminderUtc;
    if (reminderOffsets.isNotEmpty && reminderBase != null) {
      reminderUtc = reminderBase.subtract(
        Duration(minutes: reminderOffsets.first),
      );
    }
    if (reminderUtc != null) {
      body['isReminderOn'] = true;
      body['reminderDateTime'] = <String, dynamic>{
        'dateTime': _graphTime(reminderUtc),
        'timeZone': 'UTC',
      };
    } else if (!forCreate && reminderPresence) {
      body['isReminderOn'] = false;
      body['reminderDateTime'] = null;
    }
    // recurrence: prefer preserved raw payload, else convert rrule.
    final recurrenceRaw = task.remoteRecurrenceJson;
    if (recurrenceRaw != null && recurrenceRaw.trim().isNotEmpty) {
      try {
        final decoded = _jsonDecode(recurrenceRaw);
        if (decoded is Map<String, dynamic> &&
            decoded.containsKey('presence') &&
            decoded.containsKey('recurrence')) {
          final presence = decoded['presence'];
          final recurrencePresent =
              presence is Map<String, dynamic> &&
              presence['recurrence'] == true;
          final recurrenceValue = decoded['recurrence'];
          if (recurrencePresent) {
            if (recurrenceValue is Map<String, dynamic>) {
              body['recurrence'] = recurrenceValue;
            } else if (!forCreate) {
              body['recurrence'] = null;
            }
          }
        } else if (decoded is Map<String, dynamic>) {
          body['recurrence'] = decoded;
        }
      } catch (_) {}
    } else if (task.rrule != null && task.rrule!.trim().isNotEmpty) {
      final seed = start ?? due ?? DateTime.now().toUtc();
      try {
        body['recurrence'] = rruleToGraph(task.rrule!, startDate: seed);
      } catch (_) {
        // Unsupported: do not fake.
      }
    }
    // categories -> microsoft-sourced tags.
    final tagLinks = await (db.select(
      db.taskTags,
    )..where((tt) => tt.taskId.equals(task.id))).get();
    final categories = <String>[];
    for (final link in tagLinks) {
      final tag = await (db.select(
        db.tags,
      )..where((t) => t.id.equals(link.tagId))).getSingleOrNull();
      if (tag != null && tag.source == 'microsoft' && tag.remoteId != null) {
        categories.add(tag.remoteId!);
      }
    }
    if (categories.isNotEmpty) {
      body['categories'] = categories;
    } else if (!forCreate &&
        _presenceFromStored(task.remoteRecurrenceJson, 'categories')) {
      body['categories'] = <String>[];
    }
    // checklist items where Graph supports inline.
    final checklistRows = await (db.select(
      db.taskChecklistItems,
    )..where((c) => c.taskId.equals(task.id))).get();
    if (checklistRows.isNotEmpty) {
      body['checklistItems'] = checklistRows
          .map(
            (c) => <String, dynamic>{
              'displayName': c.displayName,
              'isChecked': c.isChecked,
            },
          )
          .toList();
    } else if (!forCreate &&
        _presenceFromStored(task.remoteRecurrenceJson, 'checklistItems')) {
      body['checklistItems'] = <Map<String, dynamic>>[];
    }
    return body;
  }

  static DateTime? _startUtc(Task task) {
    if (task.plannedStart != null && task.plannedStart!.isNotEmpty) {
      final dt = DateTime.tryParse(task.plannedStart!);
      if (dt != null) return dt.toUtc();
    }
    if (task.startDate != null && task.startDate!.isNotEmpty) {
      final parts = task.startDate!.split('-');
      if (parts.length == 3) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) {
          return DateTime.utc(y, m, d);
        }
      }
    }
    return null;
  }

  /// Inverse of the pull derivation: pull reads dueDateTime.utc into a
  /// YYYY-MM-DD date plus minutes-since-midnight, so push rebuilds that
  /// same UTC instant from the local fields.
  static DateTime? _dueUtc(Task task) {
    final raw = task.dueDate;
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    final mins = task.dueTime ?? 0;
    return DateTime.utc(y, m, d, mins ~/ 60, mins % 60);
  }

  static String _graphTime(DateTime d) {
    final u = d.toUtc();
    String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
    return '${p(u.year, 4)}-${p(u.month)}-${p(u.day)}T'
        '${p(u.hour)}:${p(u.minute)}:${p(u.second)}';
  }

  /// Converges a 404/410: the remote row is genuinely gone. Delete ops
  /// finish the local teardown; other ops drop the queued write and mark
  /// the row clean so pull deletion-reconciliation can tombstone it.
  static Future<void> _handleGone(AppDatabase db, OutboxData op) async {
    final now = _nowMs();
    if (op.entity == 'task_list') {
      final list = await (db.select(
        db.taskLists,
      )..where((l) => l.id.equals(op.entityId))).getSingleOrNull();
      if (list == null) {
        await _deleteOp(db, op);
        return;
      }
      if (op.op == 'delete' || list.deletedAt != null) {
        await (db.update(db.tasks)..where((t) => t.listId.equals(list.id)))
            .write(const TasksCompanion(listId: Value(null)));
        await (db.delete(
          db.taskLists,
        )..where((l) => l.id.equals(list.id))).go();
        await _deleteOp(db, op);
        return;
      }
      await (db.update(db.taskLists)..where((l) => l.id.equals(list.id))).write(
        TaskListsCompanion(dirty: const Value(false), updatedAt: Value(now)),
      );
      await _deleteOp(db, op);
      return;
    }
    final task = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(op.entityId))).getSingleOrNull();
    if (task == null) {
      await _deleteOp(db, op);
      return;
    }
    if (op.op == 'delete' || task.deletedAt != null) {
      await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
        TasksCompanion(
          remoteId: const Value(null),
          remoteEtag: const Value(null),
          dirty: const Value(false),
          updatedAt: Value(now),
        ),
      );
      await _deleteOp(db, op);
      return;
    }
    await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(dirty: const Value(false), updatedAt: Value(now)),
    );
    await _deleteOp(db, op);
  }
}

bool _presenceFromStored(String? raw, String key) {
  if (raw == null || raw.trim().isEmpty) return false;
  try {
    final decoded = _jsonDecode(raw);
    if (decoded is Map<String, dynamic> &&
        decoded.containsKey('presence') &&
        decoded['presence'] is Map<String, dynamic>) {
      final presence = decoded['presence'] as Map<String, dynamic>;
      return presence[key] == true;
    }
    // Legacy raw recurrence payload: only recurrence presence is implied.
    if (decoded is Map<String, dynamic>) {
      return key == 'recurrence';
    }
  } catch (_) {}
  return false;
}

List<int> _parseReminderOffsets(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <int>[];
  try {
    final t = raw.trim();
    List<dynamic> list;
    if (t.startsWith('[')) {
      final decoded = _jsonDecode(t);
      if (decoded is! List<dynamic>) return const <int>[];
      list = decoded;
    } else {
      list = t.split(',');
    }
    final out = <int>{};
    for (final e in list) {
      final v = e is int ? e : int.tryParse('$e'.trim());
      if (v != null && v >= 0 && v <= 40320) out.add(v);
    }
    final sorted = out.toList()..sort();
    return sorted;
  } catch (_) {
    return const <int>[];
  }
}

String _encodeReminderOffsets(List<int> offsets) {
  final sorted = {...offsets}.toList()..sort();
  return _jsonEncode(sorted);
}

String _jsonEncode(Object? value) {
  if (value == null) return 'null';
  if (value is bool) return value.toString();
  if (value is num) return value.toString();
  if (value is String) {
    final escaped = value
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\r')
        .replaceAll('\t', '\\t');
    return '"$escaped"';
  }
  if (value is List) {
    return '[${value.map(_jsonEncode).join(',')}]';
  }
  if (value is Map) {
    final entries = <String>[];
    value.forEach((k, v) {
      entries.add('${_jsonEncode(k.toString())}:${_jsonEncode(v)}');
    });
    return '{${entries.join(',')}}';
  }
  return _jsonEncode(value.toString());
}

dynamic _jsonDecode(String source) {
  final parser = _JsonParser(source.trim());
  return parser.parse();
}

class _JsonParser {
  _JsonParser(this.src);
  final String src;
  int i = 0;

  dynamic parse() {
    final v = parseValue();
    skipWs();
    return v;
  }

  dynamic parseValue() {
    skipWs();
    if (i >= src.length) return null;
    final c = src[i];
    if (c == '{') return parseObject();
    if (c == '[') return parseArray();
    if (c == '"') return parseString();
    if (c == 't' || c == 'f') return parseBool();
    if (c == 'n') return parseNull();
    return parseNumber();
  }

  Map<String, dynamic> parseObject() {
    final map = <String, dynamic>{};
    expect('{');
    skipWs();
    if (peek() == '}') {
      i++;
      return map;
    }
    while (true) {
      skipWs();
      final key = parseString();
      skipWs();
      expect(':');
      final val = parseValue();
      map[key] = val;
      skipWs();
      if (peek() == ',') {
        i++;
        continue;
      }
      if (peek() == '}') {
        i++;
        break;
      }
      throw FormatException('expected , or }');
    }
    return map;
  }

  List<dynamic> parseArray() {
    final list = <dynamic>[];
    expect('[');
    skipWs();
    if (peek() == ']') {
      i++;
      return list;
    }
    while (true) {
      list.add(parseValue());
      skipWs();
      if (peek() == ',') {
        i++;
        continue;
      }
      if (peek() == ']') {
        i++;
        break;
      }
      throw FormatException('expected , or ]');
    }
    return list;
  }

  String parseString() {
    expect('"');
    final buf = StringBuffer();
    while (i < src.length && src[i] != '"') {
      if (src[i] == '\\') {
        i++;
        if (i >= src.length) break;
        final e = src[i];
        switch (e) {
          case 'n':
            buf.write('\n');
            break;
          case 't':
            buf.write('\t');
            break;
          case 'r':
            buf.write('\r');
            break;
          case '"':
            buf.write('"');
            break;
          case '\\':
            buf.write('\\');
            break;
          default:
            buf.write(e);
        }
        i++;
      } else {
        buf.write(src[i]);
        i++;
      }
    }
    expect('"');
    return buf.toString();
  }

  bool parseBool() {
    if (src.startsWith('true', i)) {
      i += 4;
      return true;
    }
    if (src.startsWith('false', i)) {
      i += 5;
      return false;
    }
    throw FormatException('invalid bool');
  }

  dynamic parseNull() {
    if (src.startsWith('null', i)) {
      i += 4;
      return null;
    }
    throw FormatException('invalid null');
  }

  dynamic parseNumber() {
    final start = i;
    while (i < src.length && '0123456789+-.eE'.contains(src[i])) {
      i++;
    }
    final text = src.substring(start, i);
    if (text.contains('.') || text.contains('e') || text.contains('E')) {
      return double.tryParse(text);
    }
    return int.tryParse(text);
  }

  void skipWs() {
    while (i < src.length &&
        (src[i] == ' ' || src[i] == '\n' || src[i] == '\r' || src[i] == '\t')) {
      i++;
    }
  }

  String peek() => i < src.length ? src[i] : '';

  void expect(String ch) {
    skipWs();
    if (i >= src.length || src[i] != ch) {
      throw FormatException('expected $ch');
    }
    i++;
  }
}
