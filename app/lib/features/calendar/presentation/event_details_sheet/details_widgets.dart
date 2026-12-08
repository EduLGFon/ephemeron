part of '../event_details_sheet.dart';

/// Read-only source row shown under an event or task title.
class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.icon,
    required this.kind,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String kind;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text(kind),
      dense: true,
      trailing: onTap == null ? null : const Icon(Icons.swap_horiz),
      onTap: onTap,
    );
  }
}

class _Attendees extends ConsumerWidget {
  const _Attendees({required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Same self-resolution as the timeline/agenda styling: flagged row,
    // then account-email match, so pre-flag rows keep their response chips.
    final strings = SyncParityStrings.of(context);
    final accounts = ref.watch(googleAccountsProvider);
    final active = ref.watch(googleAccountProvider);
    final emails = active == null ? accounts : [active, ...accounts];
    final atts =
        ref.watch(attendeesForEventProvider(eventId)).value ??
        const <EventAttendee>[];
    if (atts.isEmpty) return const SizedBox.shrink();
    final self = EventRepository.resolveSelf(atts, emails);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in atts)
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Row(
              children: [
                Flexible(child: Text(a.email, overflow: TextOverflow.ellipsis)),
                if (a.isSelf) ...[
                  const SizedBox(width: 8),
                  Text(strings.syncParityYou),
                ],
              ],
            ),
            trailing: Text(a.rsvp ?? ''),
          ),
        if (self != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('My response:'),
                for (final (value, label) in const [
                  ('accepted', 'Yes'),
                  ('tentative', 'Maybe'),
                  ('declined', 'No'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: (self.rsvp ?? '') == value,
                    onSelected: (_) => _respond(context, ref, self, value),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _respond(
    BuildContext context,
    WidgetRef ref,
    EventAttendee self,
    String rsvp,
  ) async {
    // Capture the container before the await so agenda/timeline styling is
    // invalidated even if the sheet closes while the write is in flight.
    final container = ProviderScope.containerOf(context, listen: false);
    await ref.read(eventRepositoryProvider).setRsvp(self.id, rsvp);
    // Agenda/timeline styling also depends on the resolved self RSVP.
    container.invalidate(selfRsvpForEventProvider(eventId));
    if (!context.mounted) return;
    AppFeedback.tap();
    showAppSnackBar(
      context,
      'RSVP: $rsvp',
      icon: Icons.event_available_outlined,
    );
  }
}

class _LinkedNotes extends ConsumerWidget {
  const _LinkedNotes({required this.eventId, this.excludeNoteId});

  final String eventId;
  final String? excludeNoteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linked =
        ref.watch(eventNotesProvider(eventId)).value ?? const <Note>[];
    // The canonical description note is rendered as the event description.
    final notes = excludeNoteId == null
        ? linked
        : linked.where((n) => n.id != excludeNoteId).toList();
    if (notes.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final n in notes)
          ListTile(
            leading: const Icon(Icons.sticky_note_2_outlined),
            title: Text(n.title.isEmpty ? '(untitled)' : n.title),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NoteEditorScreen(noteId: n.id),
                ),
              );
            },
          ),
      ],
    );
  }
}

String _when(BuildContext context, Event e) {
  if (e.isAllDay) {
    if (e.startDate == null) return '';
    try {
      return DeviceDateFormat.yMMMd(context)
          .format(DateTime.parse(e.startDate!));
    } catch (_) {
      return e.startDate!;
    }
  }
  final s = e.startUtc == null
      ? '?'
      : DeviceDateFormat.yMMMd(context).add_Hm().format(
          DateTime.fromMillisecondsSinceEpoch(
            e.startUtc!,
            isUtc: true,
          ).toLocal(),
        );
  final en = e.endUtc == null
      ? ''
      : ' - ${DeviceDateFormat.hm(context).format(DateTime.fromMillisecondsSinceEpoch(e.endUtc!, isUtc: true).toLocal())}';
  return '$s$en';
}

/// Reminders, imported categories and online-meeting kind for an event.
/// All values are read from local columns; nothing here writes or logs PII.
class _EventParityMetadata extends StatelessWidget {
  const _EventParityMetadata({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final strings = SyncParityStrings.of(context);
    final reminders = eventReminderOffsets(event);
    final categories = eventCategoriesOf(event);
    final online = _onlineLabel(event, strings);
    if (reminders.isEmpty && categories.isEmpty && online == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reminders.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Icon(Icons.alarm_outlined, size: 18),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final minutes in reminders)
                        Chip(
                          key: ValueKey('event-reminder-$minutes'),
                          label: Text(
                            strings.syncParityReminderMinutes(minutes),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          if (categories.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Icon(Icons.label_outline, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final category in categories)
                          Chip(
                            key: ValueKey('event-category-$category'),
                            label: Text(category),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (online != null)
            ListTile(
              key: const ValueKey('event-online-kind'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.videocam_outlined),
              title: Text(online),
            ),
        ],
      ),
    );
  }

  String? _onlineLabel(Event event, SyncParityStrings strings) {
    if (event.meetUrl == null || event.meetUrl!.trim().isEmpty) return null;
    final raw = event.conferenceJson ?? '';
    final teams =
        raw.toLowerCase().contains('teams') ||
        raw.toLowerCase().contains('skype');
    return teams
        ? strings.syncParityTeamsMeeting
        : strings.syncParityGoogleMeet;
  }
}

/// Read-only remote attachment rows. The bytes stay with the provider; only
/// metadata is stored locally, so opening uses the provider URL if present.
class _EventAttachments extends ConsumerWidget {
  const _EventAttachments({required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = SyncParityStrings.of(context);
    final db = ref.watch(appDatabaseProvider);
    return StreamBuilder<List<EventAttachment>>(
      stream: db
          .select(db.eventAttachments)
          .watch()
          .map((rows) => rows.where((r) => r.eventId == eventId).toList()),
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <EventAttachment>[];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  const Icon(Icons.attach_file, size: 18),
                  const SizedBox(width: 8),
                  Text('${strings.syncParityAttachments} (${items.length})'),
                ],
              ),
            ),
            for (final a in items)
              ListTile(
                key: ValueKey('event-attachment-${a.id}'),
                dense: true,
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: Text(
                  a.name ?? a.remoteId ?? strings.syncParityAttachments,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(a.provider ?? ''),
                trailing: const Icon(Icons.open_in_new),
                onTap: a.url == null || a.url!.isEmpty
                    ? null
                    : () => _open(context, a.url!),
              ),
          ],
        );
      },
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    final strings = SyncParityStrings.of(context);
    final ok = await SystemLauncher.openUrl(url);
    if (!context.mounted) return;
    if (!ok) {
      showAppSnackBar(
        context,
        strings.syncParityOpenFailed,
        icon: Icons.error_outline,
      );
      return;
    }
    showAppSnackBar(
      context,
      strings.syncParityOpenAttachment,
      icon: Icons.open_in_new,
    );
  }
}
