# Home-screen widgets

Phase 1 covers Android home-screen widgets rendered with native RemoteViews.
Dart pushes data through `HomeWidgetPreferences` (prefix `<name>_`); Android providers read the same keys.

## Phase 1 families

- Month calendar (`month_calendar`): month grid with event markers and prev/next/today/day actions.
- Matrix (`matrix`) and Matrix counts (`matrix_counts`): quadrant titles/counts/tasks.
- Habits today summary (`habits_today`), Habits today list (`habits_today_collection`).
- Habit streak (`habit_streak`), Habit completion (`habit_completion_rate`), Habit heatmap (`habit_heatmap`).

## Settings

Per-widget-type options are stored in SharedPreferences and `WidgetConfigStore` bindings:
- Month: `month_widget_theme`, `month_widget_anchor`
- Matrix: `matrix_widget_theme`, `matrix_widget_mode`; bindings `widget_config_MatrixWidgetProvider`, `widget_config_MatrixCountsWidgetProvider`
- Habits: `habit_widget_theme`, `habit_widget_completion_window`; bindings for streak/completion/heatmap providers.

## Deep links

- `ephemeron://widget/month/{today,prev,next,day/YYYY-MM-DD}`
- `ephemeron://widget/matrix`
- `ephemeron://widget/habits`
- `ephemeron://widget/tasks`, `ephemeron://widget/calendar`

## Device verification

Android device testing is pending adb authorization; host tests and Android debug build are the verification for this phase.
