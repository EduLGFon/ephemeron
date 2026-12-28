import 'dart:async';

import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/data/drift/app_database.dart' show Folder;
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/notes/presentation/markdown_editing_controller.dart';
import 'package:ephemeron/features/notes/presentation/markdown_preview.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/application/quick_create_request.dart';
import 'package:ephemeron/features/quick_add/presentation/note_edit/note_attachments_section.dart';
import 'package:ephemeron/features/quick_add/presentation/note_edit/note_edit_actions.dart';
import 'package:ephemeron/features/quick_add/presentation/note_edit/note_edit_status.dart';
import 'package:ephemeron/features/quick_add/presentation/note_edit/note_links_section.dart';
import 'package:ephemeron/features/quick_add/presentation/note_edit/note_markdown_toolbar.dart';
import 'package:ephemeron/features/quick_add/presentation/quick_add_pill.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/chip_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/tokenized_title_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/wheel_items.dart';
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class NoteQuickAddLayout extends ConsumerStatefulWidget {
  const NoteQuickAddLayout({super.key, required this.maximized});

  final bool maximized;

  @override
  ConsumerState<NoteQuickAddLayout> createState() => _NoteQuickAddLayoutState();
}

class _NoteQuickAddLayoutState extends ConsumerState<NoteQuickAddLayout> {
  late final MarkdownEditingController _bodyController;
  late final FocusNode _bodyFocusNode;
  late final QuickAddController _controller;
  Timer? _saveTimer;
  NoteSaveStatus _saveStatus = NoteSaveStatus.idle;
  DateTime? _lastSavedAt;
  bool _editMode = true;
  String? _lastLoadedId;
  bool _prefillApplied = false;
  String? _lastAutosaveSig;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(quickAddControllerProvider.notifier);
    final draft = ref.read(quickAddControllerProvider).draft;
    final body = draft is NoteDraft ? draft.body : '';
    _bodyController = MarkdownEditingController(text: body);
    _bodyFocusNode = FocusNode();
    Future<void>.microtask(_maybeApplyLinkedEventPrefill);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // Flush a captured/staged snapshot without touching ref in dispose. The
    // controller serializes writes by note id, so this survives unmount.
    final noteId = _lastLoadedId;
    if (noteId != null) {
      unawaited(_controller.flushNoteSaves(noteId: noteId).catchError((_) {}));
    }
    _bodyController.dispose();
    _bodyFocusNode.dispose();
    super.dispose();
  }

  void _maybeApplyLinkedEventPrefill() {
    if (!mounted || _prefillApplied) return;
    final request = ref.read(quickCreateRequestProvider);
    final state = ref.read(quickAddControllerProvider);
    if (request == null) return;
    if (state.isEdit) return;
    if (request.linkedType != 'event' || request.linkedId == null) return;
    final draft = state.draft;
    if (draft is! NoteDraft) return;
    if (draft.title.trim().isNotEmpty || draft.body.trim().isNotEmpty) {
      _prefillApplied = true;
      return;
    }
    _prefillApplied = true;
    // Prefill title from request; actual event-note linking on create is
    // handled by existing event flows and is documented as a remainder when
    // the FAB create path cannot attach linkedEventId.
    final title = request.initialTitle?.trim();
    if (title != null && title.isNotEmpty) {
      ref.read(quickAddControllerProvider.notifier).setPlainTitle(title);
      ref.read(quickAddControllerProvider.notifier).updateDraft((d) {
        if (d is! NoteDraft) return d;
        return d.copyWith(title: title);
      });
    }
  }

  void _syncBody(String body) {
    if (_bodyController.text == body) return;
    if (_bodyFocusNode.hasFocus) return;
    _bodyController.value = TextEditingValue(
      text: body,
      selection: TextSelection.collapsed(offset: body.length),
    );
  }

  void _onBodyChanged(String value) {
    ref.read(quickAddControllerProvider.notifier).updateDraft((draft) {
      if (draft is! NoteDraft) return draft;
      return draft.copyWith(body: value);
    });
    _scheduleAutosave();
  }

  void _scheduleAutosave() {
    final state = ref.read(quickAddControllerProvider);
    if (!state.isEdit || state.entityId == null) return;
    final draft = state.draft;
    if (draft is! NoteDraft) return;
    // Capture an immutable snapshot now; a later note switch cannot redirect
    // this save to the newly selected note.
    _controller.stageNoteSave(state.entityId!, draft);
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(_flush()),
    );
    setState(() => _saveStatus = NoteSaveStatus.saving);
  }

  Future<void> _flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final state = ref.read(quickAddControllerProvider);
    final id = state.entityId;
    if (!state.isEdit || id == null) return;
    final draft = state.draft;
    if (draft is NoteDraft) _controller.stageNoteSave(id, draft);
    if (mounted) setState(() => _saveStatus = NoteSaveStatus.saving);
    try {
      await _controller.flushNoteSaves(noteId: id);
      if (!mounted) return;
      setState(() {
        _lastSavedAt = DateTime.now();
        _saveStatus = NoteSaveStatus.saved;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _saveStatus = NoteSaveStatus.failed);
    }
  }

  void _setPinned(bool value) {
    ref.read(quickAddControllerProvider.notifier).updateDraft((draft) {
      if (draft is! NoteDraft) return draft;
      return draft.copyWith(pinned: value);
    });
    _scheduleAutosave();
  }

  void _wrap(String before, [String after = '']) {
    final sel = _bodyController.selection;
    final text = _bodyController.text;
    final start = sel.start < 0 ? text.length : sel.start;
    final end = sel.end < 0 ? text.length : sel.end;
    final selected = text.substring(start, end);
    final replacement = '$before$selected$after';
    _bodyController.text = text.replaceRange(start, end, replacement);
    _bodyController.selection = TextSelection.collapsed(
      offset: start + replacement.length,
    );
    _onBodyChanged(_bodyController.text);
  }

  void _toggleTask(int blockIndex) {
    final lines = _bodyController.text.split('\n');
    var seen = -1;
    for (var i = 0; i < lines.length; i++) {
      final m = RegExp(r'^(\s*-\s*\[)( |x|X)(\])').firstMatch(lines[i]);
      if (m != null) {
        seen++;
        if (seen == blockIndex) {
          final checked = m.group(2)!.toLowerCase() == 'x';
          lines[i] = lines[i].replaceFirst(
            m.group(0)!,
            '${m.group(1)}${checked ? ' ' : 'x'}${m.group(3)}',
          );
          _bodyController.text = lines.join('\n');
          _onBodyChanged(_bodyController.text);
          setState(() {});
          return;
        }
      }
    }
  }

  List<({Folder folder, int depth})> _allFoldersFrom(List<Folder> folders) {
    final byParent = <String?, List<Folder>>{};
    for (final folder in folders) {
      byParent.putIfAbsent(folder.parentId, () => <Folder>[]).add(folder);
    }
    final result = <({Folder folder, int depth})>[];
    void visit(String? parentId, int depth) {
      for (final folder in byParent[parentId] ?? const <Folder>[]) {
        result.add((folder: folder, depth: depth));
        visit(folder.id, depth + 1);
      }
    }

    visit(null, 0);
    return result;
  }

  List<Folder> _collectFoldersFromProviders() {
    final result = <Folder>[];
    void visit(String? parentId) {
      final children =
          ref.read(foldersProvider(parentId)).value ?? const <Folder>[];
      for (final folder in children) {
        result.add(folder);
        visit(folder.id);
      }
    }

    visit(null);
    return result;
  }

  List<({Folder folder, int depth})> _allFolders() {
    var folders = ref.watch(allFoldersProvider).value;
    if (folders == null || folders.isEmpty) {
      folders = _collectFoldersFromProviders();
    }
    return _allFoldersFrom(folders);
  }

  Future<void> _pickFolder(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final all = _allFolders();
    final draft = ref.read(quickAddControllerProvider).draft;
    final selectedId = draft is NoteDraft ? draft.folderId : null;

    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabNone, value: null),
      for (final entry in all)
        WheelEntry(
          label: '${'  ' * entry.depth}${entry.folder.name}',
          value: entry.folder.id,
        ),
    ];
    var selectedIndex = 0;
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].value == selectedId) {
        selectedIndex = i;
        break;
      }
    }

    await showBigWheelOverlay<String?>(
      context,
      title: l10n.fabFolder,
      entries: entries,
      selectedIndex: selectedIndex,
      onSelected: (index) {
        if (!mounted) return;
        final value = entries[index].value as String?;
        ref.read(quickAddControllerProvider.notifier).updateDraft((draft) {
          if (draft is! NoteDraft) return draft;
          return draft.copyWith(folderId: value);
        }, userField: FabField.container);
        _scheduleAutosave();
      },
    );
  }

  String _folderLabel(BuildContext context, NoteDraft draft) {
    final l10n = AppLocalizations.of(context);
    final folderId = draft.folderId;
    if (folderId == null) return l10n.fabFolder;
    for (final entry in _allFolders()) {
      if (entry.folder.id == folderId) return entry.folder.name;
    }
    return l10n.fabFolder;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(quickAddControllerProvider);
    final draft = state.draft is NoteDraft
        ? state.draft as NoteDraft
        : NoteDraft.defaults(ref.read(quickAddClockProvider)());
    _syncBody(draft.body);
    if (state.entityId != null && state.entityId != _lastLoadedId) {
      _lastLoadedId = state.entityId;
      _saveStatus = NoteSaveStatus.idle;
      _lastSavedAt = null;
      _editMode = state.preferEdit;
      _lastAutosaveSig = null;
    }
    if (!state.isEdit && _lastLoadedId != null) {
      _lastLoadedId = null;
      _lastAutosaveSig = null;
      _editMode = true;
    }
    if (state.isEdit && state.entityId != null) {
      final sig =
          '${draft.title}\n${draft.body}\n${draft.folderId}\n${draft.pinned}';
      if (_lastAutosaveSig == null) {
        _lastAutosaveSig = sig;
      } else if (_lastAutosaveSig != sig) {
        _lastAutosaveSig = sig;
        _scheduleAutosave();
      }
    }

    final folderLabel = _folderLabel(context, draft);
    final titleRow = Row(
      children: <Widget>[
        Expanded(child: TokenizedTitleField(hintText: l10n.fabTitleHint)),
        const SizedBox(width: DsSpace.x8),
        InputChip(
          key: const ValueKey<String>('note-folder-chip'),
          label: Text(folderLabel),
          onPressed: () => _pickFolder(context),
        ),
      ],
    );

    final bodyEditor = _editMode
        ? (widget.maximized
              ? TextField(
                  key: const ValueKey<String>('note-body-field'),
                  controller: _bodyController,
                  focusNode: _bodyFocusNode,
                  minLines: 12,
                  maxLines: null,
                  expands: false,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  onChanged: _onBodyChanged,
                  decoration: InputDecoration(hintText: l10n.fabBodyHint),
                )
              : AutoGrowTextField(
                  key: const ValueKey<String>('note-body-field'),
                  controller: _bodyController,
                  focusNode: _bodyFocusNode,
                  hintText: l10n.fabBodyHint,
                  minLines: 1,
                  maxLines: 8,
                  onChanged: _onBodyChanged,
                ))
        : Container(
            key: const ValueKey<String>('note-body-preview'),
            constraints: BoxConstraints(minHeight: widget.maximized ? 160 : 56),
            child: MarkdownBody(
              body: _bodyController.text,
              onToggleTask: _toggleTask,
              padding: const EdgeInsets.all(16),
            ),
          );

    final editTools = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              l10n.fabBodyHint,
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const Spacer(),
            IconButton(
              key: const Key('fab-note-toggle-mode'),
              tooltip: _editMode ? 'Read' : 'Edit',
              icon: Icon(
                _editMode ? Icons.menu_book_outlined : Icons.edit_outlined,
              ),
              onPressed: () {
                if (_editMode) unawaited(_flush());
                setState(() => _editMode = !_editMode);
              },
            ),
          ],
        ),
        if (_editMode) NoteMarkdownToolbar(onAction: _wrap),
      ],
    );

    final commonTail = <Widget>[
      const SizedBox(height: DsSpace.x8),
      NoteEditStatusLine(
        controller: _bodyController,
        status: _saveStatus,
        lastSavedAt: _lastSavedAt,
        onRetry: () => unawaited(_flush()),
      ),
      if (state.entityId != null) ...[
        NoteLinksSection(noteId: state.entityId),
        NoteAttachmentsSection(
          noteId: state.entityId,
          onPickAttachment: () =>
              chooseNoteAttachment(ref, context, state.entityId!),
        ),
      ],
      if (state.isEdit || widget.maximized || state.entityId != null) ...[
        const SizedBox(height: DsSpace.x8),
        NoteEditActions(
          noteId: state.entityId,
          onDuplicate: (newId) async {
            // Load duplicated note in place.
            await ref
                .read(quickAddControllerProvider.notifier)
                .open(
                  QuickCreateRequest(kind: QuickAddKind.note, entityId: newId),
                );
          },
        ),
      ],
      if (!state.isEdit &&
          ref.watch(quickCreateRequestProvider)?.linkedType == 'event' &&
          ref.watch(quickCreateRequestProvider)?.linkedId != null)
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.x8),
          child: Text(
            'Linked to the event; saving attaches the note.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];

    if (!widget.maximized) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          titleRow,
          const SizedBox(height: DsSpace.x12),
          editTools,
          bodyEditor,
          const SizedBox(height: DsSpace.x12),
          ChipRow(
            children: <Widget>[
              FilterChip(
                key: const ValueKey<String>('note-pin-chip'),
                label: Text(l10n.fabPinned),
                selected: draft.pinned,
                onSelected: _setPinned,
              ),
            ],
          ),
          ...commonTail,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        titleRow,
        const SizedBox(height: DsSpace.x12),
        editTools,
        bodyEditor,
        const SizedBox(height: DsSpace.x12),
        SettingTile(
          key: const ValueKey<String>('note-folder-tile'),
          label: l10n.fabFolder,
          value: folderLabel == l10n.fabFolder ? l10n.fabNone : folderLabel,
          onTap: () => _pickFolder(context),
        ),
        ToggleTile(
          key: const ValueKey<String>('note-pinned-tile'),
          label: l10n.fabPinned,
          value: draft.pinned,
          onChanged: _setPinned,
        ),
        ...commonTail,
      ],
    );
  }
}
