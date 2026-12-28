// Countdowns screen: grouped upcoming/passed/no-date grid, responsive cards,
// editor, and delete with the standard six-second undo window.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/components/app_headers.dart';
import '../../../core/design/components/app_page.dart';
import '../../../core/design/components/app_states.dart';
import '../../../core/design/tokens.dart';
import '../../../core/time/device_date_format.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_motion.dart';

import '../../../data/drift/app_database.dart';
import '../../sync/application/pending_operations.dart';
import '../application/countdowns_providers.dart';
import '../../quick_add/presentation/open_quick_add.dart';
import 'countdown_formatters.dart';
import 'countdown_widgets.dart';
import 'countdowns_strings.dart';

export 'countdown_formatters.dart'
    show countdownDayBadge, countdownRelativeLabel;

class CountdownsScreen extends ConsumerWidget {
  const CountdownsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = CountdownsStrings.of(context);
    final countdownsAsync = ref.watch(countdownsProvider);
    final pending = ref.watch(pendingOperationsProvider);
    return AppPage(
      header: AppPageHeader(
        title: Text(strings.title),
        actions: const <Widget>[],
        subtitle: countdownsAsync.maybeWhen(
          data: (items) =>
              items.isEmpty ? null : Text(strings.count(items.length)),
          orElse: () => null,
        ),
      ),
      child: countdownsAsync.when(
        loading: () => const AppSkeletonList(rows: 5),
        error: (_, _) => AppErrorState(
          title: strings.loadError,
          onRetry: () => ref.invalidate(countdownsProvider),
        ),
        data: (countdowns) {
          if (countdowns.isEmpty) {
            return AppEmptyState(
              icon: Icons.hourglass_bottom_outlined,
              title: strings.emptyTitle,
              message: strings.emptyMessage,
              actionLabel: strings.addAction,
              onAction: () => openQuickAddCountdownCreateContext(context),
            );
          }
          return _CountdownGrid(
            countdowns: countdowns,
            strings: strings,
            onDelete: (countdown) =>
                _delete(context, pending, strings, countdown),
          );
        },
      ),
    );
  }

  Future<void> _delete(
    BuildContext context,
    PendingOperations pending,
    CountdownsStrings strings,
    Countdown countdown,
  ) async {
    final opId = await pending.scheduleCountdownDelete(countdown.id);
    if (!context.mounted) return;
    showUndoSnackBar(
      context,
      strings.deletedMessage,
      onUndo: () => pending.cancel(opId),
    );
  }
}

class _DatedCountdown {
  const _DatedCountdown({
    required this.countdown,
    required this.next,
    required this.days,
  });

  final Countdown countdown;
  final DateTime next;
  final int days;
}

class _CountdownGrid extends StatefulWidget {
  const _CountdownGrid({
    required this.countdowns,
    required this.strings,
    required this.onDelete,
  });

  final List<Countdown> countdowns;
  final CountdownsStrings strings;
  final ValueChanged<Countdown> onDelete;

  @override
  State<_CountdownGrid> createState() => _CountdownGridState();
}

class _CountdownGridState extends State<_CountdownGrid> {
  final Set<String> _fadingIds = <String>{};
  final Set<String> _deletedIds = <String>{};
  final Map<String, Timer> _deleteTimers = <String, Timer>{};

  @override
  void didUpdateWidget(covariant _CountdownGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Once the provider no longer includes a deleted id, forget it.
    final live = widget.countdowns.map((c) => c.id).toSet();
    for (final id in _fadingIds.where((id) => !live.contains(id)).toList()) {
      _deleteTimers.remove(id)?.cancel();
    }
    _deletedIds.removeWhere((id) => !live.contains(id));
    _fadingIds.removeWhere((id) => !live.contains(id));
  }

  @override
  void dispose() {
    for (final timer in _deleteTimers.values) {
      timer.cancel();
    }
    _deleteTimers.clear();
    // Never drop a confirmed delete just because the grid unmounted mid-fade.
    for (final countdown in widget.countdowns) {
      if (_fadingIds.contains(countdown.id)) {
        widget.onDelete(countdown);
      }
    }
    super.dispose();
  }

  void _handleDelete(Countdown countdown) {
    if (_fadingIds.contains(countdown.id)) return;
    setState(() => _fadingIds.add(countdown.id));
    final duration = AppMotion.duration(context, DsMotion.normal);
    if (duration == Duration.zero) {
      _commitDelete(countdown);
      return;
    }
    _deleteTimers[countdown.id] = Timer(duration, () {
      _deleteTimers.remove(countdown.id);
      if (mounted) _commitDelete(countdown);
    });
  }

  void _commitDelete(Countdown countdown) {
    if (!mounted) return;
    if (_deletedIds.contains(countdown.id)) return;
    setState(() {
      _fadingIds.remove(countdown.id);
      _deletedIds.add(countdown.id);
    });
    widget.onDelete(countdown);
  }

  @override
  Widget build(BuildContext context) {
    final countdowns = widget.countdowns
        .where((c) => !_deletedIds.contains(c.id))
        .toList(growable: false);
    final strings = widget.strings;
    final today = DateTime.now();
    final dated = <_DatedCountdown>[];
    final undated = <Countdown>[];
    for (final countdown in countdowns) {
      final schedule = countdownSchedule(
        targetDate: countdown.targetDate,
        yearlyRepeat: countdown.yearlyRepeat,
        today: today,
      );
      if (schedule == null) {
        undated.add(countdown);
      } else {
        dated.add(
          _DatedCountdown(
            countdown: countdown,
            next: schedule.next,
            days: schedule.days,
          ),
        );
      }
    }
    dated.sort((a, b) => a.days.compareTo(b.days));
    final upcoming = dated.where((item) => item.days >= 0).toList();
    final passed = dated.where((item) => item.days < 0).toList();
    final slivers = <Widget>[];
    void addGroup({
      required String title,
      required int count,
      required bool noDate,
      required Widget Function(int index) cellBuilder,
    }) {
      if (count == 0) return;
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: DsSpace.x12),
            child: SectionTitle(title: title, count: count),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.only(bottom: DsSpace.x12),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisExtent: countdownCardExtent(context, noDate: noDate),
              crossAxisSpacing: DsSpace.x12,
              mainAxisSpacing: DsSpace.x12,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => cellBuilder(index),
              childCount: count,
            ),
          ),
        ),
      );
    }

    addGroup(
      title: strings.upcoming,
      count: upcoming.length,
      noDate: false,
      cellBuilder: (index) => _datedCell(context, upcoming[index], false),
    );
    addGroup(
      title: strings.passed,
      count: passed.length,
      noDate: false,
      cellBuilder: (index) => _datedCell(context, passed[index], true),
    );
    addGroup(
      title: strings.noDate,
      count: undated.length,
      noDate: true,
      cellBuilder: (index) {
        final countdown = undated[index];
        return _wrapCell(
          countdown,
          CountdownCardCell(
            title: countdown.title,
            strings: strings,
            onTap: _fadingIds.contains(countdown.id)
                ? null
                : () => openQuickAddCountdownDetailContext(
                    context,
                    countdownId: countdown.id,
                  ),
            onAction: _fadingIds.contains(countdown.id)
                ? null
                : (action) => _onAction(context, action, countdown),
          ),
        );
      },
    );
    return CustomScrollView(
      slivers: [
        ...slivers,
        const SliverToBoxAdapter(child: SizedBox(height: DsSpace.x48 * 2)),
      ],
    );
  }

  Widget _datedCell(BuildContext context, _DatedCountdown item, bool passed) {
    final countdown = item.countdown;
    final strings = widget.strings;
    final fading = _fadingIds.contains(countdown.id);
    return _wrapCell(
      countdown,
      CountdownCardCell(
        title: countdown.title,
        strings: strings,
        days: passed ? item.days.abs() : item.days,
        dateLabel: _dateLabel(context, item, passed: passed),
        yearly: countdown.yearlyRepeat,
        onTap: fading
            ? null
            : () => openQuickAddCountdownDetailContext(
                context,
                countdownId: countdown.id,
              ),
        onAction: fading
            ? null
            : (action) => _onAction(context, action, countdown),
      ),
    );
  }

  Widget _wrapCell(Countdown countdown, Widget child) {
    final fading = _fadingIds.contains(countdown.id);
    final duration = AppMotion.duration(context, DsMotion.normal);
    final body = AnimatedOpacity(
      opacity: fading ? 0 : 1,
      duration: duration,
      curve: DsMotion.decelerate,
      child: IgnorePointer(ignoring: fading, child: child),
    );
    return KeyedSubtree(
      key: ValueKey<String>('countdown-cell-${countdown.id}'),
      child: AppAnimatedSwitcher(
        duration: DsMotion.normal,
        child: KeyedSubtree(key: ValueKey<String>(countdown.id), child: body),
      ),
    );
  }

  String _dateLabel(
    BuildContext context,
    _DatedCountdown item, {
    required bool passed,
  }) {
    final countdown = item.countdown;
    final strings = widget.strings;
    final parts = <String>[];
    if (passed) parts.add(countdownRelativeLabel(item.days));
    if (countdown.yearlyRepeat && countdown.showAge) {
      final birth = parseCountdownDate(countdown.targetDate);
      if (birth != null) {
        parts.add(strings.turnsAge(item.next.year - birth.year));
      }
    }
    final linked = countdownLinkedTypeLabel(countdown.linkedType);
    if (linked != null) parts.add(linked);
    final date = DeviceDateFormat.yMMMd(context).format(item.next);
    return strings.dateLabel(date, parts.isEmpty ? null : parts.join(' · '));
  }

  void _onAction(
    BuildContext context,
    CountdownAction action,
    Countdown countdown,
  ) {
    switch (action) {
      case CountdownAction.edit:
        openQuickAddCountdownEditContext(context, countdownId: countdown.id);
      case CountdownAction.delete:
        _handleDelete(countdown);
    }
  }
}
