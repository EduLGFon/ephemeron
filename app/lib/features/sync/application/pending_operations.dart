// Durable 6 s undo buffer for destructive operations. Operations are written
// to SQLite immediately, applied when their timer fires (or on next launch),
// and removed from the buffer before the real mutation runs.
import 'dart:async';
import 'dart:convert';

import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/core/ui/app_messenger.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/countdown_repository.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/focus_repository.dart';
import 'package:ephemeron/data/repositories/habit_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/pending_operations_repository.dart';
import 'package:ephemeron/data/repositories/task_repository.dart';
import 'package:ephemeron/domain/sources/source_move.dart';
import 'package:ephemeron/features/calendar/application/calendar_providers.dart';
import 'package:ephemeron/features/countdowns/application/countdowns_providers.dart';
import 'package:ephemeron/features/focus/application/focus_providers.dart';
import 'package:ephemeron/features/habits/application/habits_providers.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final pendingOperationsProvider = Provider<PendingOperations>((ref) {
  final service = PendingOperations(
    ref.watch(appDatabaseProvider),
    tasks: ref.watch(taskRepositoryProvider),
    notes: ref.watch(noteRepositoryProvider),
    habits: ref.watch(habitRepositoryProvider),
    countdowns: ref.watch(countdownRepositoryProvider),
    focus: ref.watch(focusRepositoryProvider),
    events: ref.watch(eventRepositoryProvider),
  );
  ref.onDispose(service.dispose);
  unawaited(service.start());
  return service;
});

class PendingOperations {
  PendingOperations(
    AppDatabase db, {
    required this._tasks,
    required this._notes,
    required this._habits,
    required this._countdowns,
    required this._focus,
    required this._events,
  }) : _repo = PendingOperationsRepository(db);

  final PendingOperationsRepository _repo;
  final TaskRepository _tasks;
  final NoteRepository _notes;
  final HabitRepository _habits;
  final CountdownRepository _countdowns;
  final FocusRepository _focus;
  final EventRepository _events;

  Timer? _timer;
  bool _applying = false;
  bool _disposed = false;

  /// Applies operations left over from a previous session immediately, then
  /// arms the timer for the earliest queued operation.
  Future<void> start() async {
    if (_disposed) return;
    await _applyAllPending();
    await _scheduleNext();
  }

  Future<String> scheduleTaskDelete(String id) =>
      _enqueue('task', id, 'delete');

  Future<String> scheduleTaskPurge(String id) => _enqueue('task', id, 'purge');

  Future<List<String>> scheduleTaskPurgeAll(Iterable<String> ids) async {
    final out = <String>[];
    for (final id in ids) {
      out.add(await _enqueue('task', id, 'purge'));
    }
    return out;
  }

  Future<String> scheduleNoteTrash(String id) => _enqueue('note', id, 'trash');

  Future<String> scheduleFolderDelete(String id) =>
      _enqueue('folder', id, 'delete');

  Future<String> scheduleHabitArchive(String id, bool archived) =>
      _enqueue('habit', id, archived ? 'archive' : 'unarchive');

  Future<String> scheduleHabitDelete(String id) =>
      _enqueue('habit', id, 'delete');

  Future<String> scheduleCountdownDelete(String id) =>
      _enqueue('countdown', id, 'delete');

  Future<String> scheduleFocusDelete(String id) =>
      _enqueue('focus', id, 'delete');

  Future<String> scheduleEventDelete(String id) =>
      _enqueue('event', id, 'delete');

  Future<String> scheduleEventDeleteOccurrence(
    String id,
    DateTime originalStartUtc, {
    required EditScope scope,
  }) => _enqueue(
    'event',
    id,
    'delete_occurrence',
    payload: jsonEncode({
      'originalStartMs': originalStartUtc.toUtc().millisecondsSinceEpoch,
      'scope': scope.name,
    }),
  );

  /// Returns false when the operation was already claimed/applied, so the UI
  /// can tell the user Undo no longer applies instead of claiming success.
  Future<bool> cancel(String id) async {
    final cancelled = await _repo.cancel(id);
    if (!cancelled) AppMessenger.show('Already applied');
    return cancelled;
  }

  Future<void> cancelAll(Iterable<String> ids) => _repo.cancelAll(ids);

  Future<String> _enqueue(
    String entity,
    String entityId,
    String op, {
    String? payload,
  }) async {
    final id = await _repo.enqueue(
      entity: entity,
      entityId: entityId,
      op: op,
      payload: payload,
    );
    await _scheduleNext();
    return id;
  }

  Future<void> _applyAllPending() async {
    if (_disposed || _applying) return;
    _applying = true;
    try {
      for (final row in await _repo.all()) {
        if (_disposed) return;
        await _applyOne(row);
      }
    } finally {
      _applying = false;
    }
  }

  Future<void> _applyDue() async {
    if (_disposed || _applying) return;
    _applying = true;
    try {
      for (final row in await _repo.dueNow()) {
        if (_disposed) return;
        await _applyOne(row);
      }
    } finally {
      _applying = false;
    }
    await _scheduleNext();
  }

  Future<void> _applyOne(PendingOperation row) async {
    if (_disposed) return;
    final claimed = await _repo.claim(row.id);
    // An Undo cancelled this operation after the due query ran. Never apply
    // a row whose claim failed.
    if (claimed == null) return;
    try {
      await _apply(claimed);
    } on SourceMoveException {
      // The source became read-only after the undo window opened. Retrying can
      // never succeed, so drop the operation instead of keeping it forever.
    } on _PartialApplyException catch (e) {
      // Persist only the ids that remain so a bad row cannot block later
      // purges in the same batch.
      await _repo.restore(claimed, payloadOverride: e.remainingPayload);
    } catch (_) {
      // Put the claimed row back so a later launch can retry it.
      try {
        await _repo.restore(claimed);
      } catch (_) {}
    }
  }

  Future<void> _scheduleNext() async {
    if (_disposed) return;
    _timer?.cancel();
    final next = await _repo.next();
    // dispose() may run while the query is in flight. Never arm a timer after
    // the owning provider is gone: its database can close before it fires.
    if (_disposed) return;
    if (next == null) return;
    final waitMs = next.scheduledAt - nowMs();
    _timer = Timer(
      Duration(milliseconds: waitMs < 0 ? 0 : waitMs),
      () => unawaited(_applyDue()),
    );
  }

  Future<void> _apply(PendingOperation row) async {
    switch (row.entity) {
      case 'task':
        switch (row.op) {
          case 'delete':
            await _tasks.softDeleteTasks([row.entityId]);
            break;
          case 'purge':
            await _tasks.purgeTask(row.entityId);
            break;
          case 'purge_batch':
            final ids = (jsonDecode(row.payload ?? '[]') as List)
                .cast<String>();
            final remaining = <String>[];
            for (final id in ids) {
              try {
                await _tasks.purgeTask(id);
              } catch (_) {
                remaining.add(id);
              }
            }
            if (remaining.isNotEmpty) {
              throw _PartialApplyException(jsonEncode(remaining));
            }
            break;
        }
        break;
      case 'note':
        if (row.op == 'trash') await _notes.trashNote(row.entityId);
        break;
      case 'folder':
        if (row.op == 'delete') await _notes.deleteFolder(row.entityId);
        break;
      case 'habit':
        if (row.op == 'archive' || row.op == 'unarchive') {
          await _habits.archiveHabit(row.entityId, row.op == 'archive');
        } else if (row.op == 'delete') {
          await _habits.deleteHabit(row.entityId);
        }
        break;
      case 'countdown':
        if (row.op == 'delete') await _countdowns.deleteCountdown(row.entityId);
        break;
      case 'focus':
        if (row.op == 'delete') await _focus.deleteSession(row.entityId);
        break;
      case 'event':
        switch (row.op) {
          case 'delete':
            await _events.deleteEvent(row.entityId);
            break;
          case 'delete_occurrence':
            final data =
                jsonDecode(row.payload ?? '{}') as Map<String, Object?>;
            final scopeName = data['scope'] as String? ?? 'single';
            final scope = EditScope.values.firstWhere(
              (s) => s.name == scopeName,
              orElse: () => EditScope.single,
            );
            final startMs = data['originalStartMs'] as int?;
            if (startMs != null) {
              await _events.deleteOccurrence(
                row.entityId,
                DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
                scope: scope,
              );
            }
            break;
        }
        break;
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}

class _PartialApplyException implements Exception {
  const _PartialApplyException(this.remainingPayload);

  final String remainingPayload;
}
