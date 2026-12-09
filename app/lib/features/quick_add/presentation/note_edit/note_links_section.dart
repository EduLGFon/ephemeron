import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/notes/presentation/note_editor_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Outgoing [[links]] and incoming backlinks for a note in the FAB pane.
class NoteLinksSection extends ConsumerWidget {
  const NoteLinksSection({super.key, required this.noteId});

  final String? noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = noteId;
    if (id == null) return const SizedBox.shrink();
    return FutureBuilder<_Links>(
      future: _load(ref, id),
      builder: (ctx, snap) {
        final links = snap.data;
        if (links == null ||
            (links.outgoing.isEmpty &&
                links.outgoingMissing.isEmpty &&
                links.incoming.isEmpty &&
                !links.linkedEventMissing)) {
          return const SizedBox.shrink();
        }
        return Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Icon(Icons.link, size: 16),
                const SizedBox(width: 6),
                if (links.linkedEventMissing)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Chip(
                      key: const Key('linked-event-missing'),
                      avatar: const Icon(Icons.link_off, size: 16),
                      label: const Text('Linked event not found'),
                    ),
                  ),
                for (final n in links.outgoing)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: ActionChip(
                      label: Text(n.title),
                      onPressed: () => _open(context, n.id),
                    ),
                  ),
                for (final title in links.outgoingMissing)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: ActionChip(
                      label: Text('$title +'),
                      tooltip: 'Create note "$title"',
                      onPressed: () => _create(context, ref, title),
                    ),
                  ),
                for (final n in links.incoming)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: InputChip(
                      label: Text(n.title),
                      avatar: const Icon(Icons.reply, size: 16),
                      tooltip: 'Linked from "${n.title}"',
                      onPressed: () => _open(context, n.id),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<_Links> _load(WidgetRef ref, String noteId) async {
    final repo = ref.read(noteRepositoryProvider);
    final note = await repo.getNote(noteId);
    final titles = NoteRepository.extractLinkedTitles(note?.body);
    final outgoing = await repo.forwardLinks(noteId);
    final have = outgoing.map((n) => n.title).toSet();
    final missing = titles.where((t) => !have.contains(t)).toList();
    final incoming = await repo.backlinks(noteId);
    var linkedEventMissing = false;
    if (note?.linkedEventId != null) {
      final event = await repo.eventForNote(noteId);
      linkedEventMissing = event == null || event.deletedAt != null;
    }
    return _Links(
      outgoing,
      missing,
      incoming,
      linkedEventMissing: linkedEventMissing,
    );
  }

  void _open(BuildContext context, String id) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NoteEditorScreen(noteId: id)),
    );
  }

  Future<void> _create(
    BuildContext context,
    WidgetRef ref,
    String title,
  ) async {
    final id = await ref.read(noteRepositoryProvider).createNote(title: title);
    if (context.mounted) _open(context, id);
  }
}

class _Links {
  const _Links(
    this.outgoing,
    this.outgoingMissing,
    this.incoming, {
    this.linkedEventMissing = false,
  });
  final List<Note> outgoing;
  final List<String> outgoingMissing;
  final List<Note> incoming;
  final bool linkedEventMissing;
}
