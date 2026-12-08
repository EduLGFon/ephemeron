# Sync Sources

Source-of-truth matrix for Ephemeron cloud-sync parity, based on current code.

## Parity matrix

| Surface | Support level | Provider notes | Units / code |
| --- | --- | --- | --- |
| Google Calendar (calendars/events) | full | Two-way pull/push via Google Calendar API. Shared calendars imported manually. Calendar group pull not implemented. Event attendee type is parsed but not persisted as a first-class field. Event types follow Google event type support (D58). | `app/lib/features/sync/data/google_account_sync.dart`, `sync_engine/*`, `data/mappers/google_mappers.dart` |
| Microsoft Calendar (calendars/events) | full | Two-way pull/push via Microsoft Graph. Shared primary calendars imported manually. Calendar group pull not implemented. Teams meeting fields supported per D59; attendee type parsed not persisted. | `app/lib/features/sync/data/microsoft_sync_engine/*`, `microsoft_shared_calendar_import.dart` |
| Google Tasks (lists/tasks) | full | Two-way. Task notes sync as Google Tasks `notes` string (task field, not a Note entity). | `sync_engine/*`, `data/mappers/google_mappers.dart` |
| Microsoft To Do (lists/tasks) | API-limited | Two-way for owned lists/tasks. Shared To Do lists are API-limited by Microsoft Graph (D62): surface imported/handled where API allows; no unsupported shared-list mutation guarantees. Task notes sync as To Do body string. | `microsoft_sync_engine/tasks_reconcile.dart`, `deletions_reconcile.dart` |
| OneNote (notebooks/sections/pages) | full (with fidelity limits) | Default on when Microsoft account has `Notes.ReadWrite`; can be turned off. Local folders map to sections; nested local folders flatten into section names joined with ` - ` and OneNote-forbidden characters are replaced. Markdown <-> OneNote HTML has fidelity limits. | `features/sync/data/microsoft_notes_sync.dart`, `onenote/reconcile.dart` |
| OneNote native tags | full (contracted) | Tags are represented by `#hashtags` in note body and map to the OneNote/native tag contract only for well-formed HTML/body representations; malformed markup is not force-rewritten. | `onenote/*`, notes tag extraction in note model/repo |
| OneNote resources/attachments | API-limited | Attachments/resources round-trip where Graph resource APIs expose them; binary/resource handling follows current OneNote sync module limits. | `microsoft_notes_sync.dart`, attachment sync paths |
| OneNote ink | API-limited (read-only) | Ink is imported/read as remote content but not edited as ink in-app. Sync must not invent ink edits. | `microsoft_notes_sync.dart`, parity test |
| Contacts (Google People / Microsoft Contacts) | API-limited (read-only import) | Import only after explicit provider sign-in/consent. No contact write-back. Provider-removed contacts soft-deleted locally on next import when absent from provider listing. | `features/sync/data/contacts_sync.dart`, `data/repositories/contacts_repository.dart` |
| Drive/OneDrive backup | full (opt-in) / startup+manual+background; restore on demand | Cloud backup data layer supports upload/download/list for Google Drive appData and OneDrive AppRoot. Uploads (startup automatic, background task, manual trigger) are enabled automatically when a provider account is connected; an explicit off in Settings (`Back up to cloud`) wins and stops uploads while local automatic backups continue. When several accounts are connected the active account that can produce a usable token is used, so stale accounts never shadow a healthy provider. Settings shows backup status (not due, off, no account, failed), a one-tap `Validate cloud backup` check (consent -> account -> token -> read-only appdata list probe) that uploads nothing and reports provider-disabled/denied/unreachable separately, and a `Cloud backups` subsection that lists the latest backup (provider, name, date, size) and restores it after preview and confirmation. Restore requires only a signed-in provider, ignores the upload consent switch, writes a pre-restore local snapshot, and includes habits, habit logs and focus sessions. No backup payload or Google/Microsoft token goes through the backend. Backup names use `ephemeron-backup*`; attachment names sanitized. | `features/sync/data/cloud_storage_sync.dart`, `settings/data/backup_service/*`, `settings/application/cloud_restore_providers.dart`, startup wiring, `sync/application/sync_providers/cloud_startup_lib.dart` |
| Backend (habits/focus) | full | Habits, habit logs, focus sessions only. No Google/Microsoft provider data, no contacts, no notes, no calendar/task payloads cross backend boundary. | `data/remote/backend_sync_api.dart`, `backend_sync_engine/*` |

## Deferred / not implemented

- Calendar group pull: not implemented.
- Event attendee type: parsed where available, not persisted.
- OneNote ink editing: deferred (read-only).
- OneNote history/templates/password/sharing/search API surfaces: deferred (Graph/API limitations or product scope).
- Microsoft shared To Do lists: API-limited (D62); no full parity guarantee beyond what Graph exposes.

## Reconciliation safety (OneNote)

- Deletion safety requires explicit authoritative scope **and** a complete paginated listing for that scope.
- Non-authoritative/incremental/partial listing failures must not widen into deletions.
- Folder/notebook cleanup is scoped to the account (cross-account rows with same remote notebook id are not deleted).

## Backend

- Scope: habits, habit logs, focus sessions only.
- API payloads contain only `habits`, `habitLogs`, and `focusSessions`: [`app/lib/data/remote/backend_sync_api.dart`](../app/lib/data/remote/backend_sync_api.dart).
- Push/pull/merge handles those three collections only: [`app/lib/features/sync/data/backend_sync_engine.dart`](../app/lib/features/sync/data/backend_sync_engine.dart), [`push.dart`](../app/lib/features/sync/data/backend_sync_engine/push.dart), [`pull.dart`](../app/lib/features/sync/data/backend_sync_engine/pull.dart), [`merge.dart`](../app/lib/features/sync/data/backend_sync_engine/merge.dart).
- Google and Microsoft provider data never enter the backend sync path; provider sync rows are handled by their own engines. Cloud backup snapshots are uploaded to and restored from Drive appDataFolder / OneDrive AppRoot directly; the backend never sees them.

## Google

- Scope: Calendar + Tasks, two-way.
- Google account sync runs the Google `SyncEngine` per account: [`app/lib/features/sync/data/google_account_sync.dart`](../app/lib/features/sync/data/google_account_sync.dart), [`app/lib/features/sync/data/sync_engine.dart`](../app/lib/features/sync/data/sync_engine.dart).
- Push/pull and outbox application are implemented in the Google engine parts: [`push.dart`](../app/lib/features/sync/data/sync_engine/push.dart), [`push_apply.dart`](../app/lib/features/sync/data/sync_engine/push_apply.dart), [`push_error.dart`](../app/lib/features/sync/data/sync_engine/push_error.dart).
- Task notes sync as the Google Tasks string `notes` field, mapped to the local task `notes` string; they are not Note entities: [`app/lib/data/mappers/google_mappers.dart`](../app/lib/data/mappers/google_mappers.dart), [`app/lib/data/drift/tables/tasks.dart`](../app/lib/data/drift/tables/tasks.dart).
- Habits have no per-entity Google API and remain on the backend path; the full cloud backup snapshot still includes habits, habit logs and focus sessions for portability and restore.

## Microsoft

- Scope: Calendar + To Do, two-way. OneNote notes sync is enabled by default and can be turned off.
- Microsoft Graph client and models: [`app/lib/features/sync/data/microsoft_graph_client.dart`](../app/lib/features/sync/data/microsoft_graph_client.dart), [`app/lib/domain/microsoft/microsoft_graph_models.dart`](../app/lib/domain/microsoft/microsoft_graph_models.dart).
- Microsoft sync engine orchestrates calendars/events and To Do lists/tasks: [`app/lib/features/sync/data/microsoft_sync_engine.dart`](../app/lib/features/sync/data/microsoft_sync_engine.dart), [`calendars_events.dart`](../app/lib/features/sync/data/microsoft_sync_engine/calendars_events.dart), [`tasks_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/tasks_reconcile.dart), [`deletions_reconcile.dart`](../app/lib/features/sync/data/microsoft_sync_engine/deletions_reconcile.dart).
- Shared primary calendars are not auto-discovered as normal writable calendars; they are imported manually: [`app/lib/features/sync/data/microsoft_shared_calendar_import.dart`](../app/lib/features/sync/data/microsoft_shared_calendar_import.dart).
- Task notes sync as the Microsoft To Do task body mapped to the local task `notes` string; they are not Note entities.
- Habits are excluded from per-entity Microsoft sync and remain on the backend path; the full cloud backup snapshot still includes habits, habit logs and focus sessions.

## Notes

- Notes, folders, and note links are local Drift entities: [`app/lib/data/drift/tables/notes.dart`](../app/lib/data/drift/tables/notes.dart).
- OneNote sync is enabled by default (requires a signed-in Microsoft account with `Notes.ReadWrite`) and can be turned off from Notes. When active, Ephemeron syncs note titles/bodies and folder/section mapping through Microsoft Graph: [`app/lib/features/sync/data/microsoft_notes_sync.dart`](../app/lib/features/sync/data/microsoft_notes_sync.dart).
- OneNote mapping is intentionally limited: local folders map to OneNote sections, nested local folders are flattened into section names, and Markdown is converted to/from OneNote HTML with fidelity limits (rich OneNote formatting may not round-trip exactly).
- When OneNote sync is off, notes remain local-only.
- Note tags are local-only in source form: `#tag` in a note body populates `NoteTags` for local search. Native tag mapping follows the well-formed-HTML contract (no malformed markup rewriting).

## Can notes or habits sync via Google/Microsoft?

- **Habits:** No practical consumer habit API in Google or Microsoft. Keep habits on the Ephemeron backend.
- **Notes:** Google Keep has no supported general consumer sync API for this use. Ephemeron enables OneNote notes sync by default through Microsoft Graph (turn it off from Notes); it requires the `Notes.ReadWrite` scope and has Markdown/HTML fidelity limits.
- **Contacts:** Read-only import only (Google People / Microsoft Contacts). No write-back.
- **Backup:** Cloud backup is supported for Drive/OneDrive with automatic startup (throttled), a manual trigger and on-demand restore from Settings. The full versioned JSON snapshot includes habits, habit logs and focus sessions; Google and Microsoft data never enter the backend.
- **Recommendation:** Keep habits on the backend. Use OneNote sync as an optional portability layer, not as a replacement for the local note model.
