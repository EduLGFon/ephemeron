# Entity detail panes

Each entity kind opens a tailored action pane inside the FAB pill (`openQuickAddDetailContext`, `QuickCreateMode.detail`). Tapping an entity in calendar, today (including countdown cards), tasks/matrix, notes, countdowns or search opens its detail pane; the Habits row menu also exposes Details for the selected day. Edit switches the same pill to the editor. The pane reads live Drift streams so quick actions update in place.

- Event: `EventDetailPane` / `EventDetailsBody` (source, move calendar, location, Meet join/copy, description note, reminders/categories, attachments, attendees, linked notes, linked countdowns, add note, edit/delete with recurring scope).
- Task: `TaskDetailPane` (source and when, priority/pinned/recurring/tags/notes, subtasks, complete/undo, won't do, skip occurrence, schedule next free slot, pin, reschedule today/tomorrow/next week, move to list, duplicate, delete with undo; projected recurring occurrences complete per occurrence).
- Habit: `HabitDetailPane` (name, day, reminder time, goal progress, mark concluded, add/subtract increment, skip/unskip, edit, open habits).
- Note: `NoteDetailPane` (title, folder, updated date, pinned and hashtag chips, Markdown preview with checklist toggle, pin/unpin, copy Markdown, duplicate, linked event or missing-event state, delete with undo).
- Countdown: `CountdownDetailPane` (relative day label, date, yearly/show-age chips, alert time and alarm style, notes, linked target tile, repeat yearly/show age toggles, delete with undo).

Switching entity type from a detail or edit pane returns the pill to create mode for the new type. Entering edit from the note detail pane opens the note editor directly; opening a note in edit mode without that flag keeps the read preview default.

No schema or migration change. Verification: `dart format .`, `flutter analyze`, `flutter test` (case `entity_detail_panes_case`).
