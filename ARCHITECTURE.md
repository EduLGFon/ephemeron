# Architecture

Design contract for Ephemeron. Feature specs live in `docs/`. Setup and version pins in `README.md`.

## 1. Principles

- Fast, light, low battery, offline-first, secure, LGPD-compliant.
- Budgets (mid-range Android): cold start <600ms, warm <200ms, frame <16ms, idle RAM <150MB, background CPU zero when idle, battery <1%/day, APK <15MB/ABI, web initial <2MB gzip, any screen query <10ms for 50k rows.

## 2. Stack

- Flutter 3.50.1 stable, Dart 3.14.0, AOT release, Impeller on.
- UI via standalone material_ui and cupertino_ui design packages (Flutter 3.50 deprecates package:flutter/material.dart and package:flutter/cupertino.dart).
- Android toolchain: AGP 9.5.1, Gradle 9.9.1, Kotlin 2.4.21.
- State: flutter_riverpod, plain providers, no codegen. Use `select`/`family`.
- Routing: go_router, StatefulShellRoute.indexedStack.
- DB: drift on SQLite. Native: sqlite3 WAL, synchronous=NORMAL, foreign_keys=ON, background isolate. Web: Drift WASM, OPFS with IndexedDB fallback.
- Google: thin http REST client (events, calendarList, tasks, tasklists). Sign-in via google_sign_in v7 (mobile) and loopback OAuth PKCE (desktop). No googleapis.
- Backend (own VPS, habits/focus only): Deno + Hono + Postgres, JWT access (15 min) + rotating refresh, Argon2id. Never receives Google data. Client uses HttpBackendAuthRepository.
- Alarms: native Kotlin module via platform channel. No Dart isolate wakes to ring.
- Markdown: markdown parser + custom lightweight renderer to TextSpan. Preview lazy, cached per note version.
- Deps: every new package needs reason, size check, maintenance check. Pin versions; upgrade one at a time.

## 3. Architecture

Feature-first clean architecture.

```
lib/
  core/      time, ids, result types, logger, db, platform channels, theme, design system (core/design: tokens, typography, theme, layout, components)
  data/      drift tables, DAOs, remote clients, mappers, repositories
  domain/    pure Dart: entities, recurrence, parsers, use cases
  features/  today, calendar, tasks, matrix, habits, countdowns, focus, notes, tags, search, settings, auth, sync, alarms, stream
  app/       adaptive shell, destinations, router, session restore, quick add
```

Rules:
- `domain/` has no Flutter or Drift imports; heavily unit-tested.
- UI reads only from Drift streams (single source of truth). Network never feeds UI directly.
- Writes: optimistic local write, enqueue outbox row, sync engine pushes. User never waits for network.
- Dependency direction: features -> data -> core; features/data -> domain; domain imports nothing from Flutter/networking. Widgets hold no business logic.
- Presentation: `core/design` is the shared UI kit (tokens, typography, theme, `AppLayoutScope`, components). Screens do not add parallel styling systems. The adaptive shell decides compact/medium/expanded once. Primary destinations are Today, Tasks, Calendar, Habits and Focus; secondary destinations are Countdowns, Notes, Matrix and Settings.
- Stream is an opt-in secondary surface (`settings.streamEnabled`, default off); it is not a primary destination and direct `/stream` resolves to `/today` while disabled. No Stream feature was removed.

## 4. Platform priority

Android (max), Linux and Web (medium), Windows (low); iOS and macOS supported. Platform-specific APIs guarded with stubs. Unsupported features degrade gracefully.

## 5. Security and privacy (summary)

- Google tokens and Calendar/Tasks data never touch backend. Backend stores only habits, habit logs, and focus sessions via auth REST contract (see `app/lib/data/remote/backend_sync_api.dart`). Cloud backup snapshots (including habits, habit logs and focus sessions) are uploaded to and restored from the user's Drive appDataFolder or OneDrive AppRoot directly; no backup payload or provider token passes through the backend.
- Tokens in flutter_secure_storage via SafeSecureStorage only. Never SharedPreferences, logs, code.
- No analytics, crash-reporting, ads, telemetry SDKs.
- No second local DB beyond Drift, SharedPreferences, flutter_secure_storage.
- TLS only; never disable verification.
- Soft-delete tasks (`isDeleted`); never hard-delete user data without reason.

## 6. Sync layer

- Provider clients: thin REST/Graph clients per provider (`google_api_client.dart`, `microsoft_graph_client.dart`, cloud storage clients). No provider data flows into the backend.
- Sync engines: Google `SyncEngine` (calendar/tasks), `MicrosoftSyncEngine` (calendar/To Do), `MicrosoftNoteSync`/OneNote reconcile module (notes; folder-derived section names are flattened with ` - ` and OneNote-forbidden characters replaced), `ContactsSyncEngine` (read-only contacts import), `CloudStorageSync` (Drive/OneDrive backup upload and restore), `BackendSyncEngine` (habits/focus only). Cloud restore downloads the latest versioned JSON snapshot, previews validated row counts, and only after confirmation calls `BackupService.restoreWithSnapshot` so a pre-restore local snapshot is always written. Habits, habit logs and focus sessions are part of that snapshot.
- Background/startup surfaces: calendar/tasks provider sync surfaces (startup sync skipped when the last sync is within the settled interval), contacts import, OneNote sync (default on, opt-out), cloud backup automatic at startup (throttled, auto-enabled when an account is connected, explicit off wins), after every sync-all (forced) and auto-sync tick (throttled) plus manual trigger. Startup cloud backup uses real provider/token wiring in UI/startup path; the provider is the active account that can produce a usable token, so stale accounts do not shadow a healthy provider. Settings exposes consent toggle, status (not-due/off/no-account/failed) and one-tap validation (consent -> account -> token -> read-only appdata list probe, no upload; reports provider-disabled/denied/unreachable). The Backup and restore section also lists the latest cloud backup and restores it after preview and confirmation; restore needs a signed-in provider but ignores the upload consent switch.
- Accounts surface: Settings and the Accounts screen show a health dot per connected account (healthy, needs reconnect, none) from reconnect marks plus a bounded token probe; stale rows expose a per-account Reconnect action and text state.
- Reconciliation scopes: OneNote reconcile supports authoritative vs incremental scopes; deletion safety requires explicit authoritative scope plus a complete paginated listing. Folder/notebook cleanup is account-scoped.
- Delta cursors: provider sync cursors/sync tokens are stored per account/scope and advanced only on complete successful pulls. A 410 full-resync ends the calendar cooldown once it succeeds; a transient Task-list pull abort is retried once before it is recorded as a failure.
- Sync issues hygiene: recorded per-calendar/list errors are dropped when the target is disabled, deleted, or device-only, so old failures do not accumulate.
- Merge/conflict: optimistic local write + outbox push; 3-way/LWW merge rules in engines; conflict copies/no-data-loss behavior for note/resource conflicts as defined by sync modules (dirty/local-wins safety on deletion conflicts).
- Native tags module: note tags are derived from `#hashtags` in body (`NoteTags`) and mapped by the OneNote native-tag/well-formed-HTML contract; malformed markup is not rewritten destructively.

## 7. Status

See git history for phase status and `TODO.md` for open work.
ARCHITECTURE.md is the design contract; changes here require owner approval when they touch security, privacy, persisted data/schema, or public API contracts.