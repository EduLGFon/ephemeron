# Home-screen widgets

Phase 1 covers Android home-screen widgets rendered with native RemoteViews.
Dart pushes data through `HomeWidgetPreferences` (prefix `<name>_`); Android providers read the same keys.

## Theme and palette

- Default theme is **Match app** (`app`), resolved from app settings (brightness/accent/background). Explicit **Light**, **Dark**, and **Transparent** overrides remain supported.
- Dart resolves a `WidgetPalette` (pure resolver) and pushes palette extras per widget prefix: `bg`, `surface_alt`, `on_surface`, `on_surface_variant`, `outline`, `accent`, `on_accent`, `accent_soft`, `is_dark` (`1`/`0`).
- Native providers read palette keys via `EphemeronWidgetPalette.from(...)` with legacy `<prefix>_theme` fallbacks (light/dark/transparent) for older payloads.
- Appearance/settings changes schedule a widget refresh so palette updates reach widgets.

## Phase 1 families

- Month calendar (`month_calendar`): 6-week month grid (adjacent-month days dimmed, rotating weekday header, today accent, selected-day highlight), per-day event/habit pills, and a compact selected-day agenda.
- Matrix (`matrix`) and Matrix counts (`matrix_counts`): 2x2 tonal quadrant cards with priority colors, title/count/tasks (tasks hidden for counts).
- Habits today summary (`habits_today`), Habits today list (`habits_today_collection`).
- Habit streak (`habit_streak`), Habit completion (`habit_completion_rate`), Habit heatmap (`habit_heatmap`).

## Month payload and interactions

- Existing keys kept: `year`, `month`, `first_day`, `event_days`, `today_key`, `month_key`, `theme`, `title`, `body`.
- `days`: JSON object keyed `yyyy-MM-dd` for all 42 grid cells (including adjacent months). Each value carries `events` (`title`, `color` `#AARRGGBB`, `time`, `allDay`) and `habits` (`name`, `done`, `skipped`). Events sort all-day then start time; habit pills render with done/pending/skipped markers.
- `selected_key`: `yyyy-MM-dd` selection (kept when in shown month, else today if shown, else month start).
- Selection: tapping a day broadcasts `ephemeron://widget-select/month/<dateKey>`; `MonthWidgetActionReceiver` (exported=false) validates the key, writes `month_calendar_selected_key` to `HomeWidgetPreferences`, and re-renders month widgets (no app launch).
- Responsive tiers (by widget min height): short widgets hide agenda/pills; medium shows limited pills; tall shows agenda + up to 2 pill/agenda rows with overflow `+N more`.
- Agenda shows selected-day header and up to 2 rows, or "Nothing on this day"; agenda/header/rows open the app at that day.

## Settings

Per-widget-type options are stored in SharedPreferences and `WidgetConfigStore` bindings:
- Month: `month_widget_theme` (default `app`), `month_widget_anchor`
- Matrix: `matrix_widget_theme` (default `app`), `matrix_widget_mode`; bindings `widget_config_MatrixWidgetProvider`, `widget_config_MatrixCountsWidgetProvider`
- Habits: `habit_widget_theme` (default `app`), `habit_widget_completion_window`; bindings for streak/completion/heatmap providers.

## Deep links

- `ephemeron://widget/month/{today,prev,next,day/YYYY-MM-DD}`
- `ephemeron://widget-select/month/<dateKey>` (internal day-selection broadcast, handled by receiver)
- `ephemeron://widget/matrix`
- `ephemeron://widget/habits`
- `ephemeron://widget/tasks`, `ephemeron://widget/calendar`

## Device verification

2026-12-17/18 Motorola One Fusion (Android 11, debug build, light theme with synthetic data), phase 1 widgets:
- Month calendar: full 6-week grid, rotating weekday labels, today accent circle, selected-day tint, out-of-month dimmed days, colored habit/event pill titles, selected-day agenda header/row, prev/next/Today controls; in-widget selection and deep links wired. Today chip background sizing fixed in follow-up.
- Matrix / Matrix counts: tonal surface cards with priority-colored 1dp borders and titles, readable counts and task/Empty text, header mode + unclassified subtitle.
- Habits today summary / Habit completion / Habit streak: rounded panel, centered ring progress with value inside, title and footer subtitle legible.
- Habit heatmap: rounded tonal panel and rounded cells, title/subtitle.
- Habits today list: rounded tonal rows, circle indicator, accent Done chip, empty state message.
- Widgets followed app light palette (warm panel, Ember accent) from app settings; dark/amoled/transparent palettes covered by widget_palette unit tests and legacy fallback values.
- No RemoteViews inflate errors observed. Device app data was cleared during troubleshooting; verification used fresh synthetic task/habit data (no local backup).

## Follow-up

- Remaining legacy widget families outside phase 1 (pending tasks, notes, countdowns, and other non-phase-1 widgets) still use the generic shell and need the same app-aware palette/native-layout polish; gated on owner approval (phase 2).
- iOS WidgetKit widgets remain out of scope (see docs/IOS_WIDGETS.md).
