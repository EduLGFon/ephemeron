# The Stream (v3) UI - Status

## What it is

The app's time-centric "Stream" UI, retained as an optional secondary surface.
It is registered inside `AppShell` as branch 8 (index 8) after the five primary
and three secondary destinations.

- Route: `/stream/<yyyy-MM-dd>/<zoom>` (zoom is `day`/`week`/`month`/...),
  registered in `app/lib/app/router/app_router.dart`.
- Opt-in: `settings.streamEnabled` is additive and defaults to `false`. When
  off, More and the sidebar hide Stream, direct `/stream/...` redirects to
  `/today`, legacy `/tab7` maps to Today and session restore never opens it.
- When enabled, the More sheet and the expanded sidebar show a Stream entry.
  Unsupported zoom levels canonicalize to `day` and valid ones lowercase in the
  router redirect.
- Session restore migrates `session.navVersion <2` from the legacy tab order
  and never opens a disabled Stream. A fresh install lands on `/today`.
- The compile-time `STREAM_UI` flag and `stream_flags.dart` have been removed.

## What exists and is merged

- Design tokens/themes: `app/lib/features/stream/design/` (tokens, palette,
  theme, theme mode with light/dark/true-black/system + persisted mode) and
  `application/stream_theme_provider.dart`, `stream_theme_preferences.dart`.
- Time viewport: `engine/stream_time_viewport.dart`, `engine/time_viewport.dart`,
  `engine/stream_mark_layout.dart`, `engine/mark_culler.dart`.
- Day canvas + gesture region: `presentation/day/` (day_canvas, painter, style,
  day_gestures).
- Chrome: `presentation/chrome/` (now_line, time_rail, breadcrumb, scrubber).
- Day mark mapper/providers: `application/stream_day_mark.dart`,
  `stream_mark_mapper.dart`, `stream_day_providers.dart`; `data/fake_marks.dart`.
- Capture parser (pure, pt/en, 50+ table cases): `capture/` (capture_parser*).
- Capture bar + preview chips: `presentation/capture/`.
- Command palette + parser + fuzzy matcher: `presentation/commands/`.
- Tray strip + panel: `presentation/tray/`.
- Slipped trail + triage: `presentation/slipped/`.
- Peek inline editor: `presentation/peek/`.
- Agenda lens: `presentation/agenda/`.
- Focus timer + band: `presentation/focus/`.
- Countdown landmarks + edge chips: `presentation/countdowns/`.
- Habit gutter + streak line: `presentation/habits/`.
- Gesture school overlay: `presentation/school/`.
- Designed states (empty/error/offline/skeleton): `presentation/states/`.
- Platform capabilities + feedback adapter: `presentation/platform/`.
- Week + month + year level views: render through `StreamLevelHost` on the
  day surface (viewport/canvas).
- Day surface shell: centered Now line, rail, scrubber, Now pill, header, route
  (`presentation/stream_placeholder_screen.dart`, `stream_route_params.dart`).
- Mounted on the day surface: capture bar, command palette, tray drag-to-schedule,
  peek inline editor, slipped triage, agenda toggle, gesture school, focus mode
  controls, habit gutter, countdown landmarks, week/month level switching, year
  level, settings sheet, and permission banners.
- Priority collapse: Max/High maps stored priorities 4 and 3 to Stream High while
  preserving source priority.
- Structure: week/month painters, `_mapRow`, and cluster layout split; Google
  Calendar palette shared from `core/design/calendar_palette.dart` (calendar
  presentation and Stream mapper).
- Progressive hints: one dismissible first-use hint at a time, persisted in
  SharedPreferences, gated by surface availability (`presentation/hints/`).

## Not yet wired

- None of the planned component units remain unmounted.

## Verification status

- Full suite green (2026-12-04): 2355 passed, 1 skipped (serial `flutter test`).
- Targeted and full suite green after the focus cold-start, progressive-hint,
  and sync-lease changes.
- Phase 0 performance budgets (frame build/raster, cold start, memory, 2000-mark
  scroll) are UNMEASURED; no Android device or emulator is available. Do not
  claim measurements.

## Data-model gaps (suggested only, no schema change)

- Task time-block/duration is derived from `plannedStart`/`plannedEnd`, not a
  first-class field.
- Countdown `targetDate` is nullable (`app/lib/data/drift/tables/misc.dart`).
- Focus sessions have no range `StreamProvider`; range query is a `Future`
  (`sessionsInRange`).
- There is no existing app-level `ThemeMode`; the Stream adds its own persisted
  mode (`stream_theme_mode.dart`).
- Habit time-of-day exists as `timeMinutes` (nullable int).
- Notes are plain text in the editor.

## How to run and verify

- Run: `flutter run` from `app/`; `/` opens Today. Enable Settings > Stream,
  then open Stream from More (compact/medium) or the sidebar (expanded), or
  navigate directly to `/stream/<yyyy-MM-dd>/day`. With Stream disabled,
  `/stream/...` redirects to `/today`.
- Targeted: `flutter test test/cases/<file>_case.dart`.
- Codegen: `dart run tools/gen_test_runner.dart`, `flutter gen-l10n`.
- Analyze: `flutter analyze`.
- Tests: `flutter test` (serial; concurrent runs contend on the tool lock).
