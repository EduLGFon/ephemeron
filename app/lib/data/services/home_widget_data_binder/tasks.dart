part of '../home_widget_data_binder.dart';

// Home widget prints a name, not raw P + number. Stored 4 Max, 3 High,
// 2 Medium, 1 Low, 0 Unclassified. Shared across this library's parts.
String _widgetPriorityLabel(int priority) => switch (priority) {
  4 => 'Max',
  3 => 'High',
  2 => 'Medium',
  1 => 'Low',
  _ => 'Unclassified',
};

String _matrixBody(Map<String, int> counts) => counts.entries
    .map((e) => '${_widgetPriorityLabel(int.parse(e.key))}: ${e.value}')
    .join(' ');

extension HomeWidgetDataBinderTasks on HomeWidgetDataBinder {
  Future<void> _refreshTasks() async {
    try {
      final repo = ref.read(taskRepositoryProvider);
      final listId = await _config('PendingTasksWidgetProvider');
      final tasks = await repo.watchOpen(listId: listId).first;
      final titles = tasks.take(5).map((t) => t.title).toList();
      await _svc.update(
        keyPrefix: 'pending_tasks',
        provider: 'PendingTasksWidgetProvider',
        title: 'Pending tasks',
        body: titles.isEmpty ? 'No pending tasks.' : titles.join('\n'),
      );
      _mark('pending_tasks');
      _mark('pending_tasks_collection');
      await _svc.updateCollection(
        keyPrefix: 'pending_tasks_collection',
        provider: 'PendingTasksCollectionProvider',
        title: 'Pending tasks',
        items: tasks
            .take(5)
            .map((t) => {'id': t.id, 'title': t.title})
            .toList(),
      );
      _mark('pending_tasks_collection');
    } catch (_) {}
  }

  Future<void> _refreshMatrix() async {
    try {
      String theme = 'light';
      bool autoMode = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        theme = WidgetSurfaceTheme.parse(prefs.getString('matrix_widget_theme'))
            .key;
        final rawMode = prefs.getString('matrix_widget_mode');
        autoMode =
            rawMode != null && rawMode.isNotEmpty && rawMode != 'priority';
      } catch (_) {}
      final themeObj = WidgetSurfaceTheme.parse(theme);
      final paletteExtra = (await WidgetPalette.load(themeObj)).extra;
      final matrixListId = await _config('MatrixWidgetProvider');
      final countsListId = await _config('MatrixCountsWidgetProvider');
      await _refreshMatrixFor(
        'matrix',
        matrixListId,
        theme,
        autoMode,
        paletteExtra,
      );
      await _refreshMatrixFor(
        'matrix_counts',
        countsListId,
        theme,
        autoMode,
        paletteExtra,
      );
      _mark('matrix');
      _mark('matrix_counts');
    } catch (_) {}
  }

  Future<void> _refreshMatrixFor(
    String prefix,
    String? listId,
    String theme,
    bool autoMode,
    Map<String, String> paletteExtra,
  ) async {
    final repo = ref.read(taskRepositoryProvider);
    final tasks = await repo.watchOpen(listId: listId).first;
    final now = DateTime.now();

    final quadrantTitles = autoMode
        ? const <String>['Do first', 'Schedule', 'Delegate', 'Eliminate']
        : const <String>['Max', 'High', 'Medium', 'Low'];

    final qCounts = <int>[0, 0, 0, 0];
    final qTasks = <List<String>>[[], [], [], []];
    var unclassified = 0;
    final priorityCounts = <String, int>{};

    for (final t in tasks) {
      int qi = -1;
      if (!autoMode) {
        if (t.priority == 0) {
          unclassified++;
          priorityCounts['0'] = (priorityCounts['0'] ?? 0) + 1;
          continue;
        }
        qi = 4 - t.priority; // 4->0, 3->1, 2->2, 1->3
        if (qi < 0 || qi > 3) {
          unclassified++;
          priorityCounts['0'] = (priorityCounts['0'] ?? 0) + 1;
          continue;
        }
        priorityCounts[t.priority.toString()] =
            (priorityCounts[t.priority.toString()] ?? 0) + 1;
      } else {
        final priority = t.priority;
        final dueDate = DateTime.tryParse(t.dueDate ?? '');
        if (priority == 0 && dueDate == null) {
          unclassified++;
          continue;
        }
        final important = priority >= 2;
        var urgent = false;
        if (dueDate != null) {
          final diff = dueDate.difference(now).inDays;
          urgent = diff <= 2;
        }
        if (important && urgent) {
          qi = 0;
        } else if (important && !urgent) {
          qi = 1;
        } else if (!important && urgent) {
          qi = 2;
        } else {
          qi = 3;
        }
      }
      if (qi < 0 || qi > 3) continue;
      qCounts[qi]++;
      if (prefix != 'matrix_counts' && qTasks[qi].length < 2) {
        qTasks[qi].add(t.title);
      }
    }

    String body;
    if (!autoMode) {
      body = _matrixBody(priorityCounts);
      if (!body.contains('Unclassified')) {
        body = body.isEmpty
            ? 'Unclassified: $unclassified'
            : '$body Unclassified: $unclassified';
      }
    } else {
      final parts = <String>[];
      for (var i = 0; i < 4; i++) {
        parts.add('${quadrantTitles[i]}: ${qCounts[i]}');
      }
      parts.add('Unclassified: $unclassified');
      body = parts.join(' ');
    }

    final extras = <String, String>{
      'theme': theme,
      'mode': autoMode ? 'auto' : 'priority',
      ...paletteExtra,
    };
    for (var i = 0; i < 4; i++) {
      final n = i + 1;
      extras['q${n}_title'] = quadrantTitles[i];
      extras['q${n}_count'] = qCounts[i].toString();
      extras['q${n}_tasks'] = prefix == 'matrix_counts'
          ? ''
          : qTasks[i].join('\n');
    }
    extras['unclassified_count'] = unclassified.toString();

    await _svc.setData(prefix, extras);
    await _svc.updateByPrefix(keyPrefix: prefix, title: 'Matrix', body: body);
  }

  Future<void> _refreshTaskVariants() async {
    try {
      final repo = ref.read(taskRepositoryProvider);
      final tasks = await repo.watchOpen().first;
      final now = DateTime.now();
      final todayKey =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final dueToday = tasks
          .where((t) => (t.dueDate ?? '') == todayKey)
          .toList();
      final overdue = tasks.where((t) {
        final d = t.dueDate;
        return d != null && d.compareTo(todayKey) < 0;
      }).toList();
      final inbox = tasks.where((t) => t.listId == null).toList();
      await _svc.updateByPrefix(
        keyPrefix: 'tasks_due_today',
        title: 'Due today',
        body: dueToday.isEmpty
            ? 'No tasks due today.'
            : dueToday.map((t) => t.title).join('\n'),
      );
      _mark('tasks_due_today');
      await _svc.updateByPrefix(
        keyPrefix: 'inbox_tasks',
        title: 'Inbox',
        body: inbox.isEmpty ? 'Inbox empty.' : '${inbox.length} tasks',
      );
      _mark('inbox_tasks');
      await _svc.updateByPrefix(
        keyPrefix: 'overdue_badge',
        title: 'Overdue',
        body: '${overdue.length}',
      );
      _mark('overdue_badge');
      await _svc.updateByPrefix(
        keyPrefix: 'task_counts',
        title: 'Tasks',
        body: 'Open: ${tasks.length}',
      );
      _mark('task_counts');
    } catch (_) {}
  }
}
