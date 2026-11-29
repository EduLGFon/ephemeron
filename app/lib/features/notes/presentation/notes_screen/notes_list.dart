part of '../notes_screen.dart';

// Renders the folder/note list body for the notes screen.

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
    final folderIndices = <Key, int>{
      for (var i = 0; i < widget.folders.length; i++)
        ValueKey('folder-slot-${widget.folders[i].id}'): i,
    };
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
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _folderSlot(context, i),
                  childCount: widget.folders.length,
                  findChildIndexCallback: (key) => folderIndices[key],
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
          const SliverToBoxAdapter(child: SizedBox(height: DsSpace.x24)),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context) {
    final folderIndices = <Key, int>{
      for (var i = 0; i < widget.folders.length; i++)
        ValueKey('folder-slot-${widget.folders[i].id}'): i,
    };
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
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _folderSlot(context, i),
                  childCount: widget.folders.length,
                  findChildIndexCallback: (key) => folderIndices[key],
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
          const SliverToBoxAdapter(child: SizedBox(height: DsSpace.x24)),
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

  Widget _folderSlot(BuildContext context, int index) {
    final folder = widget.folders[index];
    return Padding(
      key: ValueKey('folder-slot-${folder.id}'),
      padding: const EdgeInsets.only(bottom: DsSpace.x8),
      child: MotionEnter(
        index: index,
        child: PressableScale(
          key: ValueKey('folder-press-${folder.id}'),
          child: _folderRow(context, folder),
        ),
      ),
    );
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

  Widget _folderRow(BuildContext context, Folder folder) {
    final theme = Theme.of(context);
    final strings = NotesStrings.of(context);
    return AppSurface(
      onTap: () => widget.onFolderTap(folder.id),
      padding: const EdgeInsets.fromLTRB(
        DsSpace.x12,
        DsSpace.x4,
        DsSpace.x4,
        DsSpace.x4,
      ),
      child: Row(
        children: [
          Icon(
            Icons.folder_outlined,
            size: DsIcon.md,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: DsSpace.x12),
          Expanded(
            child: Text(
              folder.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          PopupMenuButton<String>(
            tooltip: strings.folderActions,
            onSelected: (value) async {
              if (value != 'delete') return;
              final pending = ref.read(pendingOperationsProvider);
              final opId = await pending.scheduleFolderDelete(folder.id);
              if (!context.mounted) return;
              showUndoSnackBar(
                context,
                strings.deletedFolder(folder.name),
                onUndo: () => pending.cancel(opId),
              );
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              PopupMenuItem(value: 'delete', child: Text(strings.deleteFolder)),
            ],
          ),
        ],
      ),
    );
  }
}
