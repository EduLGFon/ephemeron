# Sync Sources

Source-of-truth matrix for Ephemeron sync, based on current code.

## Matrix

| Data | Backend | Google | Microsoft | Local only |
| --- | --- | --- | --- | --- |
| Habits | Yes | No | No | Stored locally; synced only by backend engine |
| Habit logs | Yes | No | No | Stored locally; synced only by backend engine |
| Focus sessions | Yes | No | No | Stored locally; synced only by backend engine |
| Calendars / events | No | Yes (Calendar) | Yes (Calendar) | Local cache/edits; provider sync per account |
| Task lists / tasks | No | Yes (Tasks) | Yes (To Do) | Local cache/edits; provider sync per account |
| Task notes | N/A | Yes, string field (`notes`) | Yes, string/body field (`body`) | Task note is a task field, not a Note entity |
| Notes (Note entities/folders/links) | No | No | No | Yes |
| Countdowns | No | No | No | Yes |

## Backend

- Scope: habits, habit logs, focus sessions only.
- API payloads contain only `habits`, `habitLogs`, and `focusSessions`: [`app/lib/data/remote/backend_sync_api.dart`](../app/lib/data/remote/backend_sync_api.dart).
- Push/pull/merge handles those three collections only: [`app/lib/features/sync/data/backend_sync_engine.dart`](../app/lib/features/sync/data/backend_sync_engine.dart), [`push.dart`](../app/lib/features/sync/data/backend_sync_engine/push.dart), [`pull.dart`](../app/lib/features/sync/data/backend_sync_engine/pull.dart), [`merge.dart`](../app/lib/features/sync/data/backend_sync_engine/merge.dart).
- Google data never enters the backend sync path; Google sync rows are filtered out by the Google engine: [`app/lib/features/sync/data/sync_engine/push.dart`](../app/lib/features/sync/data/sync_engine/push.dart).

## Google

- Scope: Calendar + Tasks only.
- Google account sync runs the Google `SyncEngine` per account: [`app/lib/features/sync/data/google_account_sync.dart`](../app/lib/features/sync/data/google_account_sync.dart), [`app/lib/features/sync/data/sync_engine.dart`](../app/lib/features/sync/data/sync_engine.dart).
- Task notes sync as the Google Tasks string `notes` field, mapped to the local task `notes` string; they are not Note entities: [`app/lib/data/mappers/google_mappers.dart`](../app/lib/data/mappers/google_mappers.dart), [`app/lib/data/drift/tables/tasks.dart`](../app/lib/data/drift/tables/tasks.dart).
- Habits are excluded from Google sync; the backend owns habit/focus entities.

## Microsoft

- Scope: Calendar + To Do tasks only.
- Microsoft sync pulls calendars/events and To Do lists/tasks through Graph: [`app/lib/features/sync/data/microsoft_sync_engine.dart`](../app/lib/features/sync/data/microsoft_sync_engine.dart), [`calendars_events.dart`](../app/lib/features/sync/data/microsoft_sync_engine/calendars_events.dart), [`tasks_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/tasks_reconcile.dart).
- Task notes sync as the Microsoft To Do task body mapped to the local task `notes` string; no Note entities: [`app/lib/features/sync/data/microsoft_sync_engine/tasks_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/tasks_reconcile.dart).
- Habits are excluded from Microsoft sync.

## Notes

- Notes, folders, and note links are local Drift entities: [`app/lib/data/drift/tables/notes.dart`](../app/lib/data/drift/tables/notes.dart).
- There is no backend/Google/Microsoft note sync path in current sync engines; note pending operations are local queue handling, not remote note sync: [`app/lib/features/sync/application/pending_operations.dart`](../app/lib/features/sync/application/pending_operations.dart).

## Can notes or habits sync via Google/Microsoft?

- **Habits:** No practical consumer habit API in Google or Microsoft. Keep habits on the Ephemeron backend.
- **Notes:** No. Google Keep has no supported general consumer sync API for this use; OneNote is available through Microsoft Graph but would require new OAuth scopes, plus page/section/notebook mapping and conflict rules that do not match Ephemeron's local Note model.
- **Recommendation:** Keep habits on the backend. If cross-device notes are needed, extend the Ephemeron backend with a notes sync contract instead of mapping notes to Google Keep/OneNote.
