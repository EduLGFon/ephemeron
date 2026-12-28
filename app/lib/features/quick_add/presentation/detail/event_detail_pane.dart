// Event detail/action pane rendered inside the FAB pill in detail mode.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/db/db_provider.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../domain/sources/source_label.dart';
import '../../../calendar/application/calendar_providers.dart';
import '../../../calendar/presentation/event_details_sheet.dart';
import '../../../notes/application/notes_providers.dart';
import 'detail_not_found.dart';

class EventDetailPane extends ConsumerStatefulWidget {
  const EventDetailPane({
    super.key,
    required this.eventId,
    required this.onEdit,
    required this.onClose,
    this.occurrenceStartMs,
  });

  final String eventId;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final int? occurrenceStartMs;

  @override
  ConsumerState<EventDetailPane> createState() => _EventDetailPaneState();
}

class _EventDetailPaneState extends ConsumerState<EventDetailPane> {
  int _reloadEpoch = 0;
  String? _metaKey;
  Future<_LoadedEventDetails?>? _metaFuture;

  Future<_LoadedEventDetails?> _loadMeta(Event event) async {
    final db = ref.read(appDatabaseProvider);
    final repo = ref.read(eventRepositoryProvider);
    final calendar = await (db.select(
      db.calendars,
    )..where((c) => c.id.equals(event.calendarId))).getSingleOrNull();
    final readOnly = await repo.isEventReadOnly(event);
    final descriptionNoteId = event.notesOverflowNoteId;
    final descriptionNote = descriptionNoteId == null
        ? null
        : await ref.read(noteRepositoryProvider).getNote(descriptionNoteId);
    final source = sourceLabel(
      name: calendar?.name,
      account: accountForSource(
        googleAccount: event.googleAccount,
        microsoftAccount: event.microsoftAccount,
      ),
      fallbackAccount: accountForSource(
        googleAccount: calendar?.googleAccount,
        microsoftAccount: calendar?.microsoftAccount,
      ),
      isLocal: calendar?.source != 'google' && calendar?.source != 'microsoft',
    );
    return _LoadedEventDetails(
      event: event,
      source: source,
      readOnly: readOnly,
      descriptionNote: descriptionNote?.deletedAt == null
          ? descriptionNote
          : null,
    );
  }

  Future<_LoadedEventDetails?> _metaFor(Event event) {
    final key =
        '${event.id}:${event.updatedAt}:${event.deletedAt}:${widget.occurrenceStartMs}:$_reloadEpoch';
    if (_metaKey != key || _metaFuture == null) {
      _metaKey = key;
      _metaFuture = _loadMeta(event);
    }
    return _metaFuture!;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _reloadEpoch++;
      _metaKey = null;
      _metaFuture = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final stream = ref
        .watch(eventRepositoryProvider)
        .watchEventForOccurrence(
          widget.eventId,
          occurrenceStartMs: widget.occurrenceStartMs,
        );

    return StreamBuilder<Event?>(
      stream: stream,
      builder: (context, snap) {
        final event = snap.data;
        if (event == null) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DetailNotFound(
            label: 'Event not found',
            onClose: widget.onClose,
          );
        }
        if (event.deletedAt != null) {
          return DetailNotFound(
            label: 'Event not found',
            onClose: widget.onClose,
          );
        }
        return FutureBuilder<_LoadedEventDetails?>(
          future: _metaFor(event),
          builder: (context, metaSnap) {
            final data = metaSnap.data;
            if (data == null &&
                metaSnap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final e = data?.event ?? event;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: widget.onClose,
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                  EventDetailsBody(
                    event: e,
                    source: data?.source,
                    readOnly: data?.readOnly == true,
                    occurrenceStartMs: widget.occurrenceStartMs,
                    descriptionNote: data?.descriptionNote,
                    onReload: _reload,
                    onEdit: widget.onEdit,
                    onClose: widget.onClose,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _LoadedEventDetails {
  const _LoadedEventDetails({
    required this.event,
    this.source,
    this.readOnly = false,
    this.descriptionNote,
  });

  final Event event;
  final String? source;
  final bool readOnly;
  final Note? descriptionNote;
}
