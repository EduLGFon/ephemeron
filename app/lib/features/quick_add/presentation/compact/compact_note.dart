import 'package:ephemeron/core/design/tokens.dart';
import 'package:ephemeron/features/notes/application/notes_providers.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_controller.dart';
import 'package:ephemeron/features/quick_add/application/quick_add_draft.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/auto_grow_text_field.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/big_wheel_overlay.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/chip_row.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/setting_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/toggle_tile.dart';
import 'package:ephemeron/features/quick_add/presentation/widgets/token_chips_input.dart';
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
  late final TextEditingController _bodyController;
  late final FocusNode _bodyFocusNode;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(quickAddControllerProvider).draft;
    final body = draft is NoteDraft ? draft.body : '';
    _bodyController = TextEditingController(text: body);
    _bodyFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _bodyController.dispose();
    _bodyFocusNode.dispose();
    super.dispose();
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
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft((draft) => (draft as NoteDraft).copyWith(body: value));
  }

  void _setPinned(bool value) {
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft((draft) => (draft as NoteDraft).copyWith(pinned: value));
  }

  void _setTags(List<String> tags) {
    ref
        .read(quickAddControllerProvider.notifier)
        .updateDraft(
          (draft) => (draft as NoteDraft).copyWith(tags: tags),
          userField: FabField.tag,
        );
  }

  Widget _tagInput(AppLocalizations l10n, NoteDraft draft) {
    return TokenChipsInput(
      key: const ValueKey<String>('note-tags-input'),
      values: draft.tags,
      onChanged: _setTags,
      hintText: l10n.fabTags,
      validate: (candidate) {
        final tag = candidate.trim().replaceAll('#', '');
        if (tag.isEmpty) return l10n.fabTags;
        return null;
      },
    );
  }

  Future<void> _pickFolder(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final folders = ref.read(foldersProvider(null)).value ?? const [];
    final draft = ref.read(quickAddControllerProvider).draft;
    final selectedId = draft is NoteDraft ? draft.folderId : null;

    final entries = <WheelEntry>[
      WheelEntry(label: l10n.fabNone, value: null),
      for (final folder in folders)
        WheelEntry(label: folder.name, value: folder.id),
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
        ref
            .read(quickAddControllerProvider.notifier)
            .updateDraft(
              (draft) => (draft as NoteDraft).copyWith(folderId: value),
              userField: FabField.container,
            );
      },
    );
  }

  String _folderLabel(BuildContext context, NoteDraft draft) {
    final l10n = AppLocalizations.of(context);
    final folderId = draft.folderId;
    if (folderId == null) return l10n.fabFolder;
    final folders = ref.watch(foldersProvider(null)).value ?? const [];
    for (final folder in folders) {
      if (folder.id == folderId) return folder.name;
    }
    // Fallback when the folder list is not loaded or id is stale.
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

    if (!widget.maximized) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          titleRow,
          const SizedBox(height: DsSpace.x12),
          AutoGrowTextField(
            key: const ValueKey<String>('note-body-field'),
            controller: _bodyController,
            focusNode: _bodyFocusNode,
            hintText: l10n.fabBodyHint,
            minLines: 1,
            maxLines: 8,
            onChanged: _onBodyChanged,
          ),
          const SizedBox(height: DsSpace.x12),
          _tagInput(l10n, draft),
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
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        titleRow,
        const SizedBox(height: DsSpace.x12),
        TextField(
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
        ),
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
        SettingTile(
          key: const ValueKey<String>('note-tags-tile'),
          label: l10n.fabTags,
          value: null,
          trailing: const SizedBox.shrink(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x12),
          child: _tagInput(l10n, draft),
        ),
      ],
    );
  }
}
