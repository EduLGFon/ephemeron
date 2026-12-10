#!/usr/bin/env bash
# Run Flutter with OAuth client ids imported from env/*.json.
# Usage: tools/run.sh [platform] [flutter args...]
#   platform: android | ios | linux | macos | web | windows (optional; auto-detected)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=tools/env_defines.sh
source "$ROOT/tools/env_defines.sh"

cd "$ROOT/app"

PLATFORM=""
if [[ $# -gt 0 ]]; then
  case "$1" in
    android|ios|linux|macos|web|windows) PLATFORM="$1"; shift ;;
  esac
fi

if [[ -z "$PLATFORM" ]]; then
  args=("$@")
  i=0
  while (( i < ${#args[@]} )); do
    a="${args[$i]}"
    if [[ "$a" == "-d" || "$a" == "--device-id" ]]; then
      dev="${args[$((i+1))]:-}"
      case "$dev" in
        chrome|web-server|web) PLATFORM=web ;;
        linux) PLATFORM=linux ;;
        windows) PLATFORM=windows ;;
        android) PLATFORM=android ;;
        macos) PLATFORM=macos ;;
        ios) PLATFORM=ios ;;
      esac
    fi
    i=$((i+1))
  done
fi

if [[ -z "$PLATFORM" ]]; then
  case "$(uname -s)" in
    Linux) PLATFORM=linux ;;
    Darwin) PLATFORM=macos ;;
    MINGW*|MSYS*|CYGWIN*) PLATFORM=windows ;;
    *) PLATFORM=linux ;;
  esac
fi

mkdir -p "$ROOT/log" /tmp/opencode

# Flutter keeps the incremental compiler output in $TMPDIR for the whole
# session. /tmp is tmpfs and may be cleaned or pressured mid-session, which
# breaks hot reload with a missing app.dill. Default to persistent disk
# storage; callers may override TMPDIR explicitly.
if [[ -z "${TMPDIR:-}" ]]; then
  export TMPDIR="$HOME/.cache/ephemeron-tmp"
fi
mkdir -p "$TMPDIR"

DEFINES_FILE="$(mktemp /tmp/opencode/dart_defines.XXXXXX.json)"
trap 'rm -f "$DEFINES_FILE"' EXIT
write_flutter_defines "$DEFINES_FILE"
report_flutter_defines "$DEFINES_FILE"

LOG_FILE="$ROOT/log/$PLATFORM"

flutter run \
  --dart-define-from-file="$DEFINES_FILE" \
  "$@" 2>&1 | tee "$LOG_FILE"
