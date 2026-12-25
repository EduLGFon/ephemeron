// Month grid with per-day event rows and the selected-day agenda below.
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/time.dart';
import '../../../core/ui/empty_state.dart';
import '../../../data/drift/app_database.dart';
import '../../../domain/habits/habit_calendar_entry.dart';
import '../application/calendar_providers.dart';
import '../application/calendar_state.dart';
import 'agenda_event_tile.dart';
import 'calendar_error_banner.dart';
import '../../quick_add/presentation/open_quick_add.dart';
import '../../quick_add/application/quick_add_draft.dart' show QuickAddKind;
import 'google_calendar_colors.dart';
import 'habit_calendar_marker.dart';
import 'timeline/timeline_utils.dart';

part 'month_view/month_agenda.dart';
part 'month_view/month_grid.dart';

class MonthView extends ConsumerStatefulWidget {
  const MonthView({super.key});

  @override
  ConsumerState<MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends ConsumerState<MonthView> {
  late final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final window = ref.watch(calendarStateProvider);
    final range = ref.watch(calendarCacheRangeProvider);
    final built = ref.watch(calendarBuiltRangeProvider);
    final ready = built == range;
    // Wait for CalendarScreen to materialize the range before subscribing,
    // so cells never mix rows from the previous and the new range.
    final showHabits = ref.watch(showHabitsInAllDayViewsProvider);
    final occAsync = ready ? ref.watch(windowOccurrencesProvider(range)) : null;
    final habitAsync = ready && showHabits
        ? ref.watch(calendarHabitEntriesProvider(range))
        : null;
    final errored =
        (occAsync?.hasError ?? false) ||
        (showHabits && (habitAsync?.hasError ?? false));
    final loading =
        !ready ||
        occAsync == null ||
        occAsync.isLoading ||
        (showHabits && (habitAsync == null || habitAsync.isLoading));
    final occurrences = occAsync?.value ?? const <OccurrenceCacheData>[];
    final habitEntries = showHabits
        ? (habitAsync?.value ?? const <HabitCalendarEntry>[])
        : const <HabitCalendarEntry>[];
    final habitsByDay = <String, List<HabitCalendarEntry>>{};
    for (final h in habitEntries) {
      habitsByDay.putIfAbsent(h.dayKey, () => []).add(h);
    }
    final anchor = window.anchor;
    final selectedDay = DateTime(anchor.year, anchor.month, anchor.day);
    final first = DateTime(anchor.year, anchor.month, 1);
    final lead = (first.weekday - window.weekStart + 7) % 7;
    final start = first.subtract(Duration(days: lead));
    final days = List.generate(42, (i) => start.add(Duration(days: i)));

    final byDay = <String, List<OccurrenceCacheData>>{};
    for (final o in occurrences) {
      byDay.putIfAbsent(o.dayKey, () => []).add(o);
    }
    for (final list in byDay.values) {
      list.sort((a, b) {
        final allDayA = timelineIsAllDay(a) ? 0 : 1;
        final allDayB = timelineIsAllDay(b) ? 0 : 1;
        if (allDayA != allDayB) return allDayA.compareTo(allDayB);
        return a.startUtc.compareTo(b.startUtc);
      });
    }

    final todayKey = dateKey(DateTime.now());
    final selectedKey = dateKey(selectedDay);
    final selectedOccs = byDay[selectedKey] ?? const <OccurrenceCacheData>[];
    final selectedHabits =
        habitsByDay[selectedKey] ?? const <HabitCalendarEntry>[];

    return LayoutBuilder(
      builder: (context, cons) {
        final viewportHeight = cons.maxHeight.isFinite ? cons.maxHeight : 600.0;
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height: viewportHeight,
                child: Column(
                  children: [
                    if (errored)
                      CalendarErrorBanner(
                        onRetry: () {
                          ref.invalidate(windowOccurrencesProvider(range));
                          ref.invalidate(calendarHabitEntriesProvider(range));
                        },
                      )
                    else if (loading)
                      const LinearProgressIndicator(minHeight: 2),
                    _WeekdayHeader(weekStart: window.weekStart),
                    for (var week = 0; week < 6; week++)
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var dow = 0; dow < 7; dow++)
                              Expanded(
                                key: Key(
                                  'month-day-${dateKey(days[week * 7 + dow])}',
                                ),
                                child: _MonthDayCell(
                                  day: days[week * 7 + dow],
                                  inMonth:
                                      days[week * 7 + dow].month ==
                                      anchor.month,
                                  selected:
                                      dateKey(days[week * 7 + dow]) ==
                                      selectedKey,
                                  isPastDay:
                                      dateKey(days[week * 7 + dow])
                                          .compareTo(todayKey) <
                                      0,
                                  occurrences:
                                      byDay[dateKey(days[week * 7 + dow])] ??
                                      const <OccurrenceCacheData>[],
                                  habits:
                                      habitsByDay[dateKey(
                                        days[week * 7 + dow],
                                      )] ??
                                      const <HabitCalendarEntry>[],
                                  countsPending: loading || errored,
                                  onTap: () => ref
                                      .read(calendarStateProvider.notifier)
                                      .goTo(days[week * 7 + dow]),
                                  // Quick-create a timed event at 09:00;
                                  // tap and double-tap keep their behavior.
                                  onLongPress: () {
                                    final day = days[week * 7 + dow];
                                    openQuickAddEventCreateContext(
                                      context,
                                      initialDate: day,
                                      initialStart: DateTime(
                                        day.year,
                                        day.month,
                                        day.day,
                                        9,
                                      ),
                                      initialEnd: DateTime(
                                        day.year,
                                        day.month,
                                        day.day,
                                        10,
                                      ),
                                    );
                                  },
                                  onDoubleTap: () {
                                    final notifier = ref.read(
                                      calendarStateProvider.notifier,
                                    );
                                    final target = days[week * 7 + dow];
                                    notifier.setView(
                                      CalendarViewKind.multiDay,
                                      dayCount: 7,
                                    );
                                    notifier.goTo(
                                      target.subtract(const Duration(days: 3)),
                                    );
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _AgendaHeader(
                day: selectedDay,
                // A pending or failed range has no final count yet.
                count: loading || errored
                    ? null
                    : selectedOccs.length + selectedHabits.length,
              ),
            ),
            // Never claim the day is empty until the range is built and both
            // streams emitted data; a failed range keeps the error banner only.
            if (!errored) ...[
              if (loading)
                const SliverToBoxAdapter(child: _AgendaLoading())
              else if (selectedOccs.isEmpty && selectedHabits.isEmpty)
                SliverToBoxAdapter(child: _EmptyAgenda(day: selectedDay))
              else ...[
                if (selectedHabits.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final h in selectedHabits)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: HabitCalendarMarker(entry: h),
                            ),
                        ],
                      ),
                    ),
                  ),
                SliverList.builder(
                  itemCount: selectedOccs.length,
                  itemBuilder: (ctx, i) {
                    final o = selectedOccs[i];
                    return AgendaEventTile(
                      key: ValueKey('month-agenda-${o.eventId}'),
                      occurrence: o,
                      onTap: () {
                        if (o.sourceType == 'task') {
                          openQuickAddDetailContext(
                            context,
                            kind: QuickAddKind.task,
                            entityId: o.eventId,
                            occurrenceStartMs: () {
                              final p = o.dayKey.split('-');
                              return DateTime.utc(
                                int.parse(p[0]),
                                int.parse(p[1]),
                                int.parse(p[2]),
                              ).millisecondsSinceEpoch;
                            }(),
                          );
                        } else {
                          openQuickAddDetailContext(
                            context,
                            kind: QuickAddKind.event,
                            entityId: o.eventId,
                            occurrenceStartMs: o.startUtc,
                          );
                        }
                      },
                    );
                  },
                ),
              ],
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        );
      },
    );
  }
}
