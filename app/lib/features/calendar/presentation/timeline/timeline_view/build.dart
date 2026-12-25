part of '../timeline_view.dart';

extension _TimelineViewBuild on _TimelineViewState {
  Widget _buildTimeline(BuildContext context) {
    final range = ref.watch(calendarCacheRangeProvider);
    final built = ref.watch(calendarBuiltRangeProvider);
    final ready = built == range;
    // Subscribe only after CalendarScreen materializes this range, so the
    // first frame of a range never shows a partial pre-rebuild snapshot.
    final occAsync = ready ? ref.watch(windowOccurrencesProvider(range)) : null;
    final habitAsync = ready
        ? ref.watch(calendarHabitEntriesProvider(range))
        : null;
    final errored =
        (occAsync?.hasError ?? false) || (habitAsync?.hasError ?? false);
    final loading =
        !ready ||
        occAsync == null ||
        occAsync.isLoading ||
        habitAsync == null ||
        habitAsync.isLoading;
    final showAllDayHabits = ref.watch(showHabitsInAllDayViewsProvider);
    final occs = occAsync?.value ?? const <OccurrenceCacheData>[];
    final habitEntries = habitAsync?.value ?? const <HabitCalendarEntry>[];
    final stripAnchor = timelineStripAnchor(widget.anchor);
    final stripCount = timelineStripCount(widget.dayCount);
    final timed = <OccurrenceCacheData>[];
    final allDay = <OccurrenceCacheData>[];
    for (final o in occs) {
      if (!timelineIsVisibleDay(stripAnchor, stripCount, o.dayKey)) {
        continue;
      }
      if (timelineIsAllDay(o)) {
        allDay.add(o);
      } else {
        timed.add(o);
      }
    }
    final timedHabits = <HabitCalendarEntry>[];
    final allDayHabits = <HabitCalendarEntry>[];
    for (final h in habitEntries) {
      if (!timelineIsVisibleDay(stripAnchor, stripCount, h.dayKey)) continue;
      if (h.isTimed) {
        timedHabits.add(h);
      } else if (showAllDayHabits) {
        allDayHabits.add(h);
      }
    }
    timedHabits.sort((a, b) {
      final byTime = a.timeMinutes!.compareTo(b.timeMinutes!);
      if (byTime != 0) return byTime;
      final byName = a.habitName.compareTo(b.habitName);
      if (byName != 0) return byName;
      return a.habitId.compareTo(b.habitId);
    });

    return Focus(
      autofocus: true,
      onKeyEvent: onTimelineKeyEvent,
      child: Listener(
        onPointerDown: onTimelinePointerDown,
        onPointerMove: onTimelinePointerMove,
        onPointerUp: onTimelinePointerEnd,
        onPointerCancel: onTimelinePointerEnd,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: onSwipeStart,
          onHorizontalDragUpdate: onSwipeUpdate,
          onHorizontalDragEnd: onSwipeEnd,
          onHorizontalDragCancel: onSwipeCancel,
          child: Column(
            children: [
              TimelineDayHeader(
                anchor: widget.anchor,
                dayCount: widget.dayCount,
                gutterWidth: timelineGutterWidth,
                swipeOffset: swipeOffset,
                onDayTap: widget.dayCount == 7
                    ? (day) {
                        final notifier = ref.read(
                          calendarStateProvider.notifier,
                        );
                        notifier.setView(CalendarViewKind.day);
                        notifier.goTo(day);
                      }
                    : null,
              ),
              if (errored)
                CalendarErrorBanner(
                  onRetry: () {
                    ref.invalidate(windowOccurrencesProvider(range));
                    ref.invalidate(calendarHabitEntriesProvider(range));
                  },
                )
              else if (loading)
                const LinearProgressIndicator(minHeight: 2),
              TimelineAllDayStrip(
                occs: allDay,
                habits: allDayHabits,
                anchor: widget.anchor,
                dayCount: widget.dayCount,
                gutterWidth: timelineGutterWidth,
                swipeOffset: swipeOffset,
                onEmptyTap: (day) => openQuickAddEventCreateContext(
                  context,
                  initialDate: day,
                  initialAllDay: true,
                ),
                onTap: (o) {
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
              ),
              Expanded(
                // Inset the whole grid (gutter, painter and blocks together)
                // so the centred 00:00 label clears the all-day strip. The
                // lost height is added back below so auto-scale is unchanged.
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: timelineHourLabelCenterOffset,
                  ),
                  child: _buildGrid(
                    context,
                    timed: timed,
                    timedHabits: timedHabits,
                    stripAnchor: stripAnchor,
                    stripCount: stripCount,
                    // Keep the hour scale identical to the pre-strip layout
                    // while the always-visible strip is empty. The grid inset
                    // above removes 7dp from the layout height, so add it back.
                    autoScaleExtraHeight:
                        (allDay.isEmpty && allDayHabits.isEmpty
                            ? timelineAllDayStripMinTapHeight
                            : 0) +
                        timelineHourLabelCenterOffset,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
