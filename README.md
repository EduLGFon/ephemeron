# Ephemeron

Offline-first productivity app: calendar, tasks, habits, countdowns, focus, notes, lists. Flutter. Android first; Linux, Web, Windows, iOS, macOS supported. Optional two-way Google and Microsoft Calendar/To Do sync, OneNote notes sync enabled by default (requires a Microsoft account and Notes.ReadWrite), and cloud backups (Drive appDataFolder / OneDrive AppRoot) covering habits, focus and everything else; snapshots are provider-protected plaintext JSON (TLS in transit, Drive/OneDrive storage protection at rest), not app-level end-to-end encrypted.

## Setup

Verified toolchain: Flutter 3.50.1 stable, Dart 3.14.0. Pubspec minimums: Flutter >=3.47.0, Dart >=3.13.0.

```
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter gen-l10n
cd ..
tools/run.sh linux
```

OAuth client JSON files live in `env/` (`android.json`, `linux.json`,
`web.json`; gitignored). `tools/run.sh` and `tools/build.sh` read them and pass
the ids to Flutter through `--dart-define-from-file`. Running `flutter run` or
`flutter build` directly skips them, so Google sign-in stays disabled (or uses
no id at all). Never add client ids back to `app_config.dart`.

Habits and focus sync through cloud backups (Google Drive appDataFolder / OneDrive AppRoot); there is no custom server. Cloud snapshots are plaintext JSON protected by TLS and provider storage protection, not client-side encryption.

Microsoft sync is optional: Calendar and To Do can sync two-way when a Microsoft account is connected. OneNote notes sync is enabled by default and requires the Microsoft `Notes.ReadWrite` scope; turn it off from Notes.

## Commands

- Format: `dart format .`
- Analyze: `flutter analyze`
- Tests: `flutter test` (generated entrypoints `test/shard0_test.dart` to `test/shard3_test.dart`; cases in `test/cases/*_case.dart`)
- Regenerate test runner: `dart run tools/gen_test_runner.dart`
- Codegen: `dart run build_runner build --delete-conflicting-outputs`
- Run: `tools/run.sh [android|ios|linux|macos|web|windows] [flutter args]`
- Builds: `tools/build.sh appbundle`, `tools/build.sh web`, `tools/build.sh linux`, `tools/build.sh windows`
- Fast APK: `tools/build_apk.sh`; Android dev loop: `tools/run_android.sh`

## Docs

- `AGENTS.md` - agent/workspace rules.
- `ARCHITECTURE.md` - design contract.
- `docs/UI_REBIRTH.md` - UI design system, adaptive shell and verification report.
- `docs/ENTITY_DETAILS.md` - tailored FAB detail/action pane for each entity kind.
- `docs/LINUX.md` - Linux desktop prerequisites, run/build commands and headless notes.
- `docs/` - feature specs, API, deploy, privacy, security, TODO, progress.

## License

GPL-2.0-only. See [LICENSE](LICENSE).
