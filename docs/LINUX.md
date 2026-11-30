# Linux desktop

Ephemeron includes a Flutter Linux runner at `app/linux`. It was generated
with `flutter create --platforms=linux --project-name ephemeron .`; treat the
runner as generated code and regenerate it with Flutter rather than editing
it by hand.

## Prerequisites

On Debian/Ubuntu:

```
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev \
  liblzma-dev libsecret-1-dev
```

- `clang`, `cmake`, `ninja-build`, `libgtk-3-dev`: required by the GTK runner.
- `libsecret-1-dev`: optional; lets `flutter_secure_storage` use the Secret
  Service when one is running. Without it, or on a headless host with no
  Secret Service, token storage is memory-only and sign-in features are
  disabled. Tokens are never written to a plaintext file.

## Run and build

```
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter gen-l10n
flutter run -d linux
flutter build linux --debug
flutter build linux --release
```

The debug bundle is written to
`app/build/linux/x64/debug/bundle/ephemeron`.

## Headless hosts and CI

The GTK runner needs an X display. Start a virtual display and a system bus
before launching the bundle:

```
dbus-daemon --system --fork
Xvfb :99 -screen 0 1280x800x24 &
export DISPLAY=:99
mkdir -p "$HOME/Documents"
app/build/linux/x64/debug/bundle/ephemeron
```

A writable documents directory is optional. The database directory resolver
tries XDG documents, then the application support directory, then
`<systemTemp>/ephemeron`, creating the chosen directory before opening the
database. Battery status is not queried on Linux, so a missing UPower dbus
service cannot raise an exception during startup.
