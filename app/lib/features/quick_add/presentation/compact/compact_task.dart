import 'package:ephemeron/core/design/components/app_wheel.dart';
import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:ephemeron/domain/tasks/eisenhower.dart';
import 'package:ephemeron/domain/recurrence/recurrence_rule.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/tasks/application/tasks_providers.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../maximized/maximized_task.dart';
import '../task_edit/subtask_section.dart';
import '../task_edit/remote_checklist_section.dart';
import '../../../tasks/presentation/task_list_dialogs.dart';
import '../../../tasks/presentation/smart_list_editor_sheet.dart';
import '../widgets/auto_grow_text_field.dart';
import '../widgets/big_wheel_overlay.dart';
import '../widgets/preset_row.dart';
import '../widgets/shared_band_wheel_row.dart';
import '../widgets/tokenized_title_field.dart';
import '../widgets/time_columns.dart';
import '../widgets/wheel_alternatives.dart';
import '../widgets/wheel_items.dart';

class TaskQuickAddLayout extends ConsumerStatefulWidget {
  const TaskQuickAddLayout({super.key, required this.maximized});

  final bool maximized;

  @override
  ConsumerState<TaskQuickAddLayout> createState() => _TaskQuickAddLayoutState();
}

class _TaskQuickAddLayoutState extends ConsumerState<TaskQuickAddLayout> {
  late final TextEditingController _notesController;

  /// Due and priority labels depend only on the locale and (for dates) today,
  /// so a draft tick can reuse the same wheel entries instead of rebuilding
  /// hundreds of rows every frame.
  List<WheelEntry>? _dueEntriesCache;
  DateTime? _dueEntriesDay;
  AppLocalizations? _dueEntriesL10n;
  List<WheelEntry>? _priorityEntriesCache;
  AppLocalizations? _priorityEntriesL10n;

  static final List<WheelEntry> _durationEntries =
      List<WheelEntry>.unmodifiable(<WheelEntry>[
        for (final m in const <int>[15, 30, 45, 60, 90, 120, 180, 240])
          WheelEntry(label: _durationLabel(m), value: m),
      ]);

  @override
  void initState() {
    super.initState();
    final draft = ref.read(quickAddControllerProvider).draft as TaskDraft;
    _notesController = TextEditingController(text: draft.notes);
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = ref.watch(
      quickAddControllerProvider.select((state) => state.draft),
    );
    if (draft is! TaskDraft) return const SizedBox.shrink();
    final notifier = ref.read(quickAddControllerProvider.notifier);

    if (_notesController.text != draft.notes) {
      _notesController.value = TextEditingValue(
        text: draft.notes,
        selection: TextSelection.collapsed(offset: draft.notes.length),
      );
    }

    final now = ref.watch(quickAddClockProvider)();
    final today = DateTime(now.year, now.month, now.day);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _TitleRow(draft: draft),
        const SizedBox(height: DsSpace.x8),
        AutoGrowTextField(
          controller: _notesController,
          hintText: l10n.fabNotesHint,
          minLines: 1,
          maxLines: widget.maximized ? 8 : 4,
          onChanged: (v) =>
              notifier.updateDraft((d) => (d as TaskDraft).copyWith(notes: v)),
        ),
        const SizedBox(height: DsSpace.x12),
        SharedBandWheelRow(
          columns: _columns(context, ref, draft, today),
          onTapColumn: (index) =>
              _openOverlayForColumn(context, ref, draft, today, index),
        ),
        const SizedBox(height: DsSpace.x12),
        PresetRow<_TaskPreset>(
          presets: _TaskPreset.valuesFor(),
          isActive: (p) => p.isActive(draft, today),
          onSelected: (p) {
            final active = p.isActive(draft, today);
            notifier.updateDraft(
              (d) => active
                  ? p.undo(d as TaskDraft)
                  : p.apply(d as TaskDraft, today),
              userField: FabField.date,
            );
          },
          labelOf: (p) => p.label(l10n),
        ),
        if (widget.maximized) TaskMaximizedSection(draft: draft),
        if (ref.watch(
          quickAddControllerProvider.select((s) => s.isEdit),
        )) ...<Widget>[
          const SizedBox(height: DsSpace.x12),
          SubtaskSection(
            taskId: ref.watch(quickAddControllerProvider).entityId!,
          ),
          const SizedBox(height: DsSpace.x12),
          RemoteChecklistSection(
            taskId: ref.watch(quickAddControllerProvider).entityId!,
          ),
          if (_plannedInvalid(draft) || _rruleInvalid(draft))
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.x8),
              child: Text(
                _plannedInvalid(draft)
                    ? AppLocalizations.of(context).fabInvalidPlannedEnd
                    : AppLocalizations.of(context).fabInvalidRrule,
                key: const ValueKey<String>('validation-hint'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ],
    );
  }

  /// Compact and maximized share the same wheel order: due, time, priority,
  /// length. Plan stays a maximized SettingTile so it can hold a time range.
  List<WheelColumnSpec> _columns(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
    DateTime today,
  ) {
    final l10n = AppLocalizations.of(context);
    return <WheelColumnSpec>[
      _dueColumn(context, l10n, ref, draft, today),
      ..._timeColumns(l10n, ref, draft),
      _priorityColumn(l10n, ref, draft),
      _lengthColumn(l10n, ref, draft),
    ];
  }

  WheelColumnSpec _dueColumn(
    BuildContext context,
    AppLocalizations l10n,
    WidgetRef ref,
    TaskDraft draft,
    DateTime today,
  ) {
    final entries = _dueEntries(context, l10n, today);
    final selected = _dueIndex(entries, draft.dueDate, today);
    return WheelColumnSpec(
      label: l10n.fabDue,
      entries: entries,
      selectedIndex: selected,
      loop: true,
      onSelected: (i) {
        final value = entries[i].value;
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft(
              (d) => (d as TaskDraft).copyWith(dueDate: value as DateTime?),
              userField: FabField.date,
            );
      },
    );
  }

  List<WheelColumnSpec> _timeColumns(
    AppLocalizations l10n,
    WidgetRef ref,
    TaskDraft draft,
  ) {
    return timeWheelColumns(
      label: l10n.fabTime,
      minuteOfDay: draft.dueTimeMinute ?? 9 * 60,
      onChanged: (value) => ref
          .read(quickAddControllerProvider.notifier)
          .updateDraft(
            (d) => (d as TaskDraft).copyWith(dueTimeMinute: value),
            userField: FabField.time,
          ),
    );
  }

  WheelColumnSpec _priorityColumn(
    AppLocalizations l10n,
    WidgetRef ref,
    TaskDraft draft,
  ) {
    final entries = _priorityEntries(l10n);
    final selected = entries.indexWhere((e) => e.value == draft.priority);
    return WheelColumnSpec(
      label: l10n.fabPriority,
      entries: entries,
      selectedIndex: selected < 0 ? 0 : selected,
      loop: true,
      onSelected: (i) {
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft(
              (d) =>
                  (d as TaskDraft).copyWith(priority: entries[i].value as int),
              userField: FabField.priority,
            );
      },
    );
  }

  WheelColumnSpec _lengthColumn(
    AppLocalizations l10n,
    WidgetRef ref,
    TaskDraft draft,
  ) {
    final entries = _durationEntries;
    final selected = entries.indexWhere((e) => e.value == draft.durationMin);
    return WheelColumnSpec(
      label: l10n.fabLength,
      entries: entries,
      selectedIndex: selected < 0 ? 1 : selected,
      loop: true,
      onSelected: (i) {
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft(
              (d) => (d as TaskDraft).copyWith(
                durationMin: entries[i].value as int,
              ),
              userField: FabField.duration,
            );
      },
    );
  }

  List<WheelEntry> _priorityEntries(AppLocalizations l10n) {
    final cached = _priorityEntriesCache;
    if (cached != null && identical(_priorityEntriesL10n, l10n)) {
      return cached;
    }
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.streamPeekPriorityNone, value: 0),
      for (final flag in const <PriorityFlag>[
        PriorityFlag.p1,
        PriorityFlag.p2,
        PriorityFlag.p3,
        PriorityFlag.p4,
      ])
        WheelEntry(
          label: priorityFlagLabel(flag) ?? priorityFlagStyle(flag).label,
          value: priorityFlagValue(flag),
        ),
    ];
    _priorityEntriesCache = entries;
    _priorityEntriesL10n = l10n;
    return entries;
  }

  List<WheelEntry> _dueEntries(
    BuildContext context,
    AppLocalizations l10n,
    DateTime today,
  ) {
    final cached = _dueEntriesCache;
    if (cached != null &&
        identical(_dueEntriesL10n, l10n) &&
        _dueEntriesDay == today) {
      return cached;
    }
    final out = <WheelEntry>[
      WheelEntry(label: l10n.fabNoDate, value: null),
      WheelEntry(label: l10n.fabToday, value: today),
      WheelEntry(
        label: l10n.fabTomorrow,
        value: today.add(const Duration(days: 1)),
      ),
    ];
    for (var i = 2; i < 365; i++) {
      final d = today.add(Duration(days: i));
      out.add(WheelEntry(label: _shortDateLabel(context, d), value: d));
    }
    _dueEntriesCache = out;
    _dueEntriesDay = today;
    _dueEntriesL10n = l10n;
    return out;
  }

  static bool _plannedInvalid(TaskDraft draft) {
    final s = draft.plannedStartMinute;
    final e = draft.plannedEndMinute;
    return s != null && e != null && e <= s;
  }

  static bool _rruleInvalid(TaskDraft draft) {
    final r = draft.rrule;
    if (r == null || r.trim().isEmpty) return false;
    final body = r.trim().toUpperCase().startsWith('RRULE:')
        ? r.trim().substring(6)
        : r.trim();
    final freqPart = body
        .split(';')
        .where((p) => p.toUpperCase().startsWith('FREQ='))
        .firstOrNull;
    if (freqPart == null) return true;
    final freq = freqPart.split('=').last.toUpperCase();
    if (!const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(freq)) {
      return true;
    }
    try {
      RecurrenceRule.parse(r);
    } catch (_) {
      return true;
    }
    return false;
  }

  static String _shortDateLabel(BuildContext context, DateTime d) {
    final wd = DeviceDateFormat.weekday(context, d);
    final month = DeviceDateFormat.shortMonthName(context, d.month);
    return '$wd $month ${d.day}';
  }

  static String _durationLabel(int minutes) {
    if (minutes % 60 == 0) return '${minutes ~/ 60}h';
    if (minutes > 60 && minutes % 30 == 0) {
      final hours = minutes ~/ 60;
      final half = (minutes % 60) == 30 ? '.5' : '';
      return '$hours${half}h';
    }
    return '${minutes}m';
  }

  int _dueIndex(List<WheelEntry> entries, DateTime? date, DateTime today) {
    if (date == null) return 0;
    final d = DateTime(date.year, date.month, date.day);
    for (var i = 0; i < entries.length; i++) {
      final v = entries[i].value;
      if (v is DateTime &&
          v.year == d.year &&
          v.month == d.month &&
          v.day == d.day) {
        return i;
      }
    }
    return 0;
  }

  Future<void> _openOverlayForColumn(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
    DateTime today,
    int index,
  ) async {
    switch (index) {
      case 0:
        return _dueAlternative(context, ref, draft, today);
      case 1:
      case 2:
        return _timeAlternative(context, ref, draft);
      case 3:
        return _priorityAlternative(context, ref, draft);
      case 4:
        return _lengthAlternative(context, ref, draft);
    }
  }

  Future<void> _dueAlternative(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
    DateTime today,
  ) async {
    final picked = await showDateInput(
      context,
      initial: draft.dueDate ?? today,
    );
    if (!mounted || picked == null) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(dueDate: picked),
          userField: FabField.date,
        );
  }

  Future<void> _timeAlternative(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    final value = await showTimeInput(
      context,
      minuteOfDay: draft.dueTimeMinute ?? 9 * 60,
      title: l10n.fabTime,
    );
    if (!mounted || value == null) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(
            dueTimeMinute: value == -1 ? null : value,
          ),
          userField: FabField.time,
        );
  }

  Future<void> _priorityAlternative(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    final value = await showPriorityInput(
      context,
      value: draft.priority,
      title: l10n.fabPriority,
    );
    if (!mounted || value == null) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(priority: value),
          userField: FabField.priority,
        );
  }

  Future<void> _lengthAlternative(
    BuildContext context,
    WidgetRef ref,
    TaskDraft draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    final value = await showNumberInput(
      context,
      value: draft.durationMin ?? 30,
      title: l10n.fabLength,
      min: 5,
      max: 24 * 60,
    );
    if (!mounted || value == null) return;
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (d) => (d as TaskDraft).copyWith(durationMin: value),
          userField: FabField.duration,
        );
  }
}

class _TitleRow extends ConsumerWidget {
  const _TitleRow({required this.draft});

  final TaskDraft draft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final lists = ref.watch(taskListsProvider).value ?? const [];
    final smartLists = ref.watch(smartListsProvider).value ?? const [];
    final selected = _selectedListName(lists, draft.listId);
    final label = selected ?? l10n.fabList;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: TokenizedTitleField(hintText: l10n.fabTitleHint)),
        const SizedBox(width: DsSpace.x8),
        ActionChip(
          key: const ValueKey<String>('task-list-chip'),
          label: Text(label),
          onPressed: () => _pickList(context, ref, lists),
        ),
        const SizedBox(width: DsSpace.x8),
        IconButton(
          key: const ValueKey<String>('fab-manage-lists'),
          tooltip: l10n.fabManageLists,
          icon: const Icon(Icons.list_alt),
          onPressed: () => _manageLists(context, ref, lists, smartLists),
        ),
      ],
    );
  }

  static String? _selectedListName(List<dynamic> lists, String? listId) {
    if (listId == null) return null;
    for (final l in lists) {
      if (l.id == listId) return l.name as String;
    }
    return null;
  }

  static Future<void> _pickList(
    BuildContext context,
    WidgetRef ref,
    List<dynamic> lists,
  ) async {
    final l10n = AppLocalizations.of(context);
    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabList, value: '__NONE__'),
      for (final l in lists)
        WheelEntry(
          label: (l.name as String).isEmpty ? l.id as String : l.name as String,
          value: l.id as String,
        ),
    ];
    final draft = ref.read(quickAddControllerProvider).draft as TaskDraft;
    var selected = 0;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].value == draft.listId) {
        selected = i;
        break;
      }
    }
    await showBigWheelOverlay<void>(
      context,
      title: l10n.fabList,
      entries: entries,
      selectedIndex: selected,
      onSelected: (i) {
        final value = entries[i].value;
        final listId = value == '__NONE__' ? null : value as String?;
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft(
              (d) => (d as TaskDraft).copyWith(listId: listId),
              userField: FabField.container,
            );
      },
    );
  }

  static Future<void> _manageLists(
    BuildContext context,
    WidgetRef ref,
    List<dynamic> lists,
    List<dynamic> smartLists,
  ) async {
    final l = AppLocalizations.of(context);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text(l.fabNewList),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    showCreateTaskListDialog(context, ref);
                  },
                ),
                for (final l in lists)
                  ListTile(
                    title: Text(
                      (l.name as String).isEmpty
                          ? l.id as String
                          : l.name as String,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          icon: const Icon(Icons.edit),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            showEditTaskListSheet(context, ref, l as dynamic);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            showDeleteTaskListDialog(
                              context,
                              ref,
                              l as dynamic,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text(l.fabNewSmartList),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    showSmartListEditor(context);
                  },
                ),
                for (final s in smartLists)
                  ListTile(
                    title: Text(s.name as String),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        showSmartListEditor(context, smartList: s as dynamic);
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _TaskPresetKind { today, tomorrow, nextMon, plusWeek, noDate }

class _TaskPreset {
  const _TaskPreset(this.kind);

  final _TaskPresetKind kind;

  static List<_TaskPreset> valuesFor() => const <_TaskPreset>[
    _TaskPreset(_TaskPresetKind.today),
    _TaskPreset(_TaskPresetKind.tomorrow),
    _TaskPreset(_TaskPresetKind.nextMon),
    _TaskPreset(_TaskPresetKind.plusWeek),
    _TaskPreset(_TaskPresetKind.noDate),
  ];

  String label(AppLocalizations l10n) => switch (kind) {
    _TaskPresetKind.today => l10n.fabToday,
    _TaskPresetKind.tomorrow => l10n.fabTomorrow,
    _TaskPresetKind.nextMon => l10n.fabNextMon,
    _TaskPresetKind.plusWeek => l10n.fabPlusWeek,
    _TaskPresetKind.noDate => l10n.fabNoDate,
  };

  bool isActive(TaskDraft draft, DateTime today) {
    final d = draft.dueDate == null
        ? null
        : DateTime(
            draft.dueDate!.year,
            draft.dueDate!.month,
            draft.dueDate!.day,
          );
    return switch (kind) {
      _TaskPresetKind.today => d != null && _sameDay(d, today),
      _TaskPresetKind.tomorrow =>
        d != null && _sameDay(d, today.add(const Duration(days: 1))),
      _TaskPresetKind.nextMon => d != null && _sameDay(d, _nextMonday(today)),
      _TaskPresetKind.plusWeek =>
        d != null && _sameDay(d, today.add(const Duration(days: 7))),
      _TaskPresetKind.noDate => draft.dueDate == null,
    };
  }

  TaskDraft apply(TaskDraft draft, DateTime today) => switch (kind) {
    _TaskPresetKind.today => draft.copyWith(dueDate: today),
    _TaskPresetKind.tomorrow => draft.copyWith(
      dueDate: today.add(const Duration(days: 1)),
    ),
    _TaskPresetKind.nextMon => draft.copyWith(dueDate: _nextMonday(today)),
    _TaskPresetKind.plusWeek => draft.copyWith(
      dueDate: today.add(const Duration(days: 7)),
    ),
    _TaskPresetKind.noDate => draft.copyWith(dueDate: null),
  };

  TaskDraft undo(TaskDraft draft) => draft.copyWith(dueDate: null);

  static DateTime _nextMonday(DateTime today) {
    var delta = DateTime.monday - today.weekday;
    if (delta <= 0) delta += 7;
    return today.add(Duration(days: delta));
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
