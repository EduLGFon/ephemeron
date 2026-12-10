# Linux desktop

Ephemeron includes a Flutter Linux runner at `app/linux`. It was generated
with `flutter create --platforms=linux --project-name ephemeron .`; treat the
runner as generated code and regenerate it with Flutter rather than editing
it by hand.

## Prerequisites

On Debian/Ubuntu:

```
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev \
  liblzma-dev libsecret-1-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev
```

- `clang`, `cmake`, `ninja-build`, `libgtk-3-dev`: required by the GTK runner.
- `libsecret-1-dev`: required. `flutter_secure_storage_linux` links against
  libsecret; without it the Linux build fails at CMake.
- `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`: required build-time
  dependencies of the transitive `flutter_web_auth_2` / `desktop_webview_window`
  plugin, even though desktop Microsoft/Google sign-in uses an external
  browser and a localhost loopback (not an embedded webview). Without them the
  Linux build fails at CMake configure with "webkit2gtk-4.0/4.1 not found".

On Arch/CachyOS install `webkit2gtk-4.1` (and `libsoup3`) instead of the
Debian package names above, plus `libsecret`.

## Run and build

```
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter gen-l10n
cd ..
tools/run.sh linux
tools/build.sh linux
```

`tools/run.sh` and `tools/build.sh` import the OAuth client ids from
`env/linux.json` (and `env/web.json` where needed). Do not call
`flutter run`/`flutter build` directly: Flutter bakes the ids in at compile
time, and a direct build has no client configured.

The debug bundle is written to
`app/build/linux/x64/debug/bundle/ephemeron`; the release bundle to
`app/build/linux/x64/release/bundle/ephemeron`.

If Google sign-in opens with "Error 401: deleted_client", the running build
still contains an old client id. Rebuild with `tools/build.sh linux` (or start
it with `tools/run.sh linux`) after updating `env/linux.json`.

## Microsoft sign-in (Entra registration)

Desktop Microsoft sign-in opens the system browser and captures the
authorization code on a `http://localhost:<ephemeral-port>` loopback. Entra
rejects the request with `invalid_request` on `redirect_uri` unless the app
registration lists `http://localhost` under **Mobile and desktop
applications** redirect URIs (any ephemeral port is accepted; the
`127.0.0.1` host form is not). Add it in Entra admin center → App
registrations → Authentication; no code or rebuild is needed afterwards.

## Headless hosts and CI

The GTK runner needs an X display. For a headless session, start a session
bus (not a system bus) and a virtual display before launching the bundle:

```
Xvfb :99 -screen 0 1280x800x24 &
export DISPLAY=:99
dbus-run-session -- app/build/linux/x64/debug/bundle/ephemeron
```

You can also set `DBUS_SESSION_BUS_ADDRESS` instead of using
`dbus-run-session`. Without a session bus the app uses memory-only token
storage. `dbus-daemon --system` is not sufficient: the probe and the keyring
use the session bus.

A writable documents directory is optional. The database directory resolver
tries XDG documents, then the application support directory, then
`<systemTemp>/ephemeron`, creating the chosen directory before opening the
database. Local backup files live under `<base>/backups` on the same
resolved base, so cloud startup backup (which runs after the local automatic
backup) works on headless hosts too. Battery status is not queried on
Linux, so a missing UPower dbus service cannot raise an exception during
startup.

## Token storage on Linux

At startup the app resolves a secret backend once:

1. Native Linux (no sandbox): a pure D-Bus `NameHasOwner` check for
   `org.freedesktop.secrets` runs before any plugin call. If a Secret
   Service owns the name and a guarded keyring round-trip succeeds, tokens
   persist in that keyring via `flutter_secure_storage`.
2. Snap and Flatpak: libsecret 0.21 selects its Secret Portal file backend
   whenever `SNAP_NAME` is set or `/.flatpak-info` exists. The per-app
   master secret comes from the Secret portal and the encrypted file lives
   in the app's sandbox data directory (Flatpak: under
   `~/.var/app/com.spotnik.ephemeron`; snap: under the snap user data). This
   is not the host keyring. The snap needs no `password-manager-service`
   plug; the Flatpak deliberately omits `--talk-name=org.freedesktop.secrets`.
   In sandboxes the guarded round-trip is used (no `NameHasOwner` check).
3. Otherwise (headless, no bus, locked keyring, or any failure/timeout):
   memory-only tokens.

`flutter_secure_storage_linux` >= 3.0.1 surfaces catchable errors instead of
aborting; the probe falls back to memory on any failure or timeout. The
process is not guaranteed to never abort inside libsecret; the probe only
reduces the risk.

Memory fallback: access/refresh tokens, expiry timestamps and user ids stay
in memory only. Account identifiers (Google/Microsoft account email lists
and the Microsoft active-account marker) are always mirrored to
`SharedPreferences` on Linux in both keyring and memory modes, so a backend
change keeps the account list and the next start can prompt reconnect. Tokens
are never in `SharedPreferences`.

Reconnect: Google desktop accounts with no usable token and no refresh token
are marked for reconnect; a revoked refresh token (`invalid_grant`) clears
that account's Google tokens and marks it; transient or network failures do
not. Microsoft accounts on Linux/Windows with no usable token and no refresh
token are marked and the Microsoft section shows "Reconnect required". The
Google banner is global.

See `PRIVACY.md` for what persists where.

## Snap

`snap/snapcraft.yaml` builds a strictly confined snap (`flutter` plugin).
Build it with `tools/build_snap.sh` so the Google client ids from
`env/linux.json` are compiled in; calling `snapcraft` directly fails because
the defines file is generated by that script. The script also builds from a
temporary clean copy, because a host `app/build/` contains CMake caches that
break the in-container build. Pass snapcraft flags through, for example
`tools/build_snap.sh --use-lxd`; the resulting `.snap` is copied to the repo
root.
The GNOME extension supplies the desktop plugs. `network-bind` is for the
8085-8095 Google loopback. No `password-manager-service` plug is needed:
on snap, libsecret 0.21 uses the Secret Portal file backend, with the
per-app master secret from the portal and an encrypted file under the snap
user data directory (not the host keyring). Icon at `snap/gui/ephemeron.png`.

## Flatpak

`flatpak/com.spotnik.ephemeron.yml` stages the prebuilt release bundle
(built on the host with `tools/build.sh linux`) together with a
launcher, desktop file, metainfo and a 256x256 icon. Runtime
`org.gnome.Platform//50`; bump the runtime when it goes end-of-life. Build
and test locally:

```
tools/build.sh linux
rm -rf flatpak/bundle && cp -r app/build/linux/x64/release/bundle flatpak/bundle
(cd flatpak && flatpak-builder --force-clean build-dir com.spotnik.ephemeron.yml)
(cd flatpak && flatpak-builder --run build-dir com.spotnik.ephemeron.yml ephemeron)
```

`flatpak/bundle/` and `flatpak/build-dir/` are local build artifacts and must
never be committed. On Flatpak, libsecret 0.21 uses the Secret Portal file
backend (per-app master secret, encrypted file under
`~/.var/app/com.spotnik.ephemeron`), not the host keyring; the Flatpak
deliberately omits `--talk-name=org.freedesktop.secrets`.
