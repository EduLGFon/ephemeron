# Sync Sources

Source-of-truth matrix for Ephemeron sync, based on current code.

## Matrix

| Data | Backend | Google | Microsoft | Local only |
| --- | --- | --- | --- | --- |
| Habits | Yes | No | No | Stored locally; synced only by backend engine |
| Habit logs | Yes | No | No | Stored locally; synced only by backend engine |
| Focus sessions | Yes | No | No | Stored locally; synced only by backend engine |
| Calendars / events | No | Yes (Calendar, two-way) | Yes (Calendar, two-way) | Local cache/edits; provider sync per account |
| Shared primary calendars | No | Yes (manual import) | Yes (manual import) | Imported/shared calendars are read according to provider/source rules |
| Task lists / tasks | No | Yes (Tasks, two-way) | Yes (To Do, two-way) | Local cache/edits; provider sync per account |
| Task notes | N/A | Yes, string field (`notes`) | Yes, string/body field (`body`) | Task note is a task field, not a Note entity |
| Notes (Note entities/folders/links) | No | No | Default on (OneNote, two-way) | Yes when OneNote sync is off |
| Countdowns | No | No | No | Yes |

## Backend

- Scope: habits, habit logs, focus sessions only.
- API payloads contain only `habits`, `habitLogs`, and `focusSessions`: [`app/lib/data/remote/backend_sync_api.dart`](../app/lib/data/remote/backend_sync_api.dart).
- Push/pull/merge handles those three collections only: [`app/lib/features/sync/data/backend_sync_engine.dart`](../app/lib/features/sync/data/backend_sync_engine.dart), [`push.dart`](../app/lib/features/sync/data/backend_sync_engine/push.dart), [`pull.dart`](../app/lib/features/sync/data/backend_sync_engine/pull.dart), [`merge.dart`](../app/lib/features/sync/data/backend_sync_engine/merge.dart).
- Google and Microsoft provider data never enter the backend sync path; provider sync rows are handled by their own engines.

## Google

- Scope: Calendar + Tasks, two-way.
- Google account sync runs the Google `SyncEngine` per account: [`app/lib/features/sync/data/google_account_sync.dart`](../app/lib/features/sync/data/google_account_sync.dart), [`app/lib/features/sync/data/sync_engine.dart`](../app/lib/features/sync/data/sync_engine.dart).
- Push/pull and outbox application are implemented in the Google engine parts: [`push.dart`](../app/lib/features/sync/data/sync_engine/push.dart), [`push_apply.dart`](../app/lib/features/sync/data/sync_engine/push_apply.dart), [`push_error.dart`](../app/lib/features/sync/data/sync_engine/push_error.dart).
- Task notes sync as the Google Tasks string `notes` field, mapped to the local task `notes` string; they are not Note entities: [`app/lib/data/mappers/google_mappers.dart`](../app/lib/data/mappers/google_mappers.dart), [`app/lib/data/drift/tables/tasks.dart`](../app/lib/data/drift/tables/tasks.dart).
- Habits remain backend-only; the backend owns habit/focus entities.

## Microsoft

- Scope: Calendar + To Do, two-way. OneNote notes sync is enabled by default and can be turned off.
- Microsoft Graph client and models: [`app/lib/features/sync/data/microsoft_graph_client.dart`](../app/lib/features/sync/data/microsoft_graph_client.dart), [`app/lib/domain/microsoft/microsoft_graph_models.dart`](../app/lib/domain/microsoft/microsoft_graph_models.dart).
- Microsoft sync engine orchestrates calendars/events and To Do lists/tasks: [`app/lib/features/sync/data/microsoft_sync_engine.dart`](../app/lib/features/sync/data/microsoft_sync_engine.dart), [`calendars_events.dart`](../app/lib/features/sync/data/microsoft_sync_engine/calendars_events.dart), [`tasks_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/tasks_reconcile.dart), [`deletions_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/deletions_reconcile.dart).
- Shared primary calendars are not auto-discovered as normal writable calendars; they are imported manually: [`app/lib/features/sync/data/microsoft_shared_calendar_import.dart`](../app/lib/features/sync/data/microsoft_shared_calendar_import.dart).
- Task notes sync as the Microsoft To Do task body mapped to the local task `notes` string; they are not Note entities.
- Habits are excluded from Microsoft sync and remain backend-only.

## Notes

- Notes, folders, and note links are local Drift entities: [`app/lib/data/drift/tables/notes.dart`](../app/lib/data/drift/tables/notes.dart).
- OneNote sync is enabled by default (requires a signed-in Microsoft account with `Notes.ReadWrite`) and can be turned off from Notes. When active, Ephemeron syncs note titles/bodies and folder/section mapping through Microsoft Graph: [`app/lib/features/sync/data/microsoft_notes_sync.dart`](../app/lib/features/sync/data/microsoft_notes_sync.dart).
- OneNote mapping is intentionally limited: local folders map to OneNote sections, nested local folders are flattened into section names, and Markdown is converted to/from OneNote HTML with fidelity limits (rich OneNote formatting may not round-trip exactly).
- When OneNote sync is off, notes remain local-only.
- Note tags are local-only: `#tag` in a note body populates `NoteTags` for local search and is not sent to OneNote.

## Can notes or habits sync via Google/Microsoft?

- **Habits:** No practical consumer habit API in Google or Microsoft. Keep habits on the Ephemeron backend.
- **Notes:** Google Keep has no supported general consumer sync API for this use. Ephemeron enables OneNote notes sync by default through Microsoft Graph (turn it off from Notes); it requires the `Notes.ReadWrite` scope and has Markdown/HTML fidelity limits.
- **Recommendation:** Keep habits on the backend. OneNote sync can be turned off; use it as an optional portability layer, not as a replacement for the local note model.
