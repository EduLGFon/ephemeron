// Tailored setup dialogs for phase-1 home-screen widgets.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/habit_widget_options.dart';
import '../../../data/services/home_widget_data_binder.dart';
import '../../../data/services/matrix_widget_options.dart';
import '../../../domain/tasks/eisenhower.dart';
import '../../../data/services/month_widget_options.dart';
import '../../../data/services/widget_surface_theme.dart';
import '../../../data/services/widget_config_store.dart';
import '../../../features/habits/application/habits_providers.dart';
import '../../../features/tasks/application/tasks_providers.dart';

/// Friendly display labels for phase-1 widget providers.
const Map<String, String> homeWidgetDisplayNames = <String, String>{
  'MonthCalendarWidgetProvider': 'Month calendar',
  'MatrixWidgetProvider': 'Matrix',
  'MatrixCountsWidgetProvider': 'Matrix counts',
  'HabitsTodayWidgetProvider': 'Habits today',
  'HabitsTodayCollectionProvider': 'Habits today list',
  'HabitStreakWidgetProvider': 'Habit streak',
  'HabitCompletionRateWidgetProvider': 'Habit completion',
  'HabitHeatmapWidgetProvider': 'Habit heatmap',
};

String homeWidgetDisplayName(String provider) =>
    homeWidgetDisplayNames[provider] ??
    provider.replaceFirst('WidgetProvider', '');

/// Friendly short descriptions for phase-1 widget catalog entries.
const Map<String, String> homeWidgetDisplayDescriptions = <String, String>{
  'MonthCalendarWidgetProvider': 'Monthly calendar with events and agenda',
  'MatrixWidgetProvider': 'Task matrix by quadrant',
  'MatrixCountsWidgetProvider': 'Task counts by matrix quadrant',
  'HabitsTodayWidgetProvider': "Today's habit progress",
  'HabitsTodayCollectionProvider': 'Check off today\'s habits',
  'HabitStreakWidgetProvider': 'Current streak for a habit',
  'HabitCompletionRateWidgetProvider': 'Habit completion rate',
  'HabitHeatmapWidgetProvider': 'Habit history heatmap',
};

String homeWidgetDisplayDescription(String provider) =>
    homeWidgetDisplayDescriptions[provider] ?? '';

class HomeWidgetSetupDialogs {
  static Future<void> _refresh(WidgetRef ref) async {
    try {
      await ref.read(homeWidgetDataBinderProvider).refreshAll();
    } catch (_) {}
  }

  static Future<void> configureMonth(
    BuildContext context,
    WidgetRef ref,
  ) async {
    var options = await MonthWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    var reset = false;
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Month calendar'),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: Text('Reset to current month')),
                  TextButton(
                    onPressed: () => setSt(() => reset = true),
                    child: Text(reset ? 'Will reset' : 'Reset'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme);
    if (reset) options = options.copyWith(anchorMonthKey: () => null);
    await options.save();
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Month widget updated.')));
    }
  }

  static Future<void> configureMatrix(
    BuildContext context,
    WidgetRef ref,
    WidgetConfigStore store,
    String provider,
  ) async {
    var options = await MatrixWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    var mode = options.mode;
    String? selected = store.get(provider);
    final taskLists = ref.read(taskListsProvider).value ?? const [];
    final lists = [for (final l in taskLists) (l.id, l.name)];
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          provider == 'MatrixCountsWidgetProvider' ? 'Matrix counts' : 'Matrix',
        ),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
              const SizedBox(height: 8),
              const Text('Mode'),
              DropdownButton<MatrixMode>(
                value: mode,
                items: const [
                  DropdownMenuItem(
                    value: MatrixMode.priority,
                    child: Text('Priority'),
                  ),
                  DropdownMenuItem(value: MatrixMode.auto, child: Text('Auto')),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => mode = v);
                },
              ),
              const SizedBox(height: 8),
              const Text('List binding'),
              DropdownButton<String?>(
                value: lists.any((o) => o.$1 == selected) ? selected : null,
                hint: const Text('All (default)'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All (default)'),
                  ),
                  for (final o in lists)
                    DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
                ],
                onChanged: (v) => setSt(() => selected = v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme, mode: mode);
    await options.save();
    await store.set(provider, selected);
    ref.invalidate(widgetConfigStoreProvider);
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Matrix widget updated.')));
    }
  }

  static Future<void> configureHabitsToday(
    BuildContext context,
    WidgetRef ref,
  ) async {
    var options = await HabitWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Habits today'),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme);
    await options.save();
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Habits widget updated.')));
    }
  }

  static Future<void> configureHabitStreak(
    BuildContext context,
    WidgetRef ref,
    WidgetConfigStore store,
  ) async {
    var options = await HabitWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    String? selected = store.get('HabitStreakWidgetProvider');
    final hs = ref.read(habitsProvider(false)).value ?? const [];
    final habits = [for (final h in hs) (h.id, h.name)];
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Habit streak'),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Habit'),
              DropdownButton<String?>(
                value: habits.any((o) => o.$1 == selected) ? selected : null,
                hint: const Text('Best (default)'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Best (default)'),
                  ),
                  for (final o in habits)
                    DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
                ],
                onChanged: (v) => setSt(() => selected = v),
              ),
              const SizedBox(height: 8),
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme);
    await options.save();
    await store.set('HabitStreakWidgetProvider', selected);
    ref.invalidate(widgetConfigStoreProvider);
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Habit widget updated.')));
    }
  }

  static Future<void> configureHabitCompletionRate(
    BuildContext context,
    WidgetRef ref,
    WidgetConfigStore store,
  ) async {
    var options = await HabitWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    var window = options.completionWindowDays;
    String? selected = store.get('HabitCompletionRateWidgetProvider');
    final hs = ref.read(habitsProvider(false)).value ?? const [];
    final habits = [for (final h in hs) (h.id, h.name)];
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Habit completion'),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Habit'),
              DropdownButton<String?>(
                value: habits.any((o) => o.$1 == selected) ? selected : null,
                hint: const Text('All (default)'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All (default)'),
                  ),
                  for (final o in habits)
                    DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
                ],
                onChanged: (v) => setSt(() => selected = v),
              ),
              const SizedBox(height: 8),
              const Text('Window'),
              DropdownButton<int>(
                value: window,
                items: [
                  for (final d in habitCompletionWindowOptions)
                    DropdownMenuItem(value: d, child: Text('$d days')),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => window = v);
                },
              ),
              const SizedBox(height: 8),
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme, completionWindowDays: window);
    await options.save();
    await store.set('HabitCompletionRateWidgetProvider', selected);
    ref.invalidate(widgetConfigStoreProvider);
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Habit widget updated.')));
    }
  }

  static Future<void> configureHabitHeatmap(
    BuildContext context,
    WidgetRef ref,
    WidgetConfigStore store,
  ) async {
    var options = await HabitWidgetOptions.load();
    if (!context.mounted) return;
    var theme = options.theme;
    String? selected = store.get('HabitHeatmapWidgetProvider');
    final hs = ref.read(habitsProvider(false)).value ?? const [];
    final habits = [for (final h in hs) (h.id, h.name)];
    var save = false;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Habit heatmap'),
        content: StatefulBuilder(
          builder: (ctx, setSt) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Habit'),
              DropdownButton<String?>(
                value: habits.any((o) => o.$1 == selected) ? selected : null,
                hint: const Text('First active (default)'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('First active (default)'),
                  ),
                  for (final o in habits)
                    DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
                ],
                onChanged: (v) => setSt(() => selected = v),
              ),
              const SizedBox(height: 8),
              const Text('Theme'),
              DropdownButton<WidgetSurfaceTheme>(
                value: theme,
                items: const [
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.app,
                    child: Text('Match app'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.dark,
                    child: Text('Dark'),
                  ),
                  DropdownMenuItem(
                    value: WidgetSurfaceTheme.transparent,
                    child: Text('Transparent'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setSt(() => theme = v);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              save = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!save || !context.mounted) return;
    options = options.copyWith(theme: theme);
    await options.save();
    await store.set('HabitHeatmapWidgetProvider', selected);
    ref.invalidate(widgetConfigStoreProvider);
    await _refresh(ref);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Habit widget updated.')));
    }
  }
}
