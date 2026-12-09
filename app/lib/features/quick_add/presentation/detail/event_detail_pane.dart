// Event detail/action pane rendered inside the FAB pill in detail mode.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/db/db_provider.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../domain/sources/source_label.dart';
import '../../../calendar/application/calendar_providers.dart';
import '../../../calendar/presentation/event_details_sheet.dart';
import '../../../notes/application/notes_providers.dart';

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
  late Future<_LoadedEventDetails?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant EventDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.eventId != widget.eventId ||
        oldWidget.occurrenceStartMs != widget.occurrenceStartMs) {
      _future = _load();
    }
  }

  Future<_LoadedEventDetails?> _load() async {
    final db = ref.read(appDatabaseProvider);
    final repo = ref.read(eventRepositoryProvider);
    final event = await repo.resolveEventForOccurrence(
      widget.eventId,
      occurrenceStartMs: widget.occurrenceStartMs,
    );
    if (event == null) return null;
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

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_LoadedEventDetails?>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data;
        final e = data?.event;
        if (e == null) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Event not found')),
          );
        }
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
                onReload: () {},
                onEdit: widget.onEdit,
                onClose: widget.onClose,
              ),
            ],
          ),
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
