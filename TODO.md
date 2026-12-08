# TODO

## Open

### Device / owner / legal / store / platform
- [ ] Android device: week-widget build/launcher/tap navigation and 4x2 setup on Motorola One Fusion.
- [ ] Android device: alarm ring flow (audio/flashlight, cold/warm taps, Snooze/Dismiss/Open, Android 14+ no full-screen-intent permission, notifications-disabled missed, locked-device keyguard biometric, no minute-repeat re-alert).
- [ ] Android device: 2026-11-16 alarm checks (no multi-ring after hibernation, overdue missed, long audio only on rendered RingScreen, >2-min active ring survives resume auto-snooze 10 min with toast, stale deliveries without fire time do not ring).
- [ ] Android device: native notification Dismiss does not run Dart; next habit occurrence scheduled on next app open.
- [ ] Android device: Google sign-in and runtime permissions (debug/release, decline path, device-calendar import/settings, reminder/alarm/exact-alarm/full-screen prompts). Owner: Google Cloud SHA-1, Calendar/Tasks APIs, Web serverClientId match.
- [ ] Android device: multi-account silent restore (restart with 2+ granted accounts; no picker; each token used; revoked grant shows reconnect banner).
- [ ] Owner: Microsoft web sign-in Entra SPA redirect registration for http://localhost:8080/auth.html (Android primary target).
- [ ] Real-account checks: shared Google/Microsoft calendars, freeBusyReader, recurring exceptions moved/cancelled, Google single-occurrence edit/delete, multi-account restart + reconnect banner, device-calendar refresh, force-sync error paths.
- [ ] Visual/a11y checks on device: themes, More command center, onboarding, quick add, search, calendar, tasks, notes/auth, habits/focus/countdowns, alarm ring navigation, matrix density/peek at 2.5x/3x text, notes grid perf, 320dp large-text layouts.
- [ ] Android device perf/profile (new UI 2026-11-18): Today/Tasks/Calendar frame build/raster on mid-range 60Hz and 120Hz; cold/warm start and idle RAM; battery idle and during focus session. No numbers before run.
- [ ] Android 12+ device: dynamic colour (accent changes, light/dark/AMOLED, null fallback).
- [ ] Android device: denied states (notifications, exact alarms, full-screen intent) and Settings fix-it rows at 320dp/200%.
- [ ] Device visual pass 320dp/200%: Calendar, Habits, Focus, Countdowns, Notes, Matrix, Search, Quick Add (focus rings, 48dp targets, keyboard/touch).
- [ ] Android device: Stream opt-in direct-link/restore repeat check (widget tests already cover).
- [ ] Platform builds not run on Linux host: iOS, macOS, Windows.
- [ ] Owner: set GitHub Actions repository variable GOOGLE_WEB_CLIENT_ID (and GOOGLE_WEB_CLIENT_SECRET if used) for Pages Google sign-in.
- [ ] Owner: confirm env/android.json renewed for Android (still contains previous default client id).
- [ ] Owner: Play declarations, backup rules, release-build verification (code-level review done in docs/SECURITY_REVIEW.md).
- [ ] Owner/legal: privacy policy lawyer sign-off (draft docs/PRIVACY.md EN/PT).
- [ ] Owner: store assets and staged rollout.
- [ ] Owner/macOS+Xcode: iOS home-screen widgets (WidgetKit extension, App Group, signing, SwiftUI; docs/IOS_WIDGETS.md) and Critical Alerts entitlement + App Store Connect request.

### Blocked / follow-up
- [ ] Stale orchestration branches not merged into master: `orch/microsoft-sync-closeout/t3-20261204-115906` (its unique commit is already cherry-equivalent to `a509fb66`) and `orch/microsoft-sync-full/u8-20261204-100158` (superseded Dec-4 docs that contradict the default-on OneNote policy). Owner: delete after review. Reason: merging would duplicate history or reintroduce outdated docs.
- [ ] Note search: add a regression test that a soft-deleted note with a matching hashtag is excluded from tag-relation search.
- [ ] Note updateNote: align or document the unchanged-body `updatedAt` behavior versus the tag no-churn acceptance wording.
- [ ] Linux token sharing for background sync: blocked on an owner-approved secret-sharing design; no insecure fallback.
- [ ] Google Calendar incremental sync 410 on primary calendar: needs real-account/API reproduction.
- [ ] Backend deploy hardening (reverse-proxy client_max_body_size ~1MB, strip/overwrite X-Forwarded-For, run API as non-root with least-privilege deno flags): deploy owner.
- [ ] Ephemeron domains rollout (u10d): owner DNS/hosting steps pending (Cloudflare records, Pages custom domain, tunnel/route for api, OAuth console origins).
- [ ] Docker image build unverified: docker daemon/sudo unavailable.
- [ ] Web cold-boot hash deep links (/#/tasks) overridden by router initialLocation/session restore: follow up only if bookmarks must survive reload (product decision).
- [ ] Microsoft shared-primary calendars not enumerable without owner address (provider API limitation; manual import exists).
- [ ] Stream Phase 0 perf gate (frame build/raster, cold start, memory, 2000-mark scroll): requires Android device/emulator; unmeasured.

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
- [ ] Full-screen alarm audio confined to visible RingScreen; if screen cannot open, alarm becomes missed.
- [ ] Linked countdowns local-only; not sent to backend.
- [ ] Note tags are local-only and derived from body hashtags: notes are not backend-synced (backend engine covers habits/focus; note sync is OneNote-only), so note tags have no outbox/sync path. Tags come from #tags in the note body (no separate tag editor); editing the body re-derives them.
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
- [ ] Owner: enable the Google Drive API for the OAuth client's Google Cloud project. Device RQCXA02094D returns `auth 403 SERVICE_DISABLED` on startup upload; `Validate cloud backup` now reports the provider-disabled state. After enabling, rerun the forced-due startup upload and confirm `Uploaded to Google Drive`. Off-switch/local-backup behavior is already verified.
- [ ] Real-device cloud restore: after the Drive API is enabled, list and restore a cloud backup on RQCXA02094D; confirm habits, habit_logs and focus_sessions rows return and the pre-restore snapshot exists.
- [ ] Real-device `Validate cloud backup` after the Drive API is enabled: expect `Ready: Google Drive connected`. Provider-disabled message already verified on device with the API disabled.
- [ ] Cloud restore error mapping: map `auth 403 SERVICE_DISABLED` in the restore listing to the provider-disabled message; it currently falls back to the generic reconnect message.
- [ ] Contacts import fails for every connected account (`[bg-sync] contacts ... failed`); verify Google People/Microsoft Contacts scopes on real accounts and reconnect accounts whose consent predates them.
- [ ] Sync-parity UI affordance gaps: expose/confirm per-surface sync state and conflict affordances where still missing (review against real-device UX pass).

### FAB entity parity (Phase 0 merged; Phases 1-6 open)
- [ ] Phase 1 task: add subtask management and remote checklist to the FAB task edit pane, preserve move-on-list-change/tag semantics, rewire task edit call sites to typed requests, then remove `task_editor_sheet.dart` and its parts.
- [ ] Phase 2 event: categories, contacts picker, structured custom repeat, conflict warning, occurrence scope, linked-note sync and move-to-calendar in the FAB event edit pane; rewire contextual creation; remove `event_editor_sheet.dart`.
- [ ] Phase 3 habit + countdown: edit/delete-with-undo, free-form amount, new-section affordance, event-linked countdown; rewire; remove both editor sheets and the countdown tile popup after re-homing it.
- [ ] Phase 4 note: embed markdown toolbar, attachments and links in the FAB note pane, plus duplicate/move/export/delete and meeting template; remove the `NoteEditorScreen` route and keep `note:<id>` restore working.
- [ ] Phase 5 FAB detail/action mode: event/task/habit read, RSVP, complete/skip/subtasks, reschedule/move/duplicate/delete; remove the event/task/habit detail and action sheets.
- [ ] Phase 5 containers: task-list create/edit/delete-with-move-or-delete and smart-list editor panes from the FAB; remove branch FABs and container dialogs.
- [ ] Phase 6 shell migration: share intent, `new_event` launcher, `openSheet` restore descriptors, old quick-add sheet and parser removal; regenerate test runner.
