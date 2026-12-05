import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/alarms/alarm_preset.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/big_wheel_overlay.dart';
import '../widgets/priority_flags_row.dart';
import '../widgets/setting_tile.dart';
import '../widgets/toggle_tile.dart';
import '../widgets/token_chips_input.dart';
import '../widgets/wheel_items.dart';

class TaskMaximizedSection extends ConsumerWidget {
  const TaskMaximizedSection({super.key, required this.draft});

  final TaskDraft draft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(quickAddControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: DsSpace.x8),
        PriorityFlagsRow(
          value: draft.priority,
          onChanged: (v) => notifier.updateDraft(
            (d) => (d as TaskDraft).copyWith(priority: v),
            userField: FabField.priority,
          ),
          semanticsLabel: l10n.fabPriority,
        ),
        const SizedBox(height: DsSpace.x8),
        SettingTile(
          label: l10n.fabPlan,
          value: _planLabel(context, draft),
          onTap: () => _pickPlan(context, ref, draft),
          trailing: const Icon(Icons.chevron_right),
        ),
        SettingTile(
          label: l10n.fabRepeat,
          value: _repeatLabel(l10n, draft.rrule),
          onTap: () => _pickRepeat(context, ref, draft),
          trailing: const Icon(Icons.chevron_right),
        ),
        ToggleTile(
          label: l10n.fabPinned,
          value: draft.pinned,
          onChanged: (v) =>
              notifier.updateDraft((d) => (d as TaskDraft).copyWith(pinned: v)),
        ),
        SettingTile(
          label: l10n.fabTags,
          value: null,
          trailing: const SizedBox.shrink(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x12),
          child: TokenChipsInput(
            values: draft.tags,
            onChanged: (tags) => notifier.updateDraft(
              (d) => (d as TaskDraft).copyWith(tags: tags),
              userField: FabField.tag,
            ),
            hintText: l10n.fabTags,
            validate: (candidate) {
              final t = candidate.trim().replaceAll('#', '');
              if (t.isEmpty) return l10n.fabTags;
              return null;
            },
          ),
        ),
        const SizedBox(height: DsSpace.x8),
        SettingTile(
          label: l10n.fabSubtaskOf,
          value: _parentLabel(context, ref, draft),
          onTap: () => _pickParent(context, ref, draft),
          trailing: const Icon(Icons.chevron_right),
        ),
        SettingTile(
          label: l10n.fabReminders,
          value: _remindersLabel(l10n, draft.reminderMinutes),
          onTap: () => _pickReminders(context, ref, draft),
          trailing: const Icon(Icons.chevron_right),
        ),
        SettingTile(
          label: l10n.fabAlarmStyle,
          value: draft.alarmPreset.title,
          onTap: () => _pickAlarm(context, ref, draft),
          trailing: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  static String _planLabel(BuildContext context, TaskDraft draft) {
    final l10n = AppLocalizations.of(context);
    final date = draft.plannedDate;
    if (date == null && draft.plannedStartMinute == null) return l10n.fabNone;
    final parts = <String>[];
    if (date != null) {
      parts.add(
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      );
    }
    if (draft.plannedStartMinute != null) {
      parts.add(_fmtMin(draft.plannedStartMinute!));
      if (draft.plannedEndMinute != null) {
        parts.add('- ${_fmtMin(draft.plannedEndMinute!)}');
      }
    }
    return parts.isEmpty ? l10n.fabNone : parts.join(' ');
  }

  static String _fmtMin(int minute) {
    final h = (minute ~/ 60).toString().padLeft(2, '0');
    final m = (minute % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  static String _repeatLabel(AppLocalizations l10n, String? rrule) {
    return switch (rrule) {
      null => l10n.fabNone,
      'FREQ=DAILY' => l10n.fabDailyPreset,
      'FREQ=WEEKDAYS' => l10n.fabWeekdaysPreset,
      'FREQ=WEEKLY' => l10n.streamCaptureRepeatWeekly,
      'FREQ=MONTHLY' => l10n.fabMonth,
      'FREQ=YEARLY' => l10n.fabYearly,
      _ => rrule,
    };
  }

  static String _parentLabel(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) {
    final id = draft.parentId;
    final l10n = AppLocalizations.of(context);
    if (id == null) return l10n.fabNone;
    final tasks = ref.watch(openTasksProvider(null)).value ?? const [];
    for (final t in tasks) {
      if (t.id == id) return t.title.isEmpty ? id : t.title;
    }
    return id;
  }

  static String _remindersLabel(AppLocalizations l10n, List<int> minutes) {
    if (minutes.isEmpty) return l10n.fabNone;
    return minutes.map((m) => _reminderText(l10n, m)).join(', ');
  }

  static String _reminderText(AppLocalizations l10n, int minutes) {
    if (minutes == 0) return l10n.fabNow;
    if (minutes < 60) return '$minutes min';
    if (minutes < 1440) {
      final h = minutes ~/ 60;
      return '+$h h';
    }
    final d = minutes ~/ 1440;
    return '$d ${l10n.fabDays.toLowerCase()}';
  }

  static Future<void> _pickPlan(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final now = ref.read(quickAddClockProvider)();
    final today = DateTime(now.year, now.month, now.day);
    final base = draft.plannedDate ?? draft.dueDate ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 5),
    );
    if (picked == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: (draft.plannedStartMinute ?? 9 * 60) ~/ 60,
        minute: (draft.plannedStartMinute ?? 9 * 60) % 60,
      ),
    );
    if (!context.mounted) return;
    final notifier = ref.read(quickAddControllerProvider.notifier);
    if (time == null) {
      notifier.updateDraft(
        (d) => (d as TaskDraft).copyWith(
          plannedDate: picked,
          plannedStartMinute: null,
          plannedEndMinute: null,
        ),
      );
      return;
    }
    final startMin = time.hour * 60 + time.minute;
    final endTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: ((draft.plannedEndMinute ?? (startMin + 60)) % 1440) ~/ 60,
        minute: ((draft.plannedEndMinute ?? (startMin + 60)) % 1440) % 60,
      ),
    );
    if (!context.mounted) return;
    final endMin = endTime == null
        ? startMin + (draft.durationMin ?? 60)
        : endTime.hour * 60 + endTime.minute;
    notifier.updateDraft(
      (d) => (d as TaskDraft).copyWith(
        plannedDate: picked,
        plannedStartMinute: startMin,
        plannedEndMinute: endMin,
        durationMin: endMin >= startMin ? endMin - startMin : draft.durationMin,
      ),
    );
  }

  static Future<void> _pickRepeat(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    const sentinelNone = '__NONE__';
    const sentinelCustom = '__CUSTOM__';
    final options = <(String, String)>[
      (sentinelNone, l10n.fabNone),
      ('FREQ=DAILY', l10n.fabDailyPreset),
      ('FREQ=WEEKDAYS', l10n.fabWeekdaysPreset),
      ('FREQ=WEEKLY', l10n.streamCaptureRepeatWeekly),
      ('FREQ=MONTHLY', l10n.fabMonth),
      ('FREQ=YEARLY', l10n.fabYearly),
      (sentinelCustom, l10n.fabRepeat),
    ];
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final opt in options)
                ListTile(
                  title: Text(opt.$2),
                  selected: _isRepeatSelected(draft.rrule, opt.$1),
                  onTap: () => Navigator.of(ctx).pop(opt.$1),
                ),
            ],
          ),
        );
      },
    );
    if (selected == null || !context.mounted) return;
    if (selected == sentinelCustom) {
      final controller = TextEditingController(
        text: draft.rrule ?? 'FREQ=WEEKLY',
      );
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.fabRepeat),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(hintText: 'RRULE=...'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
            ),
          ],
        ),
      );
      controller.dispose();
      if (result == null || !context.mounted) return;
      ref
          .read(quickAddControllerProvider.notifier)
          .updateDraft(
            (d) => (d as TaskDraft).copyWith(
              rrule: result.isEmpty ? null : result,
            ),
            userField: FabField.repeat,
          );
      return;
    }
    final rrule = selected == sentinelNone ? null : selected;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(rrule: rrule),
          userField: FabField.repeat,
        );
  }

  static bool _isRepeatSelected(String? rrule, String option) {
    if (option == '__NONE__') return rrule == null;
    if (option == '__CUSTOM__') {
      return rrule != null &&
          !const {
            'FREQ=DAILY',
            'FREQ=WEEKDAYS',
            'FREQ=WEEKLY',
            'FREQ=MONTHLY',
            'FREQ=YEARLY',
          }.contains(rrule);
    }
    return rrule == option;
  }

  static Future<void> _pickParent(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    var tasks = ref.read(openTasksProvider(null)).value;
    tasks ??= await ref.read(openTasksProvider(null).future);
    final list = tasks ?? const <Task>[];
    if (!context.mounted) return;
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabNone, value: '__NONE__'),
      for (final t in list)
        WheelEntry(label: t.title.isEmpty ? t.id : t.title, value: t.id),
    ];
    var selected = 0;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].value == draft.parentId) {
        selected = i;
        break;
      }
    }
    await showBigWheelOverlay<void>(
      context,
      title: l10n.fabSubtaskOf,
      entries: entries,
      selectedIndex: selected,
      onSelected: (i) {
        final value = entries[i].value;
        final parentId = value == '__NONE__' ? null : value as String?;
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft((d) => (d as TaskDraft).copyWith(parentId: parentId));
      },
    );
  }

  static Future<void> _pickReminders(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    final options = <int>[0, 5, 10, 30, 60, 120, 1440, 2880];
    final current = <int>{...draft.reminderMinutes};
    final result = await showModalBottomSheet<List<int>>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final m in options)
                      CheckboxListTile(
                        value: current.contains(m),
                        title: Text(_reminderText(l10n, m)),
                        onChanged: (v) {
                          setModalState(() {
                            if (v == true) {
                              current.add(m);
                            } else {
                              current.remove(m);
                            }
                          });
                        },
                      ),
                    Padding(
                      padding: const EdgeInsets.all(DsSpace.x12),
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(ctx).pop(current.toList()..sort()),
                        child: Text(
                          MaterialLocalizations.of(ctx).okButtonLabel,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (result == null || !context.mounted) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft((d) => (d as TaskDraft).copyWith(reminderMinutes: result));
  }

  static Future<void> _pickAlarm(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final selected = await showModalBottomSheet<AlarmPreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final preset in AlarmPreset.values)
                ListTile(
                  title: Text(preset.title),
                  subtitle: Text(preset.description),
                  selected: preset == draft.alarmPreset,
                  onTap: () => Navigator.of(ctx).pop(preset),
                ),
            ],
          ),
        );
      },
    );
    if (selected == null || !context.mounted) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft((d) => (d as TaskDraft).copyWith(alarmPreset: selected));
  }
}
