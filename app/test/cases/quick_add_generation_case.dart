import 'dart:async';

import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fixtures.dart';

class _DelayedNoteRepo extends NoteRepository {
  _DelayedNoteRepo(super.db, this.notes);

  final Map<String, Note> notes;
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};
  final List<({String id, String title, String body})> updates = [];

  @override
  Future<Note?> getNote(String id) async {
    final gate = gates[id];
    if (gate != null) await gate.future;
    return notes[id];
  }

  @override
  Future<void> updateNote(
    String id, {
    String? title,
    String? Function()? body,
    String? Function()? folderId,
    bool syncEventNotes = true,
  }) async {
    updates.add((id: id, title: title ?? '', body: body?.call() ?? ''));
  }

  @override
  Future<void> setPinned(String id, bool pinned) async {}
}

void main() {
  test('B02 stale entity load cannot overwrite newer open and close flushes snapshot', () async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = _DelayedNoteRepo(db, <String, Note>{
      'A': Note(
        id: 'A',
        title: 'Title A',
        body: 'Body A',
        pinned: false,
        createdAt: 1,
        updatedAt: 1,
        dirty: false,
      ),
      'B': Note(
        id: 'B',
        title: 'Title B',
        body: 'Body B',
        pinned: false,
        createdAt: 1,
        updatedAt: 1,
        dirty: false,
      ),
    });
    repo.gates['A'] = Completer<void>();
    repo.gates['B'] = Completer<void>();
    final container = ProviderContainer(
      overrides: [noteRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    final controller = container.read(quickAddControllerProvider.notifier);

    final openA = controller.open(
      const QuickCreateRequest(kind: QuickAddKind.note, entityId: 'A'),
    );
    final openB = controller.open(
      const QuickCreateRequest(kind: QuickAddKind.note, entityId: 'B'),
    );
    // While B is loading, neither A's draft nor a stale placeholder is valid.
    var state = container.read(quickAddControllerProvider);
    expect(state.loadedEntityId, isNull);
    expect(controller.canSubmit, isFalse);
    repo.gates['B']!.complete();
    await openB;
    repo.gates['A']!.complete();
    await openA;
    state = container.read(quickAddControllerProvider);
    expect(state.entityId, 'B');
    expect(state.loadedEntityId, 'B');
    expect((state.draft as NoteDraft).body, 'Body B');
    // Stage A snapshot, switch to B, then flush: save targets A.
    controller.stageNoteSave(
      'A',
      const NoteDraft(
        title: 'Title A2',
        body: 'Body A2',
        folderId: null,
        pinned: false,
      ),
    );
    await controller.flushNoteSaves();
    expect(repo.updates.single.id, 'A');
    expect(repo.updates.single.body, 'Body A2');
  });

  test('B02 missing entity exposes load error and blocks submit', () async {
    final db = newTestDb();
    addTearDown(db.close);
    final repo = _DelayedNoteRepo(db, <String, Note>{});
    final container = ProviderContainer(
      overrides: [noteRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    final controller = container.read(quickAddControllerProvider.notifier);
    await controller.open(
      const QuickCreateRequest(kind: QuickAddKind.note, entityId: 'missing'),
    );
    final state = container.read(quickAddControllerProvider);
    expect(state.loadError, isNotNull);
    expect(state.loadedEntityId, isNull);
    expect(controller.canSubmit, isFalse);
    expect(await controller.submit(), isFalse);
  });
}
