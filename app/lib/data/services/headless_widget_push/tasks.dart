part of '../headless_widget_push.dart';

/// Re-reads open tasks and pushes task widgets. Honors an optional
/// list-id filter.
Future<void> pushTaskWidgets(AppDatabase db, {String? listId}) async {
  try {
    final tasks = await TaskRepository(db).watchOpen(listId: listId).first;
    final titles = tasks.take(5).map((t) => t.title).toList();
    await _push(
      'pending_tasks',
      'PendingTasksWidgetProvider',
      'Pending tasks',
      titles.isEmpty ? 'No pending tasks.' : titles.join('\n'),
    );
    try {
      final items = tasks.take(5).map((t) => {'id': t.id, 'title': t.title});
      await HomeWidget.saveWidgetData<String>(
        'pending_tasks_collection_items',
        encodeCollectionItems(items.toList()),
      );
      await HomeWidget.saveWidgetData<String>(
        'pending_tasks_collection_title',
        'Pending tasks',
      );
      await HomeWidget.updateWidget(
        androidName: 'PendingTasksCollectionProvider',
        qualifiedAndroidName:
            'com.spotnik.ephemeron.PendingTasksCollectionProvider',
      );
    } catch (_) {}
  } catch (_) {}
  // Matrix widgets share the task data; push both providers headlessly.
  try {
    String theme = 'light';
    bool autoMode = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      theme = WidgetSurfaceTheme.parse(prefs.getString('matrix_widget_theme'))
          .key;
      final rawMode = prefs.getString('matrix_widget_mode');
      autoMode = rawMode != null && rawMode.isNotEmpty && rawMode != 'priority';
    } catch (_) {}
    final paletteExtra = await headlessWidgetPaletteExtra(
      WidgetSurfaceTheme.parse(theme),
    );

    final matrixListId = await readWidgetBinding('MatrixWidgetProvider');
    final countsListId = await readWidgetBinding('MatrixCountsWidgetProvider');
    await _pushMatrixHeadless(
      db,
      'matrix',
      matrixListId ?? listId,
      theme,
      autoMode,
      includeTasks: true,
      paletteExtra: paletteExtra,
    );
    await _pushMatrixHeadless(
      db,
      'matrix_counts',
      countsListId,
      theme,
      autoMode,
      includeTasks: false,
      paletteExtra: paletteExtra,
    );
  } catch (_) {}
}

Future<void> _pushMatrixHeadless(
  AppDatabase db,
  String prefix,
  String? listId,
  String theme,
  bool autoMode, {
  required bool includeTasks,
  required Map<String, String> paletteExtra,
}) async {
  try {
    final tasks = await TaskRepository(db).watchOpen(listId: listId).first;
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
        qi = 4 - t.priority;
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
      if (includeTasks && qTasks[qi].length < 2) {
        qTasks[qi].add(t.title);
      }
    }

    String body;
    if (!autoMode) {
      final parts = priorityCounts.entries.map((e) {
        final label = switch (e.key) {
          '4' => 'Max',
          '3' => 'High',
          '2' => 'Medium',
          '1' => 'Low',
          _ => 'Unclassified',
        };
        return '$label: ${e.value}';
      }).toList();
      if (!parts.any((p) => p.startsWith('Unclassified'))) {
        parts.add('Unclassified: $unclassified');
      }
      body = parts.join(' ');
    } else {
      final parts = <String>[];
      for (var i = 0; i < 4; i++) {
        parts.add('${quadrantTitles[i]}: ${qCounts[i]}');
      }
      parts.add('Unclassified: $unclassified');
      body = parts.join(' ');
    }

    final extra = <String, String>{
      'theme': theme,
      'mode': autoMode ? 'auto' : 'priority',
      ...paletteExtra,
    };
    for (var i = 0; i < 4; i++) {
      final n = i + 1;
      extra['q${n}_title'] = quadrantTitles[i];
      extra['q${n}_count'] = qCounts[i].toString();
      extra['q${n}_tasks'] = includeTasks ? qTasks[i].join('\n') : '';
    }
    extra['unclassified_count'] = unclassified.toString();

    await _push(prefix, _providerFor(prefix), 'Matrix', body, extra: extra);
  } catch (_) {}
}

String _providerFor(String prefix) =>
    prefix == 'matrix' ? 'MatrixWidgetProvider' : 'MatrixCountsWidgetProvider';
