// Countdown detail/action pane rendered inside the FAB pill in detail mode.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/db/db_provider.dart';
import '../../../../core/time/device_date_format.dart';
import '../../../../core/ui/app_feedback.dart';
import '../../../../data/drift/app_database.dart';
import '../../../../domain/alarms/alarm_preset.dart';
import '../../../countdowns/application/countdowns_providers.dart';
import '../../../countdowns/presentation/countdown_formatters.dart';
import '../../../sync/application/pending_operations.dart';
import '../../application/quick_add_controller.dart';
import '../../application/quick_add_draft.dart' show QuickAddKind;
import '../open_quick_add.dart';

class CountdownDetailPane extends ConsumerWidget {
  const CountdownDetailPane({
    super.key,
    required this.countdownId,
    required this.onEdit,
    required this.onClose,
  });

  final String countdownId;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(appDatabaseProvider);
    final stream = (db.select(
      db.countdowns,
    )..where((c) => c.id.equals(countdownId))).watchSingleOrNull();
    final now = ref.watch(quickAddClockProvider)();

    return StreamBuilder<Countdown?>(
      stream: stream,
      builder: (context, snap) {
        final countdown = snap.data;
        if (countdown == null || countdown.deletedAt != null) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Countdown not found')),
          );
        }
        return _CountdownDetailBody(
          countdown: countdown,
          now: now,
          onEdit: onEdit,
          onClose: onClose,
        );
      },
    );
  }
}

class _CountdownDetailBody extends ConsumerWidget {
  const _CountdownDetailBody({
    required this.countdown,
    required this.now,
    required this.onEdit,
    required this.onClose,
  });

  final Countdown countdown;
  final DateTime now;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final schedule = countdownSchedule(
      targetDate: countdown.targetDate,
      yearlyRepeat: countdown.yearlyRepeat,
      today: now,
    );
    final relative = schedule == null
        ? 'No date set'
        : countdownRelativeLabel(schedule.days);
    final dateLabel = schedule == null
        ? null
        : DeviceDateFormat.yMMMd(context).format(schedule.next);
    final notes = (countdown.notes ?? '').trim();
    final alertTime = _alertTime(countdown.alertTimeMin ?? 540);
    final alertOffset = countdown.alertOffsetDays ?? 3;
    final alertLabel =
        'Alert ${_offsetLabel(alertOffset)} at ${DeviceDateFormat.time(context, DateTime(2000, 1, 1, alertTime.$1, alertTime.$2))}';
    final preset = parseAlarmPreset(countdown.alarmPreset);
    final linkedType = countdown.linkedType;
    final linkedId = countdown.linkedId;
    final linkedKind = _linkedKind(linkedType);
    final showAge = countdown.yearlyRepeat || countdown.showAge;

    return SingleChildScrollView(
      key: const ValueKey<String>('countdown-detail-pane'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              children: [
                IconButton(icon: const Icon(Icons.close), onPressed: onClose),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.edit),
                  label: const Text('Edit'),
                  onPressed: onEdit,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  countdown.title,
                  key: const ValueKey<String>('countdown-detail-title'),
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  relative,
                  key: const ValueKey<String>('countdown-detail-relative'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: scheme.primary,
                  ),
                ),
                if (dateLabel != null)
                  Text(dateLabel, style: theme.textTheme.bodyMedium),
                if (preset != null && preset != AlarmPreset.notification) ...[
                  const SizedBox(height: 2),
                  Text(preset.title, style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 2),
                Text(alertLabel, style: theme.textTheme.bodySmall),
                if (countdown.yearlyRepeat || countdown.showAge) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (countdown.yearlyRepeat)
                        const Chip(
                          avatar: Icon(Icons.repeat, size: 16),
                          label: Text('Yearly'),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (countdown.yearlyRepeat &&
                          countdown.showAge &&
                          schedule != null)
                        _ageChip(context, countdown, schedule.next),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (notes.isNotEmpty) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.notes_outlined, size: 18),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(notes, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          ],
          const Divider(height: 1),
          if (linkedKind != null && linkedId != null)
            _LinkedTargetTile(
              kind: linkedKind,
              id: linkedId,
              label: countdownLinkedTypeLabel(linkedType) ?? linkedType!,
            ),
          SwitchListTile(
            key: const ValueKey<String>('countdown-detail-yearly'),
            secondary: const Icon(Icons.repeat),
            title: const Text('Repeat yearly'),
            value: countdown.yearlyRepeat,
            onChanged: (value) => _toggle(ref, yearlyRepeat: value),
          ),
          if (showAge)
            SwitchListTile(
              key: const ValueKey<String>('countdown-detail-show-age'),
              secondary: const Icon(Icons.cake_outlined),
              title: const Text('Show age'),
              value: countdown.showAge,
              onChanged: (value) => _toggle(ref, showAge: value),
            ),
          ListTile(
            key: const ValueKey<String>('countdown-detail-delete'),
            leading: Icon(Icons.delete_outline, color: scheme.error),
            title: Text('Delete', style: TextStyle(color: scheme.error)),
            onTap: () async {
              final pending = ref.read(pendingOperationsProvider);
              final opId = await pending.scheduleCountdownDelete(countdown.id);
              AppFeedback.warning();
              onClose();
              if (!context.mounted) return;
              showUndoSnackBar(
                context,
                'Countdown deleted.',
                onUndo: () => pending.cancel(opId),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _ageChip(BuildContext context, Countdown countdown, DateTime next) {
    final birth = parseCountdownDate(countdown.targetDate);
    if (birth == null) return const SizedBox.shrink();
    return Chip(
      avatar: const Icon(Icons.cake_outlined, size: 16),
      label: Text('Turns ${next.year - birth.year}'),
      visualDensity: VisualDensity.compact,
    );
  }

  Future<void> _toggle(
    WidgetRef ref, {
    bool? yearlyRepeat,
    bool? showAge,
  }) async {
    AppFeedback.tap();
    await ref
        .read(countdownRepositoryProvider)
        .updateCountdown(
          countdown.id,
          yearlyRepeat: yearlyRepeat,
          showAge: showAge,
        );
  }
}

class _LinkedTargetTile extends ConsumerStatefulWidget {
  const _LinkedTargetTile({
    required this.kind,
    required this.id,
    required this.label,
  });

  final QuickAddKind kind;
  final String id;
  final String label;

  @override
  ConsumerState<_LinkedTargetTile> createState() => _LinkedTargetTileState();
}

class _LinkedTargetTileState extends ConsumerState<_LinkedTargetTile> {
  Future<_LinkedTarget?>? _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant _LinkedTargetTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind || oldWidget.id != widget.id) {
      _future = _load();
    }
  }

  Future<_LinkedTarget?> _load() async {
    final db = ref.read(appDatabaseProvider);
    switch (widget.kind) {
      case QuickAddKind.task:
        final row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals(widget.id))).getSingleOrNull();
        if (row == null || row.deletedAt != null) return null;
        return _LinkedTarget(
          title: row.title.trim().isEmpty ? '(untitled)' : row.title,
          icon: Icons.checklist_outlined,
        );
      case QuickAddKind.habit:
        final row = await (db.select(
          db.habits,
        )..where((h) => h.id.equals(widget.id))).getSingleOrNull();
        if (row == null || row.deletedAt != null) return null;
        return _LinkedTarget(title: row.name, icon: Icons.repeat_outlined);
      case QuickAddKind.event:
        final row = await (db.select(
          db.events,
        )..where((e) => e.id.equals(widget.id))).getSingleOrNull();
        if (row == null || row.deletedAt != null) return null;
        return _LinkedTarget(
          title: row.title.trim().isEmpty ? '(no title)' : row.title,
          icon: Icons.event_outlined,
        );
      case QuickAddKind.note:
      case QuickAddKind.countdown:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_LinkedTarget?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final target = snap.data;
        if (target == null) {
          return ListTile(
            key: const ValueKey<String>('countdown-detail-link-missing'),
            enabled: false,
            leading: const Icon(Icons.link_off),
            title: Text('Linked ${widget.label.toLowerCase()} not found'),
          );
        }
        return ListTile(
          key: const ValueKey<String>('countdown-detail-link'),
          leading: Icon(target.icon),
          title: Text(
            target.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('Linked ${widget.label.toLowerCase()}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openQuickAddDetailContext(
            context,
            kind: widget.kind,
            entityId: widget.id,
          ),
        );
      },
    );
  }
}

class _LinkedTarget {
  const _LinkedTarget({required this.title, required this.icon});

  final String title;
  final IconData icon;
}

QuickAddKind? _linkedKind(String? type) {
  return switch (type) {
    'event' => QuickAddKind.event,
    'task' => QuickAddKind.task,
    'habit' => QuickAddKind.habit,
    _ => null,
  };
}

(int, int) _alertTime(int minutes) => (minutes ~/ 60, minutes % 60);

String _offsetLabel(int days) {
  if (days == 0) return 'on the day';
  if (days == 1) return '1 day before';
  return '$days days before';
}
