#!/usr/bin/env bash
# Fast Android dev loop: reuse one debug APK so `flutter run` skips Gradle.
#
# `flutter run` builds through Gradle on every launch. On a low-core machine
# that is most of the startup time. Dart and asset changes do not need a new
# APK: the tool regenerates the kernel and asset bundle and pushes them over
# devfs. The APK is rebuilt only when native inputs change (Android sources,
# Gradle files, dependencies). See docs/BUILD_PERFORMANCE.md.
#
# Usage:
#   tools/run_android.sh                     # arm64, device chosen by flutter
#   tools/run_android.sh -d RQCXA02094D      # extra args pass to flutter run
#   tools/run_android.sh --rebuild           # force a new debug APK
#
# Set ABI=arm or ABI=x64 for other targets (default arm64).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=tools/env_defines.sh
source "$ROOT/tools/env_defines.sh"
cd "$ROOT/app"

ABI="${ABI:-arm64}"
APK="build/app/outputs/flutter-apk/app-debug.apk"
ABI_STAMP="build/app/outputs/flutter-apk/.run_android_abi"
DEFINES_STAMP="build/app/outputs/flutter-apk/.run_android_defines"

# Dart defines are compiled into the debug APK, so a changed env/ must force a
# rebuild even when only the OAuth client ids changed.
DEFINES_FILE="$(mktemp /tmp/opencode/dart_defines.XXXXXX.json)"
trap 'rm -f "$DEFINES_FILE"' EXIT
write_flutter_defines "$DEFINES_FILE"
report_flutter_defines "$DEFINES_FILE"
DEFINES_HASH="$(sha256sum "$DEFINES_FILE" | cut -d' ' -f1)"

args=()
REBUILD=0
for arg in "$@"; do
  if [[ "$arg" == "--rebuild" ]]; then
    REBUILD=1
  else
    args+=("$arg")
  fi
done

for arg in ${args[@]+"${args[@]}"}; do
  case "$arg" in
    --profile|--release)
      echo "run_android.sh runs a debug APK; use 'flutter run' for $arg." >&2
      exit 1
      ;;
  esac
done

# Native inputs: a change here can alter the APK, so rebuild it. Dart, assets
# and fonts are synced by devfs and do not appear in this list.
inputs=(
  pubspec.yaml pubspec.lock
  android/build.gradle.kts android/settings.gradle.kts
  android/gradle.properties android/app/build.gradle.kts
  android/app/src
)

need_build=$REBUILD
if [[ ! -f "$APK" ]] || [[ ! -f "$ABI_STAMP" ]] || [[ "$(cat "$ABI_STAMP")" != "$ABI" ]]; then
  need_build=1
elif [[ ! -f "$DEFINES_STAMP" ]] || [[ "$(cat "$DEFINES_STAMP")" != "$DEFINES_HASH" ]]; then
  need_build=1
elif find "${inputs[@]}" -newer "$APK" -print -quit 2>/dev/null | grep -q .; then
  need_build=1
fi

if (( need_build )); then
  echo "Building debug APK for android-$ABI..." >&2
  flutter build apk --debug --target-platform "android-$ABI" \
    --dart-define-from-file="$DEFINES_FILE" >&2
  echo "$ABI" >"$ABI_STAMP"
  echo "$DEFINES_HASH" >"$DEFINES_STAMP"
fi

flutter run "--use-application-binary=$APK" \
  --dart-define-from-file="$DEFINES_FILE" ${args[@]+"${args[@]}"}
