// Event link options for the FAB countdown pane.
//
// Countdown links are local and accept event/task/habit ids. Occurrence rows
// are read from the calendar window around the injected clock so the picker
// stays deterministic in tests and needs no network access.
import 'package:ephemeron/data/drift/app_database.dart'
    show OccurrenceCacheData;
import 'package:ephemeron/features/calendar/application/calendar_providers.dart'
    show occurrenceRepositoryProvider;
import 'package:ephemeron/features/calendar/application/calendar_state.dart'
    show CalendarRange;
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart'
    show quickAddClockProvider;
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Occurrences offered by the event segment of the countdown link picker.
final countdownLinkEventsProvider = StreamProvider<List<OccurrenceCacheData>>((
  ref,
) {
  final now = ref.watch(quickAddClockProvider)();
  final range = CalendarRange(
    fromUtc: now.subtract(const Duration(days: 365)),
    toUtc: now.add(const Duration(days: 365)),
  );
  return ref
      .watch(occurrenceRepositoryProvider)
      .watchWindow(range.fromUtc, range.toUtc);
});

/// Localized label for a stored countdown link type.
String countdownLinkLabel(AppLocalizations l10n, String? type) =>
    switch (type) {
      'event' => l10n.fabTypeEvent,
      'task' => l10n.fabTypeTask,
      'habit' => l10n.fabTypeHabit,
      _ => l10n.fabNone,
    };

/// Display label for an occurrence in the event link list.
String countdownEventLabel(OccurrenceCacheData occurrence) {
  final title = occurrence.title?.trim();
  return (title == null || title.isEmpty) ? occurrence.eventId : title;
}
