# TODO

## Open

### Bug audit remediation
Details and acceptance tests in [docs/BUGFIX_PLAN.md](docs/BUGFIX_PLAN.md). Schema and backup format changes need owner approval.

- [ ] B01 (P0): Make backup export/restore complete, FK-safe and versioned (v1 compatibility + non-restored queue/cursor policy).
- [ ] B02 (P0): Add QuickAdd open-generation guards and immutable, close-flushed note autosave snapshots.
- [ ] B03 (P0): Wrap local repository writes and outbox enqueues in single transactions.
- [ ] B04 (P0): Add unique habit-log (habitId, dayKey) index, duplicate merge migration and transactional upserts.
- [ ] B05 (P1): Reuse D64 token-aware cloud account selection headless and rebuild alarms after headless sync.
- [ ] B06 (P1): Register/provide native alarm cancellation in headless engines and mark DB cancelled only after native success.
- [ ] B07 (P1): Serialize alarm rebuild/snooze mutations with one mutex and add native FGS/audio failure fallback plus logging.
- [ ] B08 (P1): Scope biometric lock exemption to verified /ring route and clear active ring provider on failed navigation.
- [ ] B10 (P1): Preserve recurring task COUNT origin and implement (or stop accepting) BYSETPOS.
- [ ] B11 (P1): Claim pending undo ops atomically and defer unstamped Google 404s instead of dropping them.
- [ ] B12 (P1): Make EventDetailPane watch live Drift streams and add visible Close on not-found detail panes.
- [ ] B13 (P1): Shift planned dates on bulk reschedule, route Weekly Review via cache coordinator, add midnight day rollover and fix review back navigation.
- [ ] B14 (P2): Support/resume >50-page Google pulls and show a specific pagination-limit sync diagnostic.
- [ ] B15 (P2): Document Google Tasks recurrence as local-only and test remote-completed recurring tasks.
- [ ] B16 (P2): Sweep remaining 24h local-day arithmetic and clean fallback auto-pop, dead contacts provider and multi-DB test warning.
- [ ] B17 (P1, owner decision): Reconcile plaintext JSON cloud backup payloads with "encrypted cloud backup" claims (implement E2EE envelope or correct docs).
- [ ] B18 (P1): Prevent multi-device cloud backup uploads from silently overwriting newer remote snapshots with older local state.

### Device / owner / legal / store / platform
- [ ] Android device: week-widget launcher pin/tap navigation and 4x2 setup on Motorola One Fusion.
- [ ] Android device: alarm ring flow (audio, cold/warm taps, Snooze/Dismiss/Open, locked-device keyguard, hibernation/no multi-ring, overdue missed, long audio, resume auto-snooze, stale deliveries). NOT executed live 2026-12-09: no trigger could be created (event creation blocked, see FAB finding; task creation works but alarm-style could not be set before the session ended). Grants verified (notifications allowed, USE_EXACT_ALARM + full-screen intent granted). No flashlight/torch code exists in app/lib. RingScreen actions + 30 s auto-snooze/toast + canOpenRingScreen guards covered by widget tests (alarm_notification_actions_case, ux_alarms_case, green).
- [ ] Android device: 2026-11-16 alarm checks (no multi-ring after hibernation, overdue missed, long clock-style ring starts natively and survives resume past the 2-min grace, full_short audio only from RingScreen, >2-min active ring survives resume auto-snooze 10 min with toast, stale deliveries without fire time do not ring). Code-mapped 2026-12-09 (rebuild.dart reconcile-before-plan, firedGraceMs=2 min, missed retention 24 h, maxRepeats=30) and updated 2026-12-25 (D76 native full_long ring + resume protection, short-only volume policy); live execution blocked (see ring-flow item).
- [ ] Android device: native notification Dismiss does not run Dart; next habit occurrence scheduled on next app open. Code-verified 2026-12-09 (AlarmActionHandler handles only DONE/PLUS_ONE; plain Dismiss is native-only; rebuildWindow runs on next open). Live observation still open.
- [ ] Android device: Google sign-in and runtime permissions: verified on SM A556E 2026-12-09 (calendars enumerate across 3 Google + 1 Microsoft accounts; device-calendar import decline path with Settings snackbar + grant path with READ_CALENDAR retained; notification deny/allow priming; exact-alarm + full-screen intent granted). USE_EXACT_ALARM/USE_FULL_SCREEN_INTENT are not revocable via pm, so their deny UI needs manual system-Settings toggling. Sign-in decline path remains. Owner: Google Cloud SHA-1, Calendar/Tasks APIs, Web serverClientId match.
- [ ] Android device: multi-account silent restore: restart with 2+ granted accounts verified 2026-12-09 on SM A556E across ~10 restarts (3 Google + 1 Microsoft, green dots, no picker, no banner; per-account syncNow ok). Revoked-grant reconnect banner still untested (no revoked account available).
- [ ] Owner: Microsoft web sign-in Entra SPA redirect registration for http://localhost:8080/auth.html (Android primary target).
- [ ] Owner: Entra admin center → App registrations → Authentication → add `http://localhost` under Mobile and desktop redirect URIs, otherwise Linux/Windows loopback sign-in fails with `invalid_request` on `redirect_uri` (any ephemeral port is accepted; `127.0.0.1` is not). No code or rebuild needed after adding it.
- [ ] Real-account checks: shared Google calendars (academic/shared enumerate on SM A556E) and Microsoft calendar verified 2026-12-09; Google Calendar 410 REPRODUCED on real account with full-pull recovery (`calendar pull failed status=410`, syncNow ok); device-calendar import ran; force-sync Retry verified (errors persist with timestamps); multi-account restart verified. Remaining: freeBusyReader observation, recurring exceptions moved/cancelled, Google single-occurrence edit/delete (skipped 2026-12-09: destructive to owner data), revoked-grant reconnect banner.
- [ ] Visual/a11y checks on device: verified 2026-12-09 on SM A556E (True-black/yellow/Compact owner theme; More command center; search incl. empty state; calendar week view; Matrix; OneNote notes incl. syncing state; habits incl. rings/streaks/time goals; focus incl. goals/timer; countdowns empty state). Code fixes 2026-12-25 (widget tests green): FAB clearance added at scroll ends (focus/today/tasks/notes), calendar hour gutter clamps labels at 320dp/200%, Matrix headers/mode labels stay single-line, legacy OneNote entities heal from cached HTML. Nav-bar labels hide at 2.5x+ text by design. Remaining device recheck: onboarding, quick add, notes/auth screens, alarm ring navigation, notes grid perf, Quick Add at 320dp.
- [ ] Android device perf/profile: cold start 336 ms / warm 0 ms and idle PSS ~250 MB measured on SM A556E (2026-12-09); battery 79% unchanged over ~40 min of active testing (no controlled idle run); renderer is Impeller/Vulkan (per logcat), so `gfxinfo` stays at 0 frames and frame build/raster needs DevTools profiling instead. Remaining: battery idle/focus-window drain, notes grid perf.
- [ ] Android 12+ device: dynamic colour verified 2026-12-09 on SM A556E (ON: system periwinkle accent replaced custom yellow across switches/checkmarks; OFF: custom #fdd835 restored; AMOLED true-black is the active owner theme). Light/dark switch + null-fallback on non-Android remain.
- [ ] Android device: denied states: notifications deny/allow + fix-it rows verified (Allow prompt, App settings link); exact-alarm and full-screen intent are granted and not revocable via pm, so their deny UI needs manual system-Settings toggling. Settings fix-it rows at 320dp/200% not yet inspected.
- [ ] Device visual pass 320dp/200%: verified 2026-12-09 on SM A556E (Habits/Today/Calendar/Focus/Countdowns-empty/Notes/Matrix/Search/Settings): readable, no overflow crashes; truncation everywhere (Matrix quadrants worst); FAB overlaps cards; nav labels vanish at 2.5x/3x (Habits 2.5x + 3.0x pass with ellipsis, no overflow). Code fixes 2026-12-25 cover FAB clearance, calendar gutter clamping and Matrix single-line headers/labels; device recheck pending. Quick Add at 320dp and notes grid perf remain.
- [ ] Platform builds not run on Linux host: iOS, macOS, Windows.
- [ ] Owner: set GitHub Actions repository variable GOOGLE_WEB_CLIENT_ID (and GOOGLE_WEB_CLIENT_SECRET if used) for Pages Google sign-in.
- [ ] Owner: confirm env/android.json renewed for Android (still contains previous default client id).
- [ ] Owner: Play declarations, backup rules, release-build verification (code-level review done in docs/SECURITY_REVIEW.md).
- [ ] Owner/legal: privacy policy lawyer sign-off (draft docs/PRIVACY.md EN/PT).
- [ ] Owner: store assets and staged rollout.
- [ ] Owner/macOS+Xcode: iOS home-screen widgets (WidgetKit extension, App Group, signing, SwiftUI; docs/IOS_WIDGETS.md) and Critical Alerts entitlement + App Store Connect request.

### Blocked / follow-up
- [ ] Phase 2 home widgets: remaining legacy widget families beyond phase 1 (month/matrix/habits) still need the app-aware palette and native-layout polish; gated on owner approval before scope/implementation.
- [ ] Device repro follow-up for FAB/Advanced automation blockers (found 2026-12-09 on SM A556E, release build): code-fixed 2026-12-25 with widget tests green: (a) `TokenizedTitleField` syncs `plainTitle`/`draft.title` while the IME composing region is valid and only defers token commit; (b) entity requests coerce create to edit and task-row tap has a regression test; (c) settings rows expose merged labelled tap/toggle semantics and switch rows toggle on row tap. Needs human-typed device repro + debug-log follow-up before the live alarm-ring E2E can run.
- [ ] Test artifact left on device 2026-12-09: empty local calendar `ring cal` (visibility OFF; no in-app delete UI exists for local calendars). Owner: delete if a removal path is added, else ignore.
- [ ] Stale orchestration branches not merged into master: `orch/microsoft-sync-closeout/t3-20261204-115906` (its unique commit is already cherry-equivalent to `a509fb66`) and `orch/microsoft-sync-full/u8-20261204-100158` (superseded Dec-4 docs that contradict the default-on OneNote policy). Owner: delete after review. Reason: merging would duplicate history or reintroduce outdated docs.
- [ ] Linux token sharing for background sync: blocked on an owner-approved secret-sharing design; no insecure fallback.
- [ ] Google Calendar incremental sync 410 on primary calendar: REPRODUCED on real account 2026-12-09 (`calendar pull failed status=410 kind=not_found`, full pull of 280 events follows, syncNow ok). Remaining: confirm the sync-token reset persists and no event loss on the affected calendar.
- [ ] Ephemeron domains rollout (u10d): owner DNS/hosting steps pending (Cloudflare records, Pages custom domain, tunnel/route for api, OAuth console origins).
- [ ] Docker image build unverified: docker daemon/sudo unavailable.
- [ ] Web cold-boot hash deep links (/#/tasks) overridden by router initialLocation/session restore: follow up only if bookmarks must survive reload (product decision).
- [ ] Microsoft shared-primary calendars not enumerable without owner address (provider API limitation; manual import exists).

### Accepted limits / upstream notes (open)
- [ ] UI English-only by decision; full localization is separate owner-approved effort.
- [ ] Google has no single-token cross-account move; cross-account copy/delete requires both accounts synced at least once.
- [ ] Initial unbounded Google full sync can be heavy on very large calendars.
- [ ] Google restore silent per account; revoked grant needs one interactive reconnect; web cannot refresh after reload; legacy iOS accounts need one reconnect.
- [ ] Device calendars: manual refresh, fixed [now-30d, now+365d] window; rows drifting outside window soft-deleted; no background live device sync.
- [ ] Sync diagnostics show only non-personal allowlisted labels.
- [ ] Native notification Dismiss schedules next habit occurrence on next app open (no headless worker).
- [ ] wakelock_plus held at 1.8.0 due to dbus pin; revisit when either relaxes.
- [ ] Do not run release build while flutter run active (both rewrite GeneratedPluginRegistrant.java).
- [ ] Alarm missed history retained 24 h only.
- [ ] Full-screen short alarm audio still starts from visible RingScreen; if screen cannot open, short alert becomes missed. Full_long starts natively and does not require the screen.
- [ ] Linked countdowns local-only; included in cloud backup snapshots only.
- [ ] Note tags are local-only and derived from body hashtags: note sync is OneNote-only, so note tags have no outbox/sync path. Tags come from #tags in the note body (no separate tag editor); editing the body re-derives them.
- [ ] Habit statistics use local logs; weekly-target stats show current week only.
- [ ] Three plugins still apply Kotlin Gradle Plugin (flutter_web_auth_2, home_widget, workmanager_android): upstream.
- [ ] Generated l10n header ignores deprecated_member_use; revisit when generator migrates.
- [ ] Release build warns CupertinoIcons font absent; no app code uses it.
- [ ] AGP/Gradle/Kotlin above Flutter 3.50 max-known but build-verified.

### Sync parity deferred / accepted gaps
- [ ] Calendar group pull not implemented (Google/Microsoft calendar group surfaces).
- [ ] Event attendee type parsed but not persisted as first-class field.
- [ ] OneNote ink editing deferred (ink remains read-only).
- [ ] OneNote history/templates/password/sharing/search API surfaces deferred (API/product limits).
- [ ] Microsoft To Do shared lists remain API-limited; no fake shared-list mutation parity.
- [ ] Contacts import still fails for every connected account on device 2026-12-09 (`[bg-sync] contacts google failed` x3 + `contacts microsoft failed`, ContactsSyncException in logcat); verify Google People/Microsoft Contacts scopes on real accounts and reconnect accounts whose consent predates them. Sync issues screen + per-row Retry verified (failures persist with timestamps).
- [ ] Sync-parity UI affordance gaps: expose/confirm per-surface sync state and conflict affordances where still missing (review against real-device UX pass). 2026-12-09 notes: OneNote card preview showed raw HTML entities (`gest&#227;o`); code-fixed 2026-12-25 by healing pre-decode rows from cached HTML on sync without re-download (widget tests green); device verify pending. `Syncing...` indicator renders on Notes.

