part of '../notes_screen.dart';

// Renders the folder/note list body for the notes screen.

int _folderDepth(List<Folder> all, String id) {
  var depth = 0;
  final byId = <String, Folder>{for (final f in all) f.id: f};
  final visited = <String>{id};
  String? cursor = byId[id]?.parentId;
  while (cursor != null && !visited.contains(cursor)) {
    visited.add(cursor);
    final parent = byId[cursor];
    if (parent == null) break;
    depth++;
    cursor = parent.parentId;
  }
  return depth;
}

class _NotesListBody extends ConsumerStatefulWidget {
  const _NotesListBody({
    super.key,
    required this.folders,
    required this.notes,
    required this.onFolderTap,
    required this.onNoteTap,
    required this.onNewNote,
  });

  final List<Folder> folders;
  final List<Note> notes;
  final ValueChanged<String> onFolderTap;
  final ValueChanged<Note> onNoteTap;
  final VoidCallback onNewNote;

  @override
  ConsumerState<_NotesListBody> createState() => _NotesListBodyState();
}

class _NoteEntry {
  const _NoteEntry(
    this.note, {
    required this.firstPaint,
    this.removing = false,
  });

  final Note note;
  final bool firstPaint;
  final bool removing;

  String get id => note.id;
}

class _NotesListBodyState extends ConsumerState<_NotesListBody> {
  // Removed rows stay mounted for one fade so their switcher can play out.
  List<_NoteEntry> _entries = const [];
  final Map<String, Timer> _removals = <String, Timer>{};

  @override
  void initState() {
    super.initState();
    _entries = <_NoteEntry>[
      for (final note in widget.notes) _NoteEntry(note, firstPaint: true),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppMotion.reduced(context) || _removals.isEmpty) return;
    for (final timer in _removals.values) {
      timer.cancel();
    }
    _removals.clear();
    _entries = _entries.where((entry) => !entry.removing).toList();
  }

  @override
  void didUpdateWidget(covariant _NotesListBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.notes, widget.notes)) _syncNotes();
  }

  void _syncNotes() {
    final previous = <String, _NoteEntry>{
      for (final entry in _entries) entry.id: entry,
    };
    final nextIndices = <String, int>{
      for (var i = 0; i < widget.notes.length; i++) widget.notes[i].id: i,
    };
    if (AppMotion.reduced(context)) {
      for (final timer in _removals.values) {
        timer.cancel();
      }
      _removals.clear();
      _entries = <_NoteEntry>[
        for (final note in widget.notes)
          _NoteEntry(note, firstPaint: previous[note.id]?.firstPaint ?? false),
      ];
      return;
    }

    final next = <_NoteEntry>[
      for (final note in widget.notes)
        _NoteEntry(note, firstPaint: previous[note.id]?.firstPaint ?? false),
    ];
    for (final entry in next) {
      _removals.remove(entry.id)?.cancel();
    }
    // Keep exit rows beside their previous neighbours while the remaining
    // rows move into their new positions.
    final positioned = <({_NoteEntry entry, double order})>[
      for (var i = 0; i < next.length; i++)
        (entry: next[i], order: i.toDouble()),
    ];
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (nextIndices.containsKey(entry.id)) continue;
      positioned.add((
        entry: _NoteEntry(
          entry.note,
          firstPaint: entry.firstPaint,
          removing: true,
        ),
        order: _removalOrder(i, nextIndices),
      ));
      _removals.putIfAbsent(
        entry.id,
        () => Timer(
          AppMotion.duration(context, DsMotion.normal),
          () => _finishRemoval(entry.id),
        ),
      );
    }
    positioned.sort((a, b) {
      final order = a.order.compareTo(b.order);
      return order == 0 ? a.entry.id.compareTo(b.entry.id) : order;
    });
    _entries = <_NoteEntry>[for (final item in positioned) item.entry];
  }

  double _removalOrder(int oldIndex, Map<String, int> nextIndices) {
    int? before;
    int? after;
    for (var i = oldIndex - 1; i >= 0; i--) {
      if (nextIndices.containsKey(_entries[i].id)) {
        before = i;
        break;
      }
    }
    for (var i = oldIndex + 1; i < _entries.length; i++) {
      if (nextIndices.containsKey(_entries[i].id)) {
        after = i;
        break;
      }
    }
    if (before != null && after != null) {
      final start = nextIndices[_entries[before].id]!;
      final end = nextIndices[_entries[after].id]!;
      final fraction = (oldIndex - before) / (after - before);
      return start + (end - start) * fraction;
    }
    if (before != null) {
      return nextIndices[_entries[before].id]! +
          0.5 +
          (oldIndex - before) * 0.01;
    }
    if (after != null) {
      return nextIndices[_entries[after].id]! - 0.5 - (after - oldIndex) * 0.01;
    }
    return oldIndex + 0.25;
  }

  void _finishRemoval(String id) {
    _removals.remove(id);
    if (!mounted) return;
    setState(() {
      _entries = _entries
          .where((entry) => entry.id != id || !entry.removing)
          .toList();
    });
  }

  @override
  void dispose() {
    for (final timer in _removals.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = NotesStrings.of(context);
    if (widget.folders.isEmpty && _entries.isEmpty) {
      return SingleChildScrollView(
        child: AppEmptyState(
          icon: Icons.note_outlined,
          title: strings.emptyTitle,
          message: strings.emptyMessage,
          actionLabel: strings.newNote,
          onAction: widget.onNewNote,
        ),
      );
    }
    final viewMode = ref.watch(notesViewModeProvider);
    if (viewMode == NotesViewMode.list) return _list(context);
    return _grid(context);
  }

  Widget _list(BuildContext context) {
    final noteIndices = <Key, int>{
      for (var i = 0; i < _entries.length; i++)
        ValueKey('note-slot-${_entries[i].id}'): i,
    };
    return RepaintBoundary(
      child: CustomScrollView(
        key: const Key('notes-list'),
        slivers: [
          if (widget.folders.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(bottom: DsSpace.x8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final folder in widget.folders)
                      _FolderTreeNode(
                        key: ValueKey('folder-node-${folder.id}'),
                        folder: folder,
                        depth: 0,
                        onFolderTap: widget.onFolderTap,
                      ),
                  ],
                ),
              ),
            ),
          if (_entries.isNotEmpty)
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => _noteSlot(context, i, NotesViewMode.list),
                childCount: _entries.length,
                findChildIndexCallback: (key) => noteIndices[key],
              ),
            ),
          const SliverToBoxAdapter(
            child: SizedBox(height: DsSpace.x48 + DsSpace.x48),
          ),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context) {
    final noteIndices = <Key, int>{
      for (var i = 0; i < _entries.length; i++)
        ValueKey('note-slot-${_entries[i].id}'): i,
    };
    return RepaintBoundary(
      child: CustomScrollView(
        key: const Key('notes-grid'),
        slivers: [
          if (widget.folders.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(bottom: DsSpace.x8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final folder in widget.folders)
                      _FolderTreeNode(
                        key: ValueKey('folder-node-${folder.id}'),
                        folder: folder,
                        depth: 0,
                        onFolderTap: widget.onFolderTap,
                      ),
                  ],
                ),
              ),
            ),
          if (_entries.isNotEmpty)
            SliverGrid(
              delegate: SliverChildBuilderDelegate(
                (context, i) => _noteSlot(context, i, NotesViewMode.grid),
                childCount: _entries.length,
                findChildIndexCallback: (key) => noteIndices[key],
              ),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: _columnsFor(context),
                mainAxisSpacing: DsSpace.x8,
                crossAxisSpacing: DsSpace.x8,
                mainAxisExtent: _cardExtent(context),
              ),
            ),
          const SliverToBoxAdapter(
            child: SizedBox(height: DsSpace.x48 + DsSpace.x48),
          ),
        ],
      ),
    );
  }

  int _columnsFor(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 900) return 4;
    if (width >= 600) return 3;
    return 2;
  }

  /// Grows card height with text scale so 200% labels never overflow the grid.
  double _cardExtent(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return 196 * scale.clamp(1.0, 1.8);
  }

  Widget _noteSlot(BuildContext context, int index, NotesViewMode mode) {
    final entry = _entries[index];
    final note = entry.note;
    final tile = mode == NotesViewMode.list
        ? _NoteTiles.row(context, ref, note, widget.onNoteTap)
        : _NoteTiles.card(context, ref, note, widget.onNoteTap);
    return Padding(
      key: ValueKey('note-slot-${note.id}'),
      padding: EdgeInsets.only(
        bottom: mode == NotesViewMode.list ? DsSpace.x8 : 0,
      ),
      child: RepaintBoundary(
        child: AppAnimatedSwitcher(
          child: entry.removing
              ? SizedBox.shrink(key: ValueKey('note-removed-${note.id}'))
              : MotionEnter(
                  key: ValueKey('note-enter-${note.id}'),
                  // Only the initial render staggers; later rows enter once.
                  index: entry.firstPaint ? widget.folders.length + index : 0,
                  child: tile,
                ),
        ),
      ),
    );
  }
}

class _FolderTreeNode extends ConsumerStatefulWidget {
  const _FolderTreeNode({
    super.key,
    required this.folder,
    required this.depth,
    required this.onFolderTap,
  });

  final Folder folder;
  final int depth;
  final ValueChanged<String> onFolderTap;

  @override
  ConsumerState<_FolderTreeNode> createState() => _FolderTreeNodeState();
}

class _FolderTreeNodeState extends ConsumerState<_FolderTreeNode> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final strings = NotesStrings.of(context);
    final theme = Theme.of(context);
    final childrenAsync = ref.watch(foldersProvider(widget.folder.id));
    final children = childrenAsync.value ?? const <Folder>[];
    final hasChildren = children.isNotEmpty;
    final childrenLoading = childrenAsync.isLoading && !childrenAsync.hasValue;

    return Padding(
      key: ValueKey('folder-slot-${widget.folder.id}'),
      padding: EdgeInsets.only(left: widget.depth * 16.0, bottom: DsSpace.x8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MotionEnter(
            index: widget.depth,
            child: PressableScale(
              key: ValueKey('folder-press-${widget.folder.id}'),
              child: AppSurface(
                onTap: () => widget.onFolderTap(widget.folder.id),
                padding: const EdgeInsets.fromLTRB(
                  DsSpace.x12,
                  DsSpace.x4,
                  DsSpace.x4,
                  DsSpace.x4,
                ),
                child: Row(
                  children: [
                    if (childrenLoading)
                      const SizedBox(
                        width: 40,
                        child: Center(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (hasChildren)
                      IconButton(
                        tooltip: _expanded
                            ? strings.collapseFolder
                            : strings.expandFolder,
                        icon: Icon(
                          _expanded ? Icons.expand_more : Icons.chevron_right,
                        ),
                        onPressed: () => setState(() => _expanded = !_expanded),
                      )
                    else
                      const SizedBox(width: 40),
                    Icon(
                      Icons.folder_outlined,
                      size: DsIcon.md,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: DsSpace.x12),
                    Expanded(
                      child: Text(
                        widget.folder.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: strings.folderActions,
                      onSelected: (value) async {
                        if (value == 'rename') {
                          final newName = await showPromptDialog(
                            context,
                            title: strings.renameFolder,
                            hint: strings.folderNameHint,
                            initial: widget.folder.name,
                            confirmLabel: strings.save,
                          );
                          if (newName == null || newName.isEmpty) return;
                          if (!context.mounted) return;
                          await ref
                              .read(noteRepositoryProvider)
                              .renameFolder(widget.folder.id, newName);
                          return;
                        }
                        if (value == 'delete') {
                          final pending = ref.read(pendingOperationsProvider);
                          final opId = await pending.scheduleFolderDelete(
                            widget.folder.id,
                          );
                          if (!context.mounted) return;
                          showUndoSnackBar(
                            context,
                            strings.deletedFolder(widget.folder.name),
                            onUndo: () => pending.cancel(opId),
                          );
                          return;
                        }
                        if (value != 'move') return;
                        final repo = ref.read(noteRepositoryProvider);
                        final all = await repo.allFolders();
                        final invalid = <String>{widget.folder.id};
                        void collectDescendants(
                          String id, [
                          Set<String>? visited,
                        ]) {
                          visited ??= <String>{};
                          if (!visited.add(id)) return;
                          for (final f in all) {
                            if (f.parentId == id && !visited.contains(f.id)) {
                              invalid.add(f.id);
                              collectDescendants(f.id, visited);
                            }
                          }
                        }

                        collectDescendants(widget.folder.id);
                        final byParent = <String?, List<Folder>>{};
                        for (final f in all) {
                          if (invalid.contains(f.id)) continue;
                          byParent
                              .putIfAbsent(f.parentId, () => <Folder>[])
                              .add(f);
                        }
                        final ordered = <Folder>[];
                        void visit(String? parentId, int depth) {
                          for (final f
                              in byParent[parentId] ?? const <Folder>[]) {
                            ordered.add(f);
                            visit(f.id, depth + 1);
                          }
                        }

                        visit(null, 0);
                        final destinations = ordered;
                        if (!context.mounted) return;
                        final result = await showDialog<String?>(
                          context: context,
                          builder: (dialogContext) {
                            return AlertDialog(
                              title: Text(
                                AppLocalizations.of(dialogContext)
                                    .moveFolderTitle,
                              ),
                              content: SizedBox(
                                width: double.maxFinite,
                                child: ListView(
                                  shrinkWrap: true,
                                  children: <Widget>[
                                    ListTile(
                                      title: Text(
                                        AppLocalizations.of(dialogContext)
                                            .moveFolderRoot,
                                      ),
                                      onTap: () =>
                                          Navigator.of(dialogContext).pop(''),
                                    ),
                                    for (final folder in destinations)
                                      ListTile(
                                        title: Text(
                                          '${'  ' * _folderDepth(all, folder.id)}${folder.name}',
                                        ),
                                        onTap: () =>
                                            Navigator.of(dialogContext)
                                                .pop(folder.id),
                                      ),
                                  ],
                                ),
                              ),
                              actions: <Widget>[
                                TextButton(
                                  onPressed: () =>
                                      Navigator.of(dialogContext).pop(),
                                  child: Text(
                                    AppLocalizations.of(dialogContext)
                                        .moveFolderCancel,
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                        if (result == null || !context.mounted) return;
                        await repo.moveFolder(
                          widget.folder.id,
                          result.isEmpty ? null : result,
                        );
                      },
                      itemBuilder: (ctx) => <PopupMenuEntry<String>>[
                        PopupMenuItem(
                          value: 'rename',
                          child: Text(strings.renameFolder),
                        ),
                        PopupMenuItem(
                          value: 'move',
                          child: Text(
                            AppLocalizations.of(ctx).moveFolderAction,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(strings.deleteFolder),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            ...children.map(
              (child) => _FolderTreeNode(
                key: ValueKey('folder-node-${child.id}'),
                folder: child,
                depth: widget.depth + 1,
                onFolderTap: widget.onFolderTap,
              ),
            ),
        ],
      ),
    );
  }
}
