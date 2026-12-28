# Bug audit and remediation plan

Date: 2026-12-28. Scope: Flutter app (`app/lib`, native Android alarm code), persistence, sync, domain logic, FAB/detail panes, routing and tests.

Method: baseline `flutter analyze` (clean) and `flutter test` (2376 passed, 1 skipped) were green before this audit. Six scoped read-only reviews plus independent follow-up inspection checked domain, data, sync, navigation/tasks/calendar, FAB/notes/habits, and alarms/widgets. Findings below exclude documented accepted limits in `TODO.md` and `DECISIONS.md` unless a new concrete defect is involved.

Confidence labels:
- Reproduced: executed against old code or verified by a regression test that targets the old branch.
- Code-verified: failure path traced end to end in source; timing or provider behavior noted where it needs an integration check.
- Device follow-up: native Android background engine or power behavior also needs a device check.

## 1. Fixed in this pass

These were local, low-risk fixes with regression tests. No schema or Drift migration change was made.

| ID | Fixed defect | Main code / test coverage |
| --- | --- | --- |
| F01 | `FREQ=WEEKDAYS` is emitted by the UI but expanded to nothing, vanishing from calendars and stopping recurring tasks. Also mapped outbound `FREQ=WEEKDAYS` to RFC `FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR` for Google Calendar and Microsoft Graph so providers do not reject it. | `domain/recurrence/recurrence_rule/matcher.dart`, `recurrence_rule.dart`, `data/mappers/google_event_mapper.dart`, `microsoft_sync_engine/calendars_events.dart`; `recurrence_case.dart`, `microsoft_events_two_way_case.dart` |
| F02 | Recurrence DST/calendar math: `WEEKLY;INTERVAL>1` truncated 6d23h weeks across spring-forward; `cursor.add(Duration(days:1))` produced two identical Nov 1 rows on a 25-hour fall-back day; `_weekStart` used 24-hour subtraction. Replaced with UTC calendar-day stepping/comparison and exact weekday serial math for `WEEKDAYS;INTERVAL`. | `recurrence_rule/expander.dart`, `matcher.dart`; `recurrence_case.dart` (also run with `TZ=America/New_York`) |
| F03 | RRULE filters/parsing: `BYMONTH`, `BYMONTHDAY` and `BYDAY` were ignored for `DAILY`/`WEEKLY`; `MONTHLY` combined `BYMONTHDAY` and `BYDAY` by shadowing instead of union; lowercase `BYDAY=tu` became Monday; non-numeric `BYMONTHDAY`/`BYMONTH`/`BYSETPOS` threw `FormatException`. | `recurrence_rule.dart`, `matcher.dart`; `recurrence_case.dart` |
| F04 | Weekday habit with `weekdaysMask == 0` hung `currentStreak` forever; interval habit day differences truncated across DST; local-day stepping used fixed 24-hour durations. | `domain/habits/streaks.dart`; `date_time_regressions_case.dart` |
| F05 | `daysUntil` and Eisenhower urgency truncated elapsed hours rather than comparing calendar dates (countdown due tomorrow reported 0 days; tasks due in 3 calendar days became urgent after 23:00). | `domain/countdowns/countdown.dart`, `domain/tasks/eisenhower.dart`; `date_time_regressions_case.dart` |
| F06 | Natural parser parsed `12am` as noon, rolled `25h`/`25:99` into the next day, and matched `am` inside `9amazing`. | `domain/parsing/natural_date_parser.dart`; `parser_case.dart` |
| F07 | Local-midnight plus/minus `Duration(days:...)` shifted across 23h/25h DST days: quick-task Today/Tomorrow/+7 wheel and presets, focus credited-day UTC window (wrong hour bounds on 23h/25h days), `nextLocalMidnight`, rolling 7-day goal keys, and habit-stats yesterday key. Canonical `addCalendarDays` moved to `core/time/time.dart` with `quick_add_draft.dart` re-exporting it. | `core/time/time.dart`, `focus_providers.dart`, `focus_goal_credit.dart`, `today_plan.dart`, `compact_task.dart`, `habits_stats_screen.dart`; `date_time_regressions_case.dart` |
| F08 | `purgeTask` failed with FK `787` on tasks with checklist items or task attachments, leaving the trash row and a durable purge op that retried forever. Now clears both child tables (plus `taskTags`) inside the same transaction. | `data/repositories/task_repository/trash.dart`; `task_repository_lifecycle_case.dart` |
| F09 | `exportJson` read tables in 22 separate non-transactional selects, allowing torn snapshots during concurrent sync writes. Now all exported selects run in one read transaction. | `features/settings/data/backup_service.dart`; existing backup round-trip suite |
| F10 | Google `eventsList` and `tasksList` silently returned partial data at 50 pages; tasks then advanced `updatedMin` past unseen rows and full event resync could delete rows beyond page 50. `calendarList` only printed. All three now throw on an unconsumed `nextPageToken`; `taskLists()` now follows `nextPageToken` and also throws at the cap. | `data/remote/google_api_client/calendar.dart`, `tasks.dart`; `calendar_list_pagination_case.dart` |
| F11 | Microsoft Graph and cloud HTTP transports retried `POST` (and `DELETE`) after 429/5xx; cloud also retried after timeout/connection failure. A create committed before a 503/timeout could be replayed into duplicate events, tasks, pages or Drive backups. Retries now restricted to `GET`/`PUT`/`PATCH`. | `microsoft_graph_client.dart`, `cloud_storage_sync.dart`; `microsoft_graph_case.dart`, `cloud_storage_sync_case.dart` |
| F12 | OneDrive `listBackups` read only one unordered 200-item page, so note attachments or file volume could push the newest backup off page 1 and restore an older snapshot. Now follows `@odata.nextLink` with a 50-page cap and rejects non-HTTPS or cross-host links. | `cloud_storage_sync.dart`; `cloud_storage_sync_case.dart` |
| F13 | Habit alarm candidates used unpadded `id@2026-1-5` sourceIds, so Done/+1 on days 1-9 wrote invisible `2026-1-5` logs and day-cancel lookups missed rows. Candidates now emit `habitDateKey` keys; action/cancel paths normalize legacy keys and match both spellings. | `alarm_repository/habits.dart`, `management.dart`, `alarm_action_handler.dart`, `domain/habits/date_key.dart`, `data/services/alarm_cancel.dart`; `alarm_repository_case.dart` |
| F14 | Countdown `alertTimeMin` was built with `DateTime.utc`, firing at 09:00 UTC instead of local 09:00 in every non-UTC zone. Now local wall time; out-of-range minute values skipped. | `alarm_repository/countdowns.dart`; `alarm_repository_case.dart` (verified under `TZ=America/New_York`) |
| F15 | `AlarmActionHandler` dropped concurrent Done/+1 payloads while `_processing` was true. Replaced with a sequential error-isolating `SerialPayloadQueue`. | `alarm_action_handler.dart`; `alarm_notification_actions_case.dart` |
| F16 | Dart `snoozeRequest` hardcoded `useAlarmClock: false` even for full-screen presets. Now uses `preset.needsAlarmClock` (native snooze half remains in B07). | `alarm_repository/management.dart`; `alarm_notification_actions_case.dart` |
| F17 | Fallback desktop/web `dueAlarms` had no `ORDER BY`, and overlapping poll/`_reconcileThenCheck` calls could fire the same row twice (`_showing` only set on dialogs, not snackbars/beep path). Added ascending `fireAtUtc` order, `_checking` in-flight guard and `_showing` `try/finally`. | `alarm_repository/management.dart`, `fallback_alarm_engine.dart` |
| F18 | `habitByIdProvider` was a non-invalidated `FutureProvider.family`, leaving habit detail and focus views showing old names/goals/reminders after an edit. Converted to a Drift `watchSingleOrNull` `StreamProvider.family` (`watchHabitById`). | `data/repositories/habit_repository/habits.dart`, `habits_providers.dart`; `entity_detail_panes_case.dart` |
| F19 | `smartListTasksProvider` was a non-autoDispose family keyed by a mutable `SmartList` value, keeping edited/deleted smart-list subscriptions alive. Made `autoDispose.family`. | `features/tasks/application/tasks_providers.dart` |
| F20 | `PillShell._close` `reverse().whenComplete` did not check `_closing`; a rapid reopen stopped the animation and then the stale callback hid the portal. Callback now returns when `!_closing`. | `pill_shell.dart`; `fab_shell_case.dart` |
| F21 | Task detail `Move to list` called `onClose()` even when the picker returned `false` (cancelled or same list). Now closes only after a real move. | `detail/task_detail_pane.dart`; `entity_detail_panes_case.dart` |
| F22 | Countdown card delete timer was untracked and dropped the delete if `_CountdownGrid` unmounted during the fade. Timers are tracked/cancelled; pending deletes commit on dispose using a pre-resolved `PendingOperations` reference (no unsafe ancestor `ref` lookup during dispose). | `countdowns_screen.dart`; `countdowns_screen_case.dart` |
| F23 | Leaked `TextEditingController`s in smart-list editor, create/edit task list dialogs and new-calendar dialog. Added disposal after dialog completion/close. | `smart_list_editor_sheet.dart`, `task_list_dialogs/*`, `calendar_settings_screen.dart` |

## 2. Remaining plan, ordered by priority

Work packages are independent unless a dependency is stated. Each package should land as its own Conventional Commit with tests before moving to the next. Do not bundle schema migrations into UI-only packages.

### P0: data loss, restore failure, cross-entity corruption

#### B01 - Make backup export/restore complete, FK-safe and versioned
Status: code-verified and reproduced with a Flutter test script. Self-roundtrip on a database containing one note hashtag failed with `SqliteException(787) ... FOREIGN KEY constraint failed`.

Evidence:
- `features/settings/data/backup_service.dart:81-117,137-208,212-238` and `backup_service/companions.dart`.
- Export omits 22 schema tables present in `AppDatabase` or leaves them uncleared on restore: notably `note_tags`, `one_note_pages`, `one_note_page_tags`, `one_note_resources`, `one_note_notebooks`, `one_note_sections`, `one_note_sync_cursors`, `event_attachments`, `task_checklist_items`, `task_attachments`, `contacts`, `pending_operations`, `cloud_backups`, `cloud_attachments`.
- Restore deletes `notes`, `tags`, `tasks`, `events` while uncleared FK children still reference them: `note_tags.note_id` and `.tag_id` (`drift/tables/notes.dart:53-54`), `one_note_pages.note_id` (`notes.dart:115`), `one_note_resources.attachment_id` (`notes.dart:152-154`), `task_checklist_items.task_id` and `task_attachments.task_id` (`drift/tables/tasks.dart:134,149`). Any restore into a non-empty real user DB with tags/checklists/OneNote links can roll back.
- Omitted columns are silently reset to null/default: calendars `microsoftAccount`, `shared`, `timeZone`, `defaultRemindersJson`, `workingHoursJson`, `calendarGroup`; events `microsoftAccount`, `createMeet`, `showAs`, `eventType`, `conferenceJson`, `organizerJson`, `createdUtc`, `updatedUtc`; tasks `microsoftAccount`, `startDate`, `orderPosition`, `bodyContentType`, `remoteRecurrenceJson`; task lists and tags Microsoft/remote fields; notes `microsoftAccount`, `onenoteNotebookId`, `onenoteSectionId`; folders Microsoft/OneNote fields (audit all generated columns mechanically instead of relying on this list). Lost `shared` or account stamps can expose shared rows to wrong reconciliation/deletion rules; lost Microsoft `remoteId`/account stamps make synced tasks and events look unlinked.
- Restoring raw `outbox`/`sync_state` while leaving `pending_operations` behind mixes pre-restore undo timers and stale cursors with restored rows. Pending operations can later execute against different restored entities with reused IDs.
- Comment at `backup_service.dart:1-4` claims attachment rows are included, but only generic `attachments` rows are, not `event_attachments`/`task_attachments`.

Plan:
1. Inventory every table and every generated column. Classify each into: (a) authoritative user data to export and restore (including event/task checklists and attachment metadata and all Microsoft/account/shared columns); (b) derived/local cache to clear child-first and deterministically rebuild (`noteTags` via `NoteTags` extraction from restored bodies, `occurrence_cache`, `alarms_index`); (c) provider sync cache/cursors to either round-trip scoped to matching accounts or explicitly clear and relink on the next pull (`one_note_*` mappings). Never clear an authoritative table whose rows are not in the payload.
2. Build an explicit `clearOrder` and `insertOrder` from FK dependencies and assert every non-derived FK child of a cleared table is itself cleared or exported. Also handle `pending_operations`, `sync_locks` and whether `outbox`/`sync_state` belong in a portable backup. Recommended: do not restore provider push queues or incremental cursors from a different device; clear them and mark restored rows needing push with a fresh baseline pull plan, subject to owner decision on offline-unsynced edits. Preserve user offline edits by keeping local create/update intents only after explicit mapping.
3. Bump format `version` to `2` (keep reading `version == 1` by treating missing v2 keys as empty and applying the same safe rebuild rules; keep rejecting unknown future versions). Add schema-level tests that serialize a map entry for every non-cache `db.allTables` table and every non-generated column.
4. Pre-restore local safety snapshot must itself use the new complete exporter; verify pre-restore snapshot creation succeeds before clearing anything (it already writes first, keep that guarantee).

Tests:
- Round-trip into the same non-empty DB and into a fresh DB with: note hashtags + `note_links` + OneNote section metadata; Microsoft shared calendar (`shared=true`) + event attachments + recurring `conferenceJson`; To Do task with checklist, attachments and `microsoftAccount`; nested folders; pending undo rows.
- Round-trip an old v1 fixture. Assert pre-restore snapshot exists on injected failure and local DB is unchanged.
- Cloud backup upload/download uses the same exporter and passes the same assertions (check `exportCloudSnapshot` parity).

#### B02 - Close QuickAdd entity-switch and autosave races
Status: code-verified; timing-dependent in production.

Evidence:
- `features/quick_add/application/quick_add_controller.dart:73-155,164-215`: `open()` sets `entityId` immediately and keeps prior draft on same-kind switch, then awaits `_loadEntity`. Loads and restored-draft applications have no generation check; failures/null rows leave the previous draft in place under the new `entityId`.
- `features/quick_add/presentation/compact/compact_note.dart:60-65,111-157`: `dispose()` cancels `_saveTimer` without flushing (contradicts `docs/NOTES_EDITOR.md` close contract). `_saveAfter` captures `id` but re-reads the live provider draft after awaiting `_activeSave`, so a nested note switch during a slow first save writes note B's draft into note A. It also skips saving when `!mounted`.
- `quick_add_controller.dart:801-803` `close()` only resets UI flags; `pill_shell.dart:142-166` calls it on X, barrier and back.

Plan:
1. Add a monotonic `_openGeneration` counter in `QuickAddController`. Increment on every `open`/close/reset. Pass generation and expected `entityId` into `_loadEntity`; apply state only when both still match. On `entityId` change, immediately clear or replace the draft with a loading placeholder so no old draft is visible/submittable under a new id.
2. Replace swallowed `catch (_)` load failures with an explicit `loadError` state and disable submit/autosave until `loadedEntityId == state.entityId`. Apply restored drafts through the same generation guard.
3. Represent a pending note save as an immutable snapshot `{noteId, title, body, folderId, pinned, revision}`. Queue and serialize snapshots by `noteId` in the controller (or a small note-autosave service owned by the pill session, not by widget mount state). Saving must not read the current widget/provider draft after an await and must not abort DB writes on widget unmount.
4. Make close flush synchronously queued pending revisions before clearing the active note session. `dispose()` can only request an unawaited flush of a captured snapshot (never touch `ref` in dispose); `PillShell._close` should call an explicit `flushPendingEdits()` before `controller.close()`. Failed flushes must keep dirty state and surface a retry/error indicator rather than silently dropping edits.

Tests:
- Delayed repositories with Completers: open A (slow), open B (fast), complete A last -> only B draft present. Fail B load after A loaded -> error state, submit blocked, A never saved under B.
- Type in a note and close via X, barrier and back within 800ms -> body in Drift matches. Block save 1, switch note, type note 2 and close -> both notes receive their own bodies and revisions in order.

#### B03 - Make domain writes and outbox enqueue atomic
Status: code-verified. Contradicts `ARCHITECTURE.md` optimistic local write + outbox contract.

Evidence:
- `task_repository/tasks.dart:14-88` (`createTask` row/tags/enqueue separate awaits), `task_repository/trash.dart:5-31` (`softDeleteTasks`, `restoreTasks` update then per-id enqueue loop), `event_repository.dart:117-142` (`deleteEvent` enqueues after transaction), habit CRUD/archive/delete (`habit_repository/habits.dart`) and habit log writes (`habit_repository/logs.dart`) follow the same split pattern.
- Process death or exception between local write and enqueue leaves `dirty=true` local rows with no outbox entry. Pulls can then resurrect deleted items or never upload local creates.

Plan:
1. Wrap each local mutation, tag/checklist side writes, `dirty` flag and `_enqueue` call in one `_db.transaction`. For bulk operations, make the whole batch atomic or record per-item results explicitly; do not partially loop without reporting.
2. Avoid platform channel/network work inside the DB transaction (alarm scheduling/cancellation, occurrence cache rebuild). Commit local + outbox first, then run post-commit side effects idempotently.
3. Audit OneNote note trash (intentionally scans `deletedAt`) separately; do not force its outbox model into this pattern.
4. Check whether outbox coalescing (`_enqueue` existing pending op for same entity) still produces the correct create/update/delete op after merging inside a transaction.

Tests:
- Fault injection throwing on the enqueue step: assert both row change and outbox row roll back (or neither is visible), no half-updated tag set, and bulk soft-delete is all-or-nothing.
- Normal create/update/delete/reorder tests and OneNote reconcile tests stay green.

#### B04 - Enforce one habit log per `(habitId, dayKey)` and atomic increments
Status: code-verified race; schema migration required.

Evidence:
- `drift/tables/habits.dart:44-55` primary key is only `id`.
- `habit_repository/logs.dart:11-16,28-61,66-104` does non-transactional read-then-insert/update. Concurrent callers exist: notification/ring actions, headless widget callback and UI tiles.
- Once duplicates exist, `logFor` `.getSingleOrNull()` throws on subsequent actions; concurrent increments lose counts or create duplicate rows.

Plan:
1. Choose schema v21 with a unique index on `(habit_id, day_key)`. Migration must merge pre-existing duplicate rows deterministically before creating the index: `amount` policy (max vs sum - prefer max for binary/goal rows unless explicit product rule, or sum only when increments are guaranteed additive; pick and document in `DECISIONS.md`), `done = any(done)`, `skipped = all(skipped) && !done`, newest `updatedAt`, stable keeper id, then delete duplicates. Because habits sync via backup snapshots, also dedupe defensively during backup restore/merge before insert.
2. Add a transactional repository helper: read current log inside transaction, compute new amount/done/skipped, and `insertOnConflictUpdate` targeting `(habitId, dayKey)`. Keep `dirty`, `updatedAt`, outbox enqueue and `_touchHabit` consistent (depends on B03). Preserve documented `subtractAmount`, `setSkipped` and `setDone(false)` semantics.
3. Run schema replay tests from v19/v20 into v21 with seeded duplicate logs and existing habits. Regenerate Drift outputs with `build_runner` and update `ARCHITECTURE.md` schema notes only as required by owner approval rules for schema changes.

Tests:
- `Future.wait` of 20 concurrent `addAmount` calls -> one row and exact sum; concurrent `logDone` and `setSkipped` -> single row with documented precedence.
- Migration with seeded duplicates never violates unique constraint and preserves best-known state.

### P1: lost work, wrong sync/account state, wrong alarms or lock state

#### B05 - Share D64 usable-token cloud account selection with headless backup and rebuild alarms after headless sync
Status: code-verified; depends on B06 for native alarm scheduling in background isolates.

Evidence:
- `features/sync/data/background_sync.dart:392-455` picks `googleAuth.email ?? accounts.first` or Microsoft equivalent without probing token usability, and if Google fails it never tries a healthy Microsoft account. Foreground uses `pickStartupCloudAccount` (D64).
- Headless sync (`background_sync.dart:150-210`) pushes widgets but never calls `AlarmRepository.rebuildWindow`, although `rebuild.dart:15-17` documents daily/background rebuild. New alarms synced while app is killed are not scheduled until next open.

Plan:
- Extract non-Riverpod account-candidate probing/token validation shared by foreground `cloud_startup_lib.dart` and `_uploadCloudBackupHeadless`; try every connected provider in priority order until one yields a usable token and successful client setup. Return structured headless status so WorkManager retries only transient failures, not missing consent/offline-account cases.
- Once background `AlarmScheduler` is registered natively (B06), run `AlarmRepository(db).rebuildWindow` after successful headless calendar/task sync and throttle concurrent invocations. Keep native registration safe if rebuild partially fails.

Tests: headless dispatcher tests with fake Google null-token + healthy Microsoft token -> Microsoft upload attempted; injected sync adds an event alarm -> native schedule call recorded.

#### B06 - Fix background/headless `AlarmPlugin` registration and truthful cancel state
Status: code-verified registration gap; background engine sharing is device follow-up.

Evidence:
- `AlarmPlugin` is registered only in `MainActivity.kt:62` `configureFlutterEngine`. `homeWidgetBackgroundCallback` (`data/services/home_widget_callback.dart:48-85`) and WorkManager run in separate background engines. No Application/custom engine registrar is present.
- `data/services/alarm_cancel.dart:19-29` catches `AlarmScheduler.cancel` failure and still marks the DB row `cancelled`. With `MissingPluginException` or a real native cancel failure, the OS `PendingIntent` remains and later fires (`AlarmPlugin.fire` has no source-completion check), while DB says cancelled.

Plan:
1. Verify on a killed-app device build whether home_widget/workmanager engines share MainActivity's engine on Flutter 3.50.4. Regardless, make native cancellation independent of a Dart plugin registration: add a native static `AlarmPlugin.cancelByRequestCode(context, code)` / broadcast receiver action (or register `AlarmPlugin` in an Application-provided engine cache used by background engines).
2. Update `alarm_cancel.dart` and `cancelForSource` so DB rows are marked cancelled/deleted only after native cancellation confirms success (or native state reports already absent). On failure, keep pending/scheduled state and enqueue a bounded retry or surface a diagnostic rather than swallowing.
3. Optionally have native `AlarmPlugin.fire` check an authoritative lightweight cancelled/done signal or alarm-store state before ringing so an already-cancelled row cannot sound.

Tests: mock `ephemeron/alarms` throwing `PlatformException` -> DB row is not marked `cancelled` and retry queued. Device: kill app, tap widget Done/Undo -> OS alarm is actually cancelled and does not fire.

#### B07 - Serialize alarm rebuilds and snooze/management mutations; fix native snooze permission handling
Status: partially fixed in second pass (shared exact-fallback helper, boot/snooze persistence, phase/body forwarding and native schedules moved outside Drift transaction); remaining work is the rebuild/snooze mutex, non-transactional channel cancellation checks and FGS fallback/logging.

Evidence:
- `alarm_repository/rebuild.dart:29,118-143` reads existing rows, calls native schedule inside a SQLite transaction, and cancels `existingCodes - preserved - planned` afterward. `snoozeRequest` (`management.dart:70-109`) cancels ring and schedules natively before writing `snoozed` state. A concurrent rebuild can diff-cancel a fresh snooze.
- Native notification snooze (`AlarmReceiver.kt:113-117`) calls `setExactAndAllowWhileIdle` unguarded before `upsert`/`markState`. With exact-alarm permission denied, `SecurityException` loses the snooze after ring stop. D16/D06 preservation contract is violated.

Plan:
1. Add one in-process async mutex/queue on `AlarmRepository` guarding `rebuildWindow`, `snoozeRequest`, `dismissRequest`, `markDone` and `completeHabitPlusOne`. Re-read row state under the lock before diff-cancel.
2. Keep SQLite transactions short (DB row state only). Perform native scheduling outside the transaction with compensating rollback/rebuild on channel error so DB and OS registrations converge.
3. In native `AlarmReceiver` snooze: choose `setAlarmClock` for full presets (`usesFullScreen`/`needsAlarmClock`), wrap exact scheduling in `try/catch SecurityException` and fall back to `setAndAllowWhileIdle` (or request exact-alarm permission via settings UI while still scheduling inexact). Persist snoozed `AlarmStore` state reliably and stop ring audio after a snooze is guaranteed.
4. Native `AlarmStore.rescheduleAll` on boot/timezone/package replace (`AlarmStore.kt:177-206`, `AlarmReceiver.kt:13-19`): select and forward `body` and `phase` (currently empty/null, breaking focus next-phase action at `AlarmPlugin.kt:233-234`), use `setAlarmClock` for full-screen presets and `SecurityException`-safe fallback for exact-idle. Share one native helper for single-fire PendingIntent options so schedule, snooze and reboot paths cannot drift again.

Tests: Dart interleaving test with delayed fake scheduler proving a snooze survives concurrent rebuild. Kotlin unit/instrumented tests for `rescheduleAll` extras and exact-permission-denied snooze fallback. Device checks tied to existing `TODO.md` alarm device items.

#### B08 - Prevent active-ring exemption from unlocking the whole app
Status: code-verified; route failure branch needs widget repro.

Evidence:
- `main.dart` (~`:157`, `:221`) returns the unlocked app whenever `activeRingRequestProvider != null` (D14 intended a RingScreen-only exemption).
- `app/shell/app_shell/widget_actions.dart:44-55` sets the provider before `router.push('/ring')` and swallows push failure without clearing the provider. It clears only in `RingScreen` actions, so a failed or superseded navigation leaves the whole shell unlocked.

Plan:
- Enforce biometric lock at the router/shell route level with an explicit exemption for `/ring` after `RingScreen` verifies a `fired` row (existing `canOpenRingScreen` + verified DB row logic in `main.dart:77-93` is sound). Do not bypass `_LockGate` for `/tab*` or non-ring routes when the provider is non-null.
- In the interim or alongside it, clear `activeRingRequestProvider` if the post-frame callback finishes while current route is not `/ring` or `router.push` throws, and also on `app_shell` dispose.
- Verify ring screen's own biometric exemption still allows DND/snooze/done without auth on cold and warm start.

Tests: widget tests where `push('/ring')` throws, route changes away before build completes, and verified `/ring` route on cold start with app lock enabled -> shell stays locked, `/ring` works.

#### B09 - [FIXED in second pass] Stop dropping Microsoft event push ops whose calendar has no remote id
Status: fixed and covered by regression tests in this pass (kept for traceability).

Evidence:
- `microsoft_sync_engine/calendars_events.dart:81-88` handles missing calendar or empty `remoteId` with `_followUp(...)` and `_removeOp(op.id)`. `_followUp` only records a sync diagnostic (unlike `_FollowUpNeeded` path it does not even mark dirty). When the calendar later gains a `remoteId`, no outbox op remains, stranding local edits.

Plan:
- Defer with `_retry(op, 'no remote calendar')` (bounded exponential backoff and attempts counter) instead of removing the op. Once `attempts` reaches the engine's terminal threshold, mark the op/row as terminal sync failure surfaced on the Sync Issues screen with a manual Retry action rather than an infinite loop.
- Ensure calendar discovery/import transaction that sets `calendar.remoteId` clears calendar push deferral cooldowns or triggers `pushPending` after commit.

Tests: event + Microsoft account stamp + calendar `remoteId=null` -> op retained with backoff; after setting `remoteId`, next push POSTs once and removes op; max-attempt case surfaces Retry UI.

#### B10 - Fix recurring task COUNT semantics and BYSETPOS support contract
Status: reproduced pure-Dart behavior; needs data-model / UI contract decisions.

Evidence:
- `domain/tasks/recurring_task.dart:16-30` (`nextTaskDueDate`) calls `expandOccurrences` starting at `base` (current due or completion). Re-expanding `FREQ=DAILY;COUNT=3` from occurrence 3 resets COUNT, so `COUNT` series never end on recurring tasks.
- `BYSETPOS` is parsed (`recurrence_rule.dart`), validated as supported by the UI (`rrule_validate.dart:49-53`) and stored, but never applied in `matcher.dart`/`expander.dart`. Example `FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1` currently emits every weekday.

Plan:
1. Recurring task COUNT: persist an immutable `seriesOrigin` / `seriesStartDate` (or compute occurrence index by expanding from original DTSTART - requires origin because local task rows currently overwrite `dueDate` on completion; `seriesId` exists on sibling/projected rows, verify the stored origin for master/local rows). `nextTaskDueDate` should expand from series origin with the original RRULE and select the first occurrence strictly after the current scheduled/completed anchor; never re-anchor a `COUNT` series. For `mode == 'from_completion_date'`, keep interval shifting semantics explicitly defined while still capping total count by remaining occurrences. Handle legacy rows with unknown origin via a documented fallback and UI notice.
2. `BYSETPOS`: implement period-level expansion in `expander.dart`: for each frequency period (`DAILY`, `WEEKLY` from `WKST`, `MONTHLY`, `YEARLY`), gather matching calendar candidates for that period (sorted, deduped), apply positive/negative positions from `rule.bySetPos` (1-based, non-zero), then apply `UNTIL`, range filters, `COUNT` and `EXDATE` in RFC order. Keep the existing `maxSafety`/cap bounds period-based so impossible rules cannot scan day-by-day without period termination.
3. Until `BYSETPOS` lands, remove it from `validateEventRrule` supported keys or show an explicit unsupported message on new edits (do not keep silently accepting an ignored field). Owner decides whether stored malformed rules stay read-only local until edited.

Tests: `COUNT=3` task completed on 1st, 2nd, 3rd -> null on third completion for both repeat modes (per defined completion-mode rule); `BYSETPOS=-1` last weekday of month and positive/negative out-of-range positions ignored per period; cross-DST monthly periods.

#### B11 - Pending undo race and legacy unstamped Google account ownership
Status: code-verified, lower frequency / legacy only.

Sub-items:
1. Pending-op Undo race (`features/sync/application/pending_operations.dart:166-177`, `pending_operations_repository.dart:36-40`): `_applyOne` applies then removes; `cancel` deletes row. An Undo tapped after apply starts reports success while the mutation still commits. Fix with transactional claim (`DELETE ... RETURNING` or claim-state column) so `cancel` only claims still-pending rows and UI reports "Already applied" when claim fails; rely on idempotent operations or compensate failed apply explicitly. Also make `purge_batch` remove completed ids or process per-id rows so one bad row does not block all later purges.
2. Legacy unstamped Google rows (`sync_engine/push.dart:54-81`, `push_error.dart:16-24`): `googleAccount == null` is treated as owned by whichever account syncs first; a wrong-account PATCH 404 deletes the outbox op. Fix: do not drop 404 ops for unstamped rows (defer with backoff and try remaining Google accounts); stamp `googleAccount` only on verified push/pull membership. Add two-account fake server test.

#### B12 - Event detail pane liveness and consistent not-found escape
Status: code-verified UI inconsistency.

Evidence:
- `quick_add/presentation/detail/event_detail_pane.dart:31-48,88-103,130` loads once via `FutureBuilder`, passes `onReload: () {}` and diverges from `docs/ENTITY_DETAILS.md` and sibling task/note/countdown panes that watch Drift streams. External sync edits/deletes leave stale title/times/actions.
- Not-found states in event (`:95-103`), note (`note_detail_pane.dart:71-77`) and countdown detail panes render bare text with no visible close button (barrier/back works, but less discoverable).

Plan:
- Add a repository `watchEventById(id)` stream (include non-deleted check matching sibling panes) and convert `EventDetailPane` to stream-backed content; key description-note/source lookups to event row `updatedAt`/revision so `didUpdateWidget` and external changes reload dependent data. Wire `onReload` to a local reload epoch state or invalidate the linked-note future.
- Add a shared `DetailNotFound(close, label)` widget with a labelled Close button across all detail panes.

Tests: pump pane, update event row in Drift -> new title/time renders without reopen; delete row -> not-found with Close calls `onClose`.

#### B13 - Day rollover, bulk reschedule semantics, Weekly Review cache and navigation consistency
Status: code-verified, grouped because all depend on clear day/task-date semantics.

Sub-items and steps:
1. Bulk reschedule ignores planned date (`features/tasks/presentation/tasks_screen/tasks_screen_methods.dart:96-112`, `weekly_review/application/weekly_review_providers.dart:160-178`):
   - Today/occurrence surfaces prefer `plannedDate` over `dueDate` (`docs/TASK_DATES_AND_SORTING.md`). Both bulk actions update only `dueDate` to target while toast says moved.
   - Fix by computing the day delta from the task's effective old date to target and shifting `plannedDate`, `plannedStart` and `plannedEnd` by that calendar delta when non-null, alongside `dueDate` (document choice in `docs/TASK_DATES_AND_SORTING.md`; recurrence `_shiftPlannedStart` precedent shifts by delta). Only count/show successful updates in snackbars.
2. Weekly Review bypasses single-flight cache coordinator (`weekly_review_providers.dart:91-116`):
   - Calls `repo.rebuildWindow` directly while Calendar uses `calendarCacheCoordinatorProvider.ensureRange`; 1-second `.timeout` does not cancel the underlying rebuild, then `watchWindow.first` can read a half-written window.
   - Replace with coordinator `ensureRange` (or serialize rebuilds inside repository coordinator with shared completer map so every caller is safe), catch timeout/failure separately and keep last known complete stream values rather than `.first` mid-rebuild.
3. Today and habit day providers freeze at initial day (`today/application/today_providers.dart:16-29`, `habits/application/habits_providers.dart:41-55`):
   - `todayKeyProvider`/`todayRangeProvider` read static `deviceNowProvider` once; `TodayScreen` minute tick only rebuilds hero digits. `habitStreakProvider` and `habitStatsProvider` capture `habitTodayKey()` once per non-autoDispose family.
   - Add one app-wide `localDayProvider` driven by a midnight timer, app lifecycle `resumed` re-check, and timezone-change notification if available; dispose/rearm timer cleanly and avoid per-screen duplicate timers. Make Today range, Today countdowns, habit streak/stats and date-keyed day queries `watch` it. Preserve user-selected past dates on Calendar/Habits unless user is in "follow today" mode. Inject clock/timer for deterministic tests advancing 23:59 -> 00:00.
4. Weekly Review `Open Tasks`/`Open Calendar` destroys back stack (`weekly_review_screen.dart:167,173` uses `context.go` from root-pushed `/weekly-review`):
   - Fix with branch-aware navigation (`context.goBranch` on shell after popping review, or explicit push-replacement semantics consistent with More sheet navigation). Widget test system back from Tasks returns to expected parent or cleanly returns to tab without a stranded review route.

### P2: provider pagination budgets, parser completeness and polish

#### B14 - Handle >50-page provider datasets explicitly instead of failing forever
F10 made hitting the 50-page cap safe (throws, no deletion/cursor advance), but a legitimate account with >50 pages still cannot complete sync.
- Raise budgets where API allows or implement resumable cursor/page persistence. Google Calendar full sync: persist page token + start cursor across runs or paginate by time windows and only run the local replacement transaction once complete window coverage is known (never partial replace). Google Tasks: persist `pageToken` progress per task list across runs or raise cap with documented memory budget after measuring 50k-row behavior.
- `taskLists`/`calendarList` caps now throw status `0` messages; improve diagnostic mapping in `sync_engine` so Sync Issues shows a specific non-personal "pagination limit" label instead of `Google 0`.
- Tests: simulated 51-page task list and 51-page calendar window verify resume completes without duplicate merge or premature deletion.

#### B15 - Document Google Tasks recurrence parity accurately and check remote completion behavior
Status: documentation inconsistency verified against primary API docs.

- `docs/SYNC_SOURCES.md` lists Google Tasks as `full` with no recurrence caveat. Official Google Tasks v1 Task resource has no recurrence field (`https://developers.google.com/workspace/tasks/reference/rest/v1/tasks`); `google_task_mapper.dart:78-86` `taskToGoogle` sends only title, notes, due, status. Ephemeron recurs locally by creating/completing task instances.
- Update `docs/SYNC_SOURCES.md` and any user-facing Tasks sync description to state Google recurrence rules are local-only and that completing a recurring task pushes a new local successor task rather than syncing a recurrence rule. Verify how local successor materialization handles remote completion when a recurring task is completed in Google's own UI (`task_repository/completion.dart`, `sync_engine/pull/tasks.dart`) to avoid missing or duplicated successors when completion comes from Google. Add a pull-completed recurring task test; implement successor generation on remote completion only if the intended model requires it and dedupe against existing local successor rows.

#### B16 - Remaining systemic 24-hour day-duration audit and misc UI/test cleanup
- Sweep remaining local-date `add/subtract(Duration(days:...))` occurrences found by grep (e.g. `features/calendar/application/calendar_state.dart:84-127`, `features/calendar/presentation/month_view.dart:180`, other date-key steps in habits stats, other day shifts in task detail). Classify each as an instant window (24h duration acceptable if explicitly UTC/instant) vs local calendar day (convert to `addCalendarDays`). Add DST unit tests for calendar navigation/window boundaries under `TZ=America/New_York`.
- `features/contacts/application/contacts_providers.dart:18-22` `contactsSearchProvider` is an unused, non-autoDispose `FutureProvider.family` cached by raw query forever. Delete it if still unreferenced or make it `autoDispose` when adding contacts search UI.
- `test/cases/habits_timer_case.dart:155,207,253` constructs multiple `AppDatabase` instances on a shared executor, triggering Drift's multiple-database warning during tests. Reuse one `AppDatabase` instance per test container to prevent masked race conditions in tests and keep test output clean.
- Fallback ring dialog (`fallback_alarm_engine.dart` `_FallbackRingDialogState` `_auto` timer around `:221-223`) auto-pops after 30 seconds without calling `snoozeRequest` or `dismissRequest`; row was already set to `fired` and remains `fired` forever, unlike RingScreen's documented 30-second auto-snooze. Use `snoozeRequest` with user-visible auto-snooze feedback (matching RingScreen) or explicit `dismissRequest` according to product decision, and cover with fake-async widget tests.

### Execution order

1. Wave 1 (protect data and edits): B01 (backup), B02 (note autosave + quick-add generation), B03 (write+outbox transactions), B06 (truthful alarm cancel; native half can split), B08 (lock-gate scope).
2. Wave 2 (sync reliability): B05 (headless account selection + alarm rebuild once B06 native path exists), B09 (MS event op retention), B11 (undo/legacy ownership), B14 (pagination budgets).
3. Wave 3 (dates, recurrence and freshness): B04 (habit log unique key migration, after owner approval), B10 (task COUNT + BYSETPOS), B13 (bulk reschedule, coordinator, day rollover, review navigation).
4. Wave 4 (polish/docs/tests hygiene): B07 native fallback matrix + device pass (can start Kotlin design earlier), B12 event detail stream, B15 recurrence doc, B16 cleanup.

## 3. Items already tracked in TODO.md (not re-planned here)

- Native/device-only verifications and owner OAuth/store/legal setup items in `TODO.md`.
- Accepted gaps: Contacts import scope failures on device, calendar group pull, attendee type persistence, OneNote ink edit/API limits, Microsoft shared To Do API limits, web cold-boot hash deep-link reload product decision, native Dismiss deferring next habit schedule until next app open (unless owner changes the accepted limit).

## 4. Second pass: why alarms did not ring (2026-12-28)

Verified on the pre-modification baseline `767b8ebd`: native Kotlin alarm code at `767b8ebd` was byte-identical to HEAD before this pass (`git diff 767b8ebd HEAD -- app/android/` was empty), so these defects pre-date the first batch of changes. The Dec 21 device log (`log/android`, SM-A556E) shows a notification posted (`notify(100003... channel=alarm_notification...)`) and no native error lines because every native catch block silently swallowed exceptions.

### Root causes fixed in this second pass

| Root cause | Evidence and consequence | Fix |
| --- | --- | --- |
| `AlarmStore` opened a database file that never exists | `AlarmStore.dbFile` used `context.getDatabasePath("ephemeron_db")` (`databases/ephemeron_db`), while Drift `driftDatabase(name: 'ephemeron_db')` + `resolveDatabaseDirectory` stores `app_flutter/ephemeron_db.sqlite` (path_provider Android documents dir is `context.getDir("flutter", MODE_PRIVATE)`, drift_flutter appends `.sqlite`). `if (!file.exists()) return null` made EVERY `AlarmStore` read return null/empty and EVERY write a silent no-op. Consequently `fire()` never marked Drift rows `fired`; RingScreen warm/cold gates (`canOpenRingScreen(row.state)`) rejected the still-`scheduled` row, so `full_short` never reached `startRing`. Native `full_long` also called `startRing`, which read `AlarmStore.rowForRequestCode` (null) and returned false. | `AlarmStore.kt` now resolves `app_flutter/ephemeron_db.sqlite` (with filesDir/DB-dir fallbacks), uses `PRAGMA busy_timeout = 5000`, transactional upsert (insert if missing, update by id), single-write `setFireAtAndState`, full `body`/`phase` columns, cursor `.use` cleanup and non-personal `Log.w` diagnostics. |
| Settings "Test" button could never ring and lied about it | `AlarmScheduler.testAlarm` scheduled a native-only registration (`requestCode=1`) with NO `alarms_index` Drift row. Even with the right DB path, `AlarmStore.upsert` was UPDATE-only and `startRing` required a stored `fired` row. UI also did not `await` the future and always showed the success snackbar. | New `AlarmRepository.scheduleTestAlarm` writes a real mirrored row first, then schedules natively; Settings awaits it and shows an error snackbar on failure; broken `AlarmScheduler.testAlarm` removed. Regression test added. |
| Alarm window was never rebuilt after local edits or sync pulls | `AlarmRepository.rebuildWindow` was called only at app open (`app_shell.dart`), after an alarm action, or on the due-tomorrow setting toggle. Creating/editing an event, task, habit or countdown while the app was open never registered its native OS alarm until restart. Sync pull completion (`google_sync_status.dart`) rebuilt only the visible occurrence-cache window and never rebuilt alarms. | Added `DerivedDataCoordinator` (+ provider, mounted in `AppShell`) listening to Drift's lightweight `tableUpdates` on source tables (never `occurrence_cache`/`alarms_index`, so no self-loop), debounced 600 ms and serialized. It refreshes active calendar/Today occurrence ranges via the shared `CalendarCacheCoordinator` and then rebuilds the alarm window. Also nudged on app resume and after manual `syncNow`. |
| QuickAdd edits deleted occurrence rows without rebuilding cache; coordinator race | `EventRepository.createEvent` never populated `occurrence_cache`; edits called `_occ.invalidateEvent` which only DELETES rows. Coordinator coverage (`_builtRange`) and `occurrenceDirtyProvider` were not invalidated by QuickAdd, so newly created events stayed out of cache and edited events vanished. Callers also `ref.invalidate`-ed the coordinator provider, creating parallel chains that defeated single-flight. | `CalendarCacheCoordinator` gained serialized `refreshRanges()`; the derived-data coordinator uses it on each pass (reading the current coordinator instance) so occurrence refreshes after source writes run on one serialized chain without instantiating extra providers from microtasks. |
| Event alarm candidates depended on UI cache coverage | `_eventCandidates` read only `occurrence_cache` rows, which hold the calendar screen's currently viewed month. Browsing another month could leave immediate next-48h events absent from alarms. | Extracted side-effect-free `OccurrenceRepository.computeWindowRows`. `_eventCandidates` now computes directly from live `events` over the near alarm horizon (62 days) plus far-future cached fallback, without mutating UI cache or requiring a prior cache rebuild. |
| Native scheduling ran INSIDE an open Drift transaction; one failure rolled back all | `rebuildWindow` called native `AlarmScheduler.schedule*` inside `_db.transaction`, while native `AlarmStore.upsert` tried `UPDATE alarms_index` from a second SQLite connection on the same uncommitted rows -> SQLITE_BUSY/lock contention. Any thrown schedule exception also rolled back every `alarms_index` row and skipped remaining candidates/cancels. | `rebuildWindow` now commits all Drift mirror rows first, then runs native schedules per-item with catch-and-continue, and cancels stale codes per-item with catch-and-continue (non-personal `developer.log` summary on failures). A two-connection SQLite regression test verifies native-time mirror writes are no longer blocked by an open transaction. |
| Reminders could not be cleared and synced edits were overwritten | `parseReminderOffsets('[]')` returned default `[10]`/`[1440]`, so clearing all reminder chips re-created a default reminder. Google `eventToGoogle` prioritized cached `ext['reminders']` from the last pull over live `e.reminders`, silently reverting local reminder edits on push. Google `overrides: []` and Microsoft `isReminderOn: false` were stored as `null`, which local parser interpreted as default 10-minute reminders -> phantom alerts on reminder-less events. Task mapper treated `task.reminders == null` as 10-minute early while scheduler used at-time `[0]`. | `'[]'` now explicitly means no reminders; Google mapper stores `'[]'` for explicit empty non-default overrides and sends live `e.reminders` before cached `ext` (so `'[]'` pushes `overrides: []`); Microsoft stores `'[]'` on explicit off/empty and treats `'[]'` as off on push; task edit mapper maps legacy null to `[0]` matching scheduler. |
| Native snooze/repeat/boot paths dropped or crashed alarms | Native notification Snooze used unguarded `setExactAndAllowWhileIdle` and two separate DB writes. Long-repeat scheduling used unguarded `setExactAndAllowWhileIdle` on the active ring path. Boot/timezone `rescheduleAll` downgraded full presets to exact-idle and dropped `phase`/`body`. Native `startRing` passed `""` body and `null` phase. | Added shared `AlarmPlugin.scheduleAlarmManager` with `setAlarmClock` for clock presets and `SecurityException` fallback to `setAndAllowWhileIdle`; used by schedule, native snooze (atomic `snoozed` state after registration), and boot reschedule. Repeat scheduling also has fallback. Phase/body forwarded through startRing, repeats and boot reschedule. |

### Sync implementation review (all providers) - additional fixes this pass

Google Calendar/Tasks:
- Outbox queries never excluded exhausted rows (`attempts >= maxAttempts`), and `[400,409]` terminal handling left `nextTryAt` due -> poison 4xx ops retried on every run forever. This matches repeated `push op failed entity=task status=412` bursts in `log/android`. Fixed by filtering `attempts < maxAttempts` in `_pushOutbox` and clearing `nextTryAt` on terminal 400/409; manual `retryFailed` still resets attempts to 0. Regression tests added.
- Task PATCH 412 retried forever with the unchanged stale `remoteEtag`. Now fetches the single remote task via new `GoogleItemReader.taskGet` and retries once with the fresh etag (keeps local intent fields). Event PATCH 412 refetched only a ±30/+90d window and called `eventInsert` when the event was outside that window -> duplicate remote events for far-dated items. Now fetches single event via `GoogleItemReader.eventGet` and only inserts on confirmed 404/410. Regression tests added.
- `tasksList` cursor (`nextUpdatedMin`) was set to `now` AFTER fetching all pages, skipping tasks modified on already-read pages during pagination. Captured before first request now; regression test added.
- `outbox.createdAt` used wall-clock ms with ties, so multiple queued ops for one entity could execute out of order; and `_applyEventOp`/`_applyTaskOp` honored historical `op.op == 'delete'` even if the row was restored since. Fixed monotonic `createdAt` inside transaction and switched delete/push decision to live `deletedAt` (so offline delete->restore updates/re-patches rather than deleting the remote item). Regression test added.
- Push responses wrote `dirty=false` unconditionally after network round-trips; an edit made during the request lost its dirty flag and could be overwritten by a pull. Post-push state writes now re-check `updatedAt` and keep `dirty=true` if the row changed in flight.

Microsoft Calendar / To Do:
- Event push query ignored `maxAttempts` (retried forever) and dropped outbox ops when the calendar had no `remoteId`. Now filters `attempts < maxAttempts` and defers with bounded `_retry` so the op survives until the calendar is linked. Regression test added.
- Reminder-off merge/push inconsistencies fixed via explicit `'[]'` as described above.

OneNote, cloud backup and sync leases:
- Reviewed previously plus existing guards: OneNote authoritative deletion scope, complete pagination caps, delta cycle detection and account-scoped cleanup are sound; cross-isolate `SyncStateLease` upsert is atomic and fails closed (the `DriftRemoteException` bursts in `log/android` coincide with repeated hot-restart/closed-DB lifecycle noise and fail closed without starting overlapping syncs).

#### New remaining sync/privacy items (not changed without owner decision)

- **B17 (P1, security/privacy contract): Cloud backups are NOT app-encrypted despite docs saying encrypted.** README.md (`:3,24`), ARCHITECTURE.md (`:19`, section 2/5) and docs/PRIVACY.md (`:19`) say "encrypted cloud backups". Code `backup_service/cloud_backup.dart:74-88` explicitly keeps local versioned JSON unchanged and uploads UTF-8 plaintext JSON named `ephemeron-backup-*.json` (`application/json`), with no key/encryption envelope anywhere in `cloud_storage_sync.dart` or `backup_service`. They are protected only by TLS in transit and Drive/OneDrive provider-side storage protection. Owner decision required: (a) implement authenticated end-to-end encryption (versioned envelope, key derivation from user passphrase or platform-keystore key, explicit multi-device key recovery flow, pre-restore decryption compatibility) or (b) amend README/ARCHITECTURE/PRIVACY/store privacy declarations to state provider-protected plaintext JSON snapshots and obtain privacy sign-off. Do not silently flip format without a reader for both versions and restore tests.
- **B18 (P1, sync data loss across devices): cloud backup upload overwrites shared latest snapshot blindly.** `CloudStorageSync.uploadLatestBackup` finds the existing latest cloud backup and uploads the local snapshot to its id (or same name) on startup/throttled ticks and forced after every sync-all, with no comparison of remote `lastModifiedDateTime`/device provenance against local changes. Two signed-in devices can overwrite each other's newer habits/habit logs/focus sessions with an older local snapshot, and restore UI presents only that overwritten latest file. Plan: store per-device versioned snapshots or append new immutable timestamped backup files; before overwriting an existing id, download/list metadata and skip with a "cloud newer than local" status if remote is newer than local last-backup/edit watermark; prefer restoring/merging via explicit user confirmation and keep N historical snapshots for rollback. Add a two-device simulated clock/upload race test.

#### Remaining alarm behaviors still policy- or device-gated (intentionally not changed silently)

- 2-minute stale delivery grace (`STALE_GRACE_MS`, D36): deliveries delayed >2 minutes by Doze/OEM batching are marked `missed` without ringing. `setAlarmClock` presets are Doze-exempt; `notification`/reminder presets remain exposed. Widening grace is a product decision (ring late with "missed by N min" label vs stay silent).
- Notifications permission disabled suppresses alarm audio and marks rows `missed` by design (`AlarmPlugin.kt:320-340`); Settings already surfaces permission fix-it rows. Device check required for user's current grant state.
- `full_short` audio still follows D76 (plays from RingScreen; unlocked screen + Android 14 FSI restrictions can degrade FSI to heads-up). With native fired-state persistence fixed, FSI/notification taps open RingScreen reliably when FSI is granted; when FSI is denied and device is unlocked, a short alert still behaves as a notification. Changing `full_short` to always start native audio like `full_long` would supersede D76 and needs owner approval.
- Headless background engine `AlarmPlugin` registration and native cancel truth (B06) and full rebuild/snooze mutex + native FGS fallback logging (B07, `AlarmRingService.start` still swallows startForegroundService exceptions without logging) remain open for device/instrumentation work.

## 5. Resolution pass (2026-12-28, second remediation)

All remaining plan items B01-B18 were implemented, with schema v21 and backup format v2 documented in `DECISIONS.md` D78-D79:

- B01: backup v2 exports/restores all authoritative and provider metadata tables, clears/rebuilds derived caches (`note_tags`, `occurrence_cache`, `alarms_index`, `sync_locks`), dedupes habit logs, keeps v1 reader compatibility, and cloud snapshots share the exporter. Tests: `backup_v2_case.dart`, existing backup/cloud suites.
- B02: QuickAdd open generation guards, loading/error state blocking submit, immutable staged note snapshots serialized by note id, close/dispose/switch flush. Tests: `quick_add_generation_case.dart`.
- B03: task/event/habit/list/tag mutations and outbox enqueues wrapped in single transactions; alarm side effects remain post-commit. Tests: `remediation_core_case.dart` fault-injection triggers.
- B04: schema v21 unique `(habit_id, day_key)` index with deterministic duplicate merge (max amount, any done, all-skipped unless done); transactional log upserts. Tests: remediation suite and migration replay updated to v21.
- B05: shared D64 account selection reused by headless cloud backup; non-transient outcomes return success; headless alarm rebuild after sync with lease throttle. Tests: existing pick tests plus build/analyze.
- B06: app-local `ephemeron_alarm_hook` plugin registers the alarm channel on every FlutterEngine (including headless engines); native static cancellation and DB-state guard before `fire`; Dart cancellation only marks rows cancelled after native success. Native plugin built successfully in debug APK.
- B07: in-process alarm mutation mutex around rebuild/snooze/dismiss/done/+1; native FGS/audio failure fallbacks with non-personal logging. Tests: alarm suites plus existing device follow-ups in TODO.
- B08: lock gate checks current route and verified ring request; `/ring` is the only exemption; widget actions clear stale requests on failure/route mismatch and shell dispose. Tests: `app_lock_case.dart`.
- B10: `BYSETPOS` period selection implemented; task `series_origin` persisted/backfilled; COUNT rules expand from origin and completion mode caps by materialized rows. Tests: recurrence/task recurrence suites.
- B11: pending operations atomically claimed before apply, cancel returns false after claim, batches persist only remaining ids; legacy unstamped Google 404s defer instead of dropping; pull/push stamp verified ownership. Tests: remediation suite.
- B12: `EventDetailPane` watches live event/exception streams and shared `DetailNotFound` close UI across detail panes. Analyze + existing detail tests green.
- B13: bulk reschedule shifts planned dates by calendar delta; Weekly Review uses shared cache coordinator; app-wide `localDayProvider` midnight/resume rollover feeds Today/habits; Weekly Review branch navigation uses shell callback. Tests: remediation suite, weekly/today/fab suites.
- B14: pagination budget raised to 200 pages (51-page regression tests) and pagination-limit diagnostics mapped to `Pagination limit`. Tests: `calendar_list_pagination_case.dart`.
- B15: docs state Google Tasks recurrence is local-only; remote completion materializes one successor task. Tests: task recurrence suite.
- B16: remaining local-day arithmetic converted to calendar-day stepping; unused contacts search provider removed; fallback ring auto-snoozes after 30 s; day rollover tests added.
- B17: docs/README/ARCHITECTURE/PRIVACY amended to state provider-protected plaintext JSON snapshots (TLS + Drive/OneDrive storage protection), not app-level E2EE; privacy lawyer sign-off remains owner/legal TODO.
- B18: cloud uploads append immutable snapshots and skip when another device uploaded a snapshot newer than local data; startup reports skip status. Tests: `cloud_conflict_case.dart`.

Verification: `dart format .`, `flutter analyze` clean, full `flutter test` (2450 passed, 1 skipped), debug APK build passed. Device-only alarm checks remain in TODO.md.
