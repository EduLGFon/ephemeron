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

2026-12-17 Motorola One Fusion (Android), phase 1 widgets:
- Month calendar: rendered; prev/next anchor shift worked.
- Matrix 2x2: rendered.
- Habits: summary, streak, completion, and heatmap rendered.
- Habits today list: done/undo background toggle updated all habit widgets.
- Deep links: month/day and habits deep links opened expected targets.
- No RemoteViews inflate errors observed.

Follow-up (not verified in this pass): dark/transparent visual pass. Remaining widget families outside phase 1 scope are follow-up, gated on owner approval (phase 2).
