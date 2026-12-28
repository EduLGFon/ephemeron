# Decisions
Migrated from `docs/decisions.md`.
## D01 - Cancelled exception rows as EXDATE
Decision: cancelled exception rows act as EXDATE; no separate column. Reason: simpler schema.
## D02 - Root .gitignore bare test rule
Decision: root .gitignore bare `test` rule ignores new test files; force-add them. Reason: avoid committing test artifacts accidentally.
## D03 - Image compression without WebP
Decision: re-encode to JPG q80 (opaque) or resized PNG (alpha) at max 1600 px; files under 200 KB skip. Reason: image 4.3.0 has no WebP encoder.
## D04 - Native alarm package namespace
Decision: alarm classes live under com.spotnik.ephemeron. Reason: receivers never fired under com.example.ephemeron.
## D05 - Alarm snooze gentle default preset
Decision: snooze keeps gentle default preset; per-alarm preset not persisted in alarms_index.
## D06 - Snoozed alarm state
Decision: snoozed alarms use state `snoozed`; pending queries include `scheduled` and `snoozed`; rebuilds preserve snoozed rows and request codes until fire or resolve.
## D07 - Meet join via system channel
Decision: Meet join uses ephemeron/system channel (ACTION_VIEW) instead of url_launcher; unsupported platforms copy-link.
## D08 - Dropped device/SDK-dependent tests
Date: 2026-10-30
Decision: dropped physical-device alarm matrix, 60 fps bench, 24 h battery bench, APK/AAB size audit, 3-day soak, MediaPlayer sound, flashlight blink. Reason: owner instruction; no devices/SDK.
## D09 - Widget test DB close before final pump
Decision: close in-memory Drift DB and unmount in test body before final pump. Reason: teardown close runs too late.
## D10 - Session restore lightweight UI state
Decision: lightweight UI state in SharedPreferences; form contents in Drift drafts, autosaved 500 ms. Markers set on open, cleared on dispose; drafts expire after 7 days. Notes need no draft row.
## D11 - Google sync account linking
Date: 2026-11-03
Decision: sign-in requests Calendar + Tasks scopes; 401/permission-403 keeps row with backoff and raises reconnect banner; events/tasks gain googleAccount (schema v9). Reason: Android tasks never synced under Calendar-only scope.
## D12 - Google silent restore
Date: 2026-11-13
Decision: startup restore never calls attemptLightweightAuthentication; reuse stored tokens and call clientAuthorizationTokensForScopes with prompting disabled. Interactive sign-in persists user id. Reason: avoid account picker on every launch.
## D13 - Full-screen alarms keep Flutter RingScreen
Decision: keep Flutter RingScreen; native activity may replace later.
## D14 - Biometric exemption for ring screen
Decision: ring screen bypasses _LockGate only when activeRingRequestProvider set from a verified `fired` row. Reason: native intents never bypass gate.
## D15 - Alarm fire marks row before posting
Decision: mark row `fired` or `missed` before posting; notifications use setOnlyAlertOnce. Reason: full-screen tap reads settled state; no re-alert from updates.
## D16 - full_long minute repeats restart service
Decision: repeats restart AlarmRingService without new notification; first fire only notifies; phase extra carried through re-posts.
## D17 - Occurrence cache source labels (schema v14)
Decision: source_label/source_account filled at rebuild time; pre-upgrade rows keep null until next rebuild; surfaces hide empty labels.
## D18 - Shared calendar claims election
Decision: one owner/reader election per shared calendar; shared pull fails closed when account list unknown; stale reader keys removed only when provably stale.
## D19 - Sync diagnostics allowlisted labels
Decision: Sync issues renders only allowlisted operation/entity/error labels plus counts and ages; no payloads, tokens, emails, titles, bodies.
## D20 - Microsoft remote deletions
Decision: soft-delete calendars absent from complete /me/calendars only when owned, clean, remote-backed; events reconciled only inside fully fetched window; Graph paginator throws on partial listing.
## D21 - Read-only calendars enforced at repository
Decision: read-only enforced at repository boundary for create/move/edit/delete/attendee/RSVP; moving exception resolves to master.
## D22 - Single-occurrence integrity
Decision: exception uses own reminders/preset when set else inherits master's; edit/delete target exact occurrence; new exception inherits master fields when not overridden.
## D23 - Calendar quick create
Decision: all-day strip always rendered with 32dp minimum empty-day target; month cells create 09:00 timed event on long-press; gesture intent wins over autosaved draft.
## D24 - Device calendars manual import/refresh
Decision: user-initiated import/refresh with fixed [now-30d, now+365d] window; no background live sync; prune mappings only for visible deselected calendars.
## D25 - Localization English-only
Decision: UI stays English-only; intl formatting and existing ARB keys only; full localization is separate owner-approved effort.
## D26 - Startup state coalescing
Decision: calendar rebuild fallback and session restore coalesce into one scheduled build; matrix board waits for saved mode; task-chip tooltip uses manual trigger mode.
## D27 - File-size review thresholds
Decision: cohesive 300-400 line modules retained; earlier outliers split into part files under 300 lines.
## D28 - Material/Cupertino migration (Flutter 3.50)
Date: 2026-11-13
Decision: all app/test imports use material_ui/cupertino_ui; app code uses GlobalMaterialLocalizations.delegates from material_ui. Reason: Flutter 3.50 deprecates material/cupertino packages and legacy delegates.
## D29 - Generated l10n header workaround
Date: 2026-11-13
Decision: app/l10n.yaml sets header ignore for deprecated_member_use in generated files only. Reason: gen-l10n still emits legacy delegates.
## D30 - Android toolchain versions
Date: 2026-11-13
Decision: AGP 9.5.1, Gradle 9.9.1, Kotlin 2.4.21; Android.newDsl=false and builtInKotlin=false unchanged. Reason: latest stable, build-verified.
## D31 - sqlite3 direct dev dependency
Decision: sqlite3 listed as direct dev dependency because tests import it.
## D32 - home_widget pixelRatio
Decision: all four renderFlutterWidget calls pass explicit pixelRatio (2/1/2/2). Reason: home_widget 0.10 changed default to 0.8.
## D33 - Postgres image pin
Decision: Postgres pinned to postgres:18.7-alpine. Reason: patch within 18.x, no volume migration.
## D34 - Dockerfile warm-up bare specifiers
Decision: warm-up imports bare specifiers through deno.json. Reason: avoid drift from pinned deps.
## D35 - wakelock_plus held at 1.8.0
Decision: wakelock_plus stays 1.8.0. Reason: 1.8.2 needs dbus ^0.8.0 while battery_plus pins dbus ^0.7.0.
## D36 - Alarm wake reconciliation
Date: 2026-11-16
Decision: app open/resume marks overdue scheduled/snoozed rows missed and cancels native registrations; stale fired rows older than 2 min become missed unless active ring; missed rows retained 24 h.
## D37 - Alarm ring containment
Date: 2026-11-16
Decision: full-screen audio starts only after RingScreen first frame via startRing channel; deliveries older than 2 min or without trustworthy fire time become missed; leaving without action auto-snoozes 10 min.
Superseded by: D76 (full_long starts natively; short full-screen still follows this rule).
## D38 - Google token recovery
Date: 2026-11-16
Decision: storing account independent of token; transient failures keep account; 401 clears access token and retries once silently; 403 is definitive; startup never interactive.
## D39 - Linked countdowns (schema v15)
Date: 2026-11-16
Decision: countdowns gain linked_type/linked_id plus index; links local-only for event/task/habit; date edits keep target dates in step; backup restore normalizes links.
## D40 - Habit compliance statistics
Date: 2026-11-16
Decision: stats use local logs; goal habits scored by weighted amount/goal over scheduled past days; partial credit, skipped neutral, future excluded, capped 100%.
## D41 - Matrix density and lateness
Date: 2026-11-16
Decision: matrix rows natural height; open tasks due before today render title in colorScheme.error; timeline titles wrap to block height with source label only if space allows.
## D42 - UI rebirth design system
Date: 2026-11-18
Decision: new design system under core/design; adaptive shell; additive SharedPreferences keys only; no Drift schema change.
## D43 - Linux secret backend and reconnect
Date: 2026-12-03
Decision: native Linux persists tokens in the Secret Service keyring when the D-Bus name check and guarded round-trip succeed. Snap and Flatpak use libsecret 0.21's Secret Portal file backend (per-app master secret, encrypted file in the sandbox data dir); no password-manager-service plug and no org.freedesktop.secrets talk-name. Without a usable store, tokens stay in memory. Account identifiers (Google/Microsoft emails and the active marker) are always mirrored to SharedPreferences on Linux in both modes; tokens, refresh tokens, expiry and user ids never are. Desktop Google invalid_grant clears that account's tokens and marks reconnect in the same sync run; Microsoft credential-less desktop accounts are marked and the Microsoft section shows Reconnect required.
Reason: persistent Linux tokens without an abort-prone startup path, and a reconnect prompt visible in the same sync run.
Consequences: the account list survives backend changes; snap/Flatpak runtime builds and the Flatpak license metadata still need verification on a host with the build tools.
## D44 - OAuth client ids are build-time imports
Date: 2026-12-03
Decision: env/android.json, env/linux.json and env/web.json are the only source of Google client ids. tools/run.sh, tools/build.sh, tools/build_apk.sh, tools/run_android.sh and tools/build_snap.sh convert them to a temporary --dart-define-from-file; app_config.dart has no client-id defaults. GitHub Actions supplies the web id through the GOOGLE_WEB_CLIENT_ID repository variable and the optional GOOGLE_WEB_CLIENT_SECRET secret.
Reason: a hardcoded default silently outlives the OAuth client and produces an opaque "deleted_client" page after clients are renewed.
Consequences: a direct flutter run/build has Google sign-in disabled with a clear "not configured" state; use the tools wrappers. Release artifacts must be rebuilt after env/ changes.

## D45 - Microsoft Graph sync model
Date: 2026-12-04
Decision: Microsoft Graph sync is pull-first with incremental push for Calendar and To Do. OneNote is opt-in with Notes.ReadWrite. Requested scopes cover Calendar, To Do, OneNote, and profile identity needed for sync. Habits stay backend-only. Google tokens are never sent to the backend.
Reason: keep Microsoft sync additive and privacy-scoped while reusing the existing local-first/outbox model.
Consequences: Microsoft sync depends on granted Graph scopes and account consent; habit data remains on the app backend path only.

## D46 - Microsoft deletion reconciliation and shared calendar import
Date: 2026-12-04
Decision: Microsoft deletion reconciliation applies only to owned, clean, non-recurring rows with provable overlap; ambiguous rows are kept. Shared Microsoft calendars are imported manually and stored under stable `msscal_` ids. Graph calendar/event requests use the UTC `Prefer` header where required.
Reason: avoid deleting user data on incomplete or ambiguous remote state while still supporting shared calendars the API cannot enumerate.
Consequences: some remote deletions require manual cleanup; shared-primary calendars not enumerable without owner address remain manual-import only.

## D47 - Focus alarm mirror and schema v17
Date: 2026-12-04
Decision: Drift schema v17 adds nullable `phase` and `body` to `alarms_index`. Focus start writes a scheduled focus row per session; stop/cancel marks that row cancelled; rebuild preserves future scheduled focus rows. Legacy rows keep NULL phase/body.
Reason: make focus alarms survive rebuilds and give the alarm index enough data for future focus notification actions without breaking existing rows.
Consequences: focus rows are part of alarm rebuild state.
Superseded: D52.


## D49 - Test isolation and combined suite
Date: 2026-12-04
Decision: test harness resets platform-channel and widget state between cases so the combined suite runs from a clean baseline. Linux battery coverage was added and dead `app_sections.dart` was removed.
Reason: remove order-dependent flakes and keep the full suite trustworthy.
Consequences: full suite is green (2340 passed, 1 skipped) after the isolation fix.

## D50 - Server hardening follow-ups completed
Date: 2026-12-04
Decision: server hardening completed for the known code-level gaps: JWT `atob` decode is guarded, rate-limit buckets have TTL sweep, pull rejects `since=NaN` with 400, and refresh-token expiry has a real-expiry test. Deployment note added for Pages deploy context.
Reason: close the small server correctness/security gaps found during review without changing product behavior.
Consequences: malformed tokens and stale rate-limit buckets are handled safely; deploy-time proxy hardening remains an owner/deploy follow-up.

## D51 - Settings page length
Date: 2026-12-04
Decision: the main Settings page keeps its existing advanced-subpage grouping; no further length reduction is planned for this release.
Reason: advanced controls already live in subpages, so the main page is within the intended length; a no-op audit found no missing grouping.
Consequences: revisit only if new top-level sections are added.

## D52 - Focus next-phase action end to end
Date: 2026-12-04
Decision: the focus alarm notification action starts the next focus/break phase, including cold start. Native AlarmPlugin posts Start break/Start focus, MainActivity forwards focusNext, AppShell sets pendingFocusNext, and FocusScreen consumes the initial value with a manual listener that fires immediately. D47's follow-up note is superseded.
Reason: the native action already existed; the missing piece was Dart consuming the pending value when the screen mounted after it was set.
Consequences: no focus notification action follow-up remains; cold-start and finished-session widget tests cover the path.

## D53 - Cross-isolate sync lease (schema v18)
Date: 2026-12-04
Decision: Drift schema v18 adds `sync_locks` (name, owner, expires_at_utc). Google, Microsoft, and backend sync each acquire a named five-minute lease before running; a busy lease skips that engine, and release is owner-scoped and best-effort in every foreground/background path. Expired leases are stealable.
Reason: the in-memory notifier guard cannot see the WorkManager isolate, so overlapping runners could race on the same database.
Consequences: a killed owner can skip at most the next scheduled run; lease failures fail closed and log only the runtime type.


## D55 - Focus mirror lifetime
Date: 2026-12-04
Decision: rebuildWindow preserves a future scheduled focus alarm row only while the matching focus session exists, is unfinished, and has a targetEndUtc equal to the row's fireAtUtc. Deleted, ended, or mismatched focus rows are removed and their native request codes cancelled.
Reason: close the crash-window ghost alarm left when a session disappears without cancelling its mirror row.
Consequences: focus mirror rows cannot outlive their sessions; normal alarm rebuild cancel semantics apply to ghosts.

## D56 - Branded boot screen
Date: 2026-12-05
Decision: Android uses a dark Android 12 splash with a custom ember vector mark and a dark legacy launch background. Flutter renders an animated ember accretion gate for at least 450ms and at most 2.6s, then fades in 240ms; the web boot uses the same dark CSS mark. Cold-start alarm routes skip the gate and reduced motion shows a static mark.
Reason: replace the default white icon splash with a branded, fast transition without adding artificial startup delay beyond engine and settings load.
Consequences: no bitmap assets; one painter and two controllers run only during boot; status and navigation bars stay dark until the app takes over.

## D57 - OneNote note sync enabled by default
Date: 2026-12-06
Decision: OneNote notes sync is enabled by default after the owner granted the Azure app the Microsoft `Notes.ReadWrite` permission and asked for it to be on. It still requires a signed-in Microsoft account and consent; users who explicitly turned it off keep it off. Note tags are local-only and derived from `#hashtags` in the note body.
Reason: make note portability work without a hidden opt-in while keeping provider consent and account gating explicit.
Consequences: the default privacy posture changes from opt-in to opt-out for note content sent to Microsoft Graph; the live docs (README, PRIVACY, SYNC_SOURCES) describe the new default, and D45's opt-in wording is superseded for OneNote sync.

## D58 - Google Calendar event types (mirrors D6)
Date: 2026-12-08
Decision: Support Google Calendar event types as read/write parity fields: working location, out of office, and focus time, including their provider-specific properties.
Reason: Mirror accepted D6 from the sync-parity plan to keep event-type behavior explicit and portable across sync surfaces.
Consequences: Google event mapping/sync must preserve these event types and properties; unsupported provider-specific fields remain documented limits rather than silent drops.

## D59 - Microsoft online meetings (mirrors D7)
Date: 2026-12-08
Decision: Create Microsoft Teams online meetings by default where the Microsoft calendar flow creates online meetings, and preserve existing join URLs when syncing/updating events.
Reason: Mirror accepted D7 from the sync-parity plan so meeting links are stable and users do not lose join information.
Consequences: Microsoft event create/update paths must carry online-meeting metadata and must not overwrite an existing join URL with an empty/default value.

## D60 - Contacts read-only import (mirrors D8)
Date: 2026-12-08
Decision: Contacts are a read-only import for both Google People and Microsoft Contacts; no write-back/sync-to-provider contact mutation path.
Reason: Mirror accepted D8 from the sync-parity plan; contact write-back has higher risk/permission scope than needed for attendee picking.
Consequences: UI/sync expose import/refresh only; local contact rows may be soft-deleted when absent from provider import, and no provider contact edits are issued.

## D61 - Automatic cloud backup at startup (mirrors D9)
Date: 2026-12-08
Decision: Cloud backup runs automatically at app start (throttled) in addition to the existing manual backup trigger.
Reason: Mirror accepted D9 from the sync-parity plan to reduce data-loss risk without requiring user action.
Consequences: Startup path needs provider/token wiring and throttling; backup naming remains `ephemeron-backup*` and backup content/attachment names follow privacy rules.

## D62 - Microsoft To Do shared lists API-limited (mirrors D10)
Date: 2026-12-08
Decision: Microsoft To Do shared lists are documented as API-limited; do not fake shared-list sync semantics that Microsoft Graph does not support reliably.
Reason: Mirror accepted D10 from the sync-parity plan to avoid false parity claims and unsafe writes.
Consequences: Sync/docs/UI must label shared-list behavior as limited; only supported operations are attempted, with no unsupported shared-list mutation guarantees.

## D63 - Cloud backup auto-enabled on account connection
Date: 2026-12-08
Decision: Cloud backup upload auto-enables when a Google or Microsoft account is connected. An unset preference follows the connected account; an explicit user off always wins and survives sign-out/sign-in; local automatic backups are unaffected.
Reason: Owner request: connecting an account should not require a second manual step to start backups.
Consequences: Uploads may begin automatically after sign-in; Settings must show the effective state and let the user turn it off; privacy docs and SYNC_SOURCES must state auto-on-connect rather than explicit opt-in; `Validate cloud backup` reports consent/account/token without uploading.

## D64 - Cloud backup selects an account with a usable token
Date: 2026-12-08
Decision: When several Google or Microsoft accounts are connected, cloud backup uses the first candidate (active account first, then sign-in order) that can produce a non-empty access token. A connected account without a working token never shadows a healthy provider. When no candidate has a token, the first connected account is still selected so the check reports no-token rather than no-account. Startup status distinguishes not-due, off, no-account and failed outcomes instead of rendering every skip as "No signed-in cloud provider".
Reason: Owner device report: a freshly connected Microsoft account was ignored because stale Google accounts were listed first, and a throttled startup attempt showed "No signed-in cloud provider" even though accounts were connected.
Consequences: Account selection may read or refresh tokens at startup and when Settings/validation reads the provider; status text reflects the actual outcome; docs must not describe provider choice as Google-only precedence.

## D65 - OneNote section names sanitized from folder paths
Date: 2026-12-08
Decision: Folder-derived OneNote section names join path segments with " - " and replace OneNote-forbidden characters (? * \ / : < > | & # ' " % ~) with "-". Remote section names keep their original display name when mirrored back.
Reason: Device sync failed with HTTP 400 "The name value contains invalid characters" because nested folders were joined with " / " and folder names were passed through unchanged.
Consequences: Nested folders map to valid flat section names; names that differ only in forbidden characters intentionally converge on one section; page content and titles are unaffected.

## D66 - Account health dots and per-account reconnect
Date: 2026-12-08
Decision: Settings and the Accounts screen show a per-account health dot. An account is healthy when it is not marked for reconnection and a bounded (5 s) token probe succeeds; otherwise it is stale and the row offers a Reconnect action. Green/red/grey is paired with a semantics label and a text state ("Reconnect required"), so color is never the only signal.
Reason: Owner request: connected accounts that cannot produce a token were invisible and only surfaced later as a generic validation failure.
Consequences: Opening Settings or Accounts may silently refresh provider tokens; a slow, offline or transient probe shows stale until it succeeds; no token value or probe error is logged.

## D67 - Cloud backup restore from Drive/OneDrive
Date: 2026-12-08
Decision: Settings > Backup and restore lists the latest cloud backup and restores it only after a preview and explicit confirmation. Restore downloads the versioned JSON snapshot through CloudStorageSync, validates it, writes a pre-restore local snapshot, then replaces rows through BackupService.restoreWithSnapshot. Habits, habit_logs and focus_sessions are part of the snapshot. Only the latest remote backup is offered. Local export/restore and cloud restore share one busy gate.
Reason: close the missing restore half of full sync so habits and focus data can return from the user's Drive/OneDrive without the backend.
Consequences: restore is destructive but reversible through the pre-restore snapshot; upload consent is not required for a read/restore; no backend involvement; older remote backups are not selectable yet; web keeps the existing file import/export surface.

## D68 - Time habit credit toward focus goals
Date: 2026-12-08
Decision: a completed minute-unit habit log contributes its logged minutes to the daily and weekly focus goal progress, minus qualifying focus minutes already counted for the same linked habit and day (clamped at zero). Skipped, undone and non-minute habits contribute nothing. Goal windows use local day keys and roll at local midnight; the focus history metrics keep their existing source and semantics.
Reason: owner report that marking a time habit done did not count toward either focus goal.
Consequences: derived read model, no schema migration and no writes from the UI; linked focus sessions cannot be double counted; a running linked session uses the same window-end reference as the focus totals.

## D69 - FAB Phase 0 typed edit foundation
Date: 2026-12-08
Decision: add a typed QuickCreateRequest, edit state and entity-to-draft loaders for task, event, habit, countdown and note, plus update/delete dispatch and alarm prerequisites. Keep the legacy int request and all old surfaces for now; no production caller opens edit mode yet.
Reason: foundation for replacing the old entity editors with the FAB sheet without losing capabilities in one risky step.
Consequences: Phases 1-6 in TODO still own parity and old-surface removal; event edit currently uses a temporary all-scope placeholder and an entity load failure falls back silently.

## D70 - Boot gate and deterministic mark frame
Date: 2026-12-08
Decision: remove the hard-coded LOCAL-FIRST subtitle. The boot mark uses a shorter 1600ms intro loop while the compact brand mark keeps 2600ms. When animation stops, the mark settles deterministically on EphemeronMarkPainter.restPhase 0.5, including reduced motion, and a new sync starting during the settle resumes the loop.
Reason: owner report that the boot mark did not animate and the sync mark stopped at arbitrary frames.
Consequences: one documented idle frame; device boot recording shows the mark moving; rest/settle/restart are covered by tests; no new assets or dependencies.

## D71 - Cloud backup validation probes the provider
Date: 2026-12-08
Decision: Validate cloud backup now performs a read-only provider appdata list probe after consent/account/token. 403 SERVICE_DISABLED reports provider-disabled, other 401/403 reports reconnect/denied, network/server reports unreachable, and ready is reported only on a successful probe. Failure logs carry only a sanitized kind/status/reason. A test-only client provider injects the probe.
Reason: device diagnosis showed Validate reporting Ready while the real startup upload failed with the Drive API disabled.
Consequences: validation needs a network round trip; offline validation reports unreachable; the Settings message now tells the owner to enable the provider API.

## D72 - Google Drive API disabled on the OAuth project
Date: 2026-12-08
Decision: record the device root cause as an owner/project action: startup upload returns auth 403 SERVICE_DISABLED, which means the Google Drive API is disabled in the Google Cloud project behind the OAuth client. No app code change can enable it; the app now surfaces the provider-disabled state.
Reason: the real-device forced-due upload failed twice while Validate was green; the sanitized reason was captured on a profile build.
Consequences: Google Drive upload and restore real-device verification remain blocked until the owner enables the Drive API; the off switch, local backup and the provider-disabled message are verified.

## D73 - FAB is the single edit/detail/container surface
Date: 2026-12-09
Decision: entity create/edit and read/action flows live in the quick-add pill. Typed QuickCreateRequest drives create/edit/detail modes; legacy entity editors, detail/action sheets, the legacy quick-add sheet and the duplicate domain parser are removed. Detail panes reuse the existing body widgets, container management reuses the existing list dialogs from a FAB manage-lists sheet. Legacy draft JSON restores through QuickCreateRequest.restoredDraft.
Reason: complete the six-phase parity migration without duplicating the existing detail UI or losing destructive-action semantics.
Consequences: one editor surface and one parser; pill close is owned by the shell, so detail actions never pop the underlying route; detail mode disables submit; note create carries linkedEventId; branch container FABs are gone.


## D74 - Phase 1 home-screen widgets native RemoteViews
Date: 2026-12-17
Decision: Phase 1 home-screen widgets (month calendar, matrix/counts, habits family) render via native RemoteViews layouts instead of Flutter offscreen images; Dart pushes data through HomeWidgetPreferences and Android providers read prefixed keys. Per-widget-type settings are stored in SharedPreferences/WidgetConfigStore; headless push paths keep widgets updated in background.
Reason: avoid heavy bitmap rendering and improve reliability/offline behavior for Android home widgets.
Consequences: new native layouts/info XML/providers added; docs/WIDGETS.md documents keys and pending device verification; Android device testing remains pending adb authorization.

## D75 - App-aware widget palette and rich native month widget
Date: 2026-12-17
Decision: Phase 1 Android widgets use an app-aware palette resolved from app settings (Match app default; Light/Dark/Transparent overrides kept). A pure-Dart WidgetPalette resolver maps theme/brightness/accent/background to ARGB keys pushed as widget extras; native providers read the same keys with legacy theme fallbacks. The month widget renders a full 6-week grid with per-day event/habit pills, selected-day agenda, responsive height tiers, and an in-widget day-selection broadcast receiver (writes selected_key and re-renders; no app launch).
Reason: phase 1 widgets rendered as plain white boxes with thin content and did not match the app theme; the month widget needed calendar-like context instead of day dots only.
Consequences: new palette contract (bg/surface_alt/on_surface/on_surface_variant/outline/accent/on_accent/accent_soft/is_dark) and month payload keys (days, selected_key) are shared by Dart binders/headless push and native providers; legacy non-phase-1 widget families still use the generic shell and remain follow-up; iOS/widgets beyond phase 1 unchanged.

## D76 - Long full-screen alarm rings natively and survives app resume
Date: 2026-12-25
Decision: full_long starts its looping clock-style ring from the native fire path even when unlocked and RingScreen is not visible; full_short still starts audio from RingScreen after the first frame. Dart overdue reconciliation queries the native active ring request code before settling fired rows so an active long ring is not marked missed/cancelled on resume. Audibility enforcement, max alarm-volume boost/restore and exclusive transient audio focus apply only to full_long; full_short keeps normal alarm-stream audio. Supersedes D37 for full_long containment.
Reason: full_long is a clock-style alarm and must sound while the device is unlocked; losing it when the app opens after 2 minutes defeats that contract, and boosting full_short ignored user alarm volume.
Consequences: full_long may ring without a visible RingScreen, dismiss/snooze stop it natively, and live device verification of native ring flow remains required.

## D77 - Remove Stream surface
Date: 2026-12-28
Decision: completely remove the Stream feature: feature code, routes, navigation destination, settings toggle, l10n strings, tests, and docs. Retired /stream links and legacy /tab7 resolve to Today; stored settings.streamEnabled and nav id 8 are ignored; navigation order is normalized to ids 0..7.
Reason: owner requested complete removal of the opt-in Stream surface.
Consequences: navigation has eight destinations (0..7) and no Stream opt-in; behavior and data for all other features are unchanged.

## D78 - Unique habit log per habit and day
Date: 2026-12-28
Decision: schema v21 adds a unique index on `habit_logs(habit_id, day_key)` and merges pre-existing duplicate rows before creating it. Merge keeps the earliest id, `amount = max`, `done = any`, `skipped = all && !done`, and the newest `updated_at`. Habit log mutations run in one transaction with their outbox enqueue and habit touch.
Reason: concurrent Done/+1/timer/UI writes could create duplicate day rows, which then broke lookups and lost increments.
Consequences: one log row per habit-day is enforced by SQLite; concurrent increments serialize transactionally; backup restore must deduplicate the same way before insert.

## D79 - Immutable recurring task series origin
Date: 2026-12-28
Decision: schema v21 adds `tasks.series_origin` and backfills it from the earliest non-null `recurrence_key` in the series (or the row's own date). Created recurring tasks store the first effective occurrence date; generated successors inherit it unchanged. `nextTaskDueDate` expands `COUNT` rules from this origin, and `from_completion_date` additionally caps total occurrences by materialized series row count.
Reason: re-expanding a COUNT rule from the current occurrence reset the counter, so recurring task COUNT series never ended.
Consequences: new series stop at COUNT; legacy rows without an origin fall back to their earliest surviving series date or current date, so a series whose older rows were purged may still behave like an unbounded legacy series until edited.
