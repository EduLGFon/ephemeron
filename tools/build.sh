#!/usr/bin/env bash
# Build Flutter with OAuth client ids imported from env/*.json.
#
# Usage: tools/build.sh <web|linux|apk|appbundle|windows|macos|ios> [flutter build args...]
#
# Examples:
#   tools/build.sh web --base-href /
#   tools/build.sh linux
#   tools/build.sh appbundle
#
# Client ids can also come from GOOGLE_* environment variables, which is how
# GitHub Actions supplies the web client without committing env/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=tools/env_defines.sh
source "$ROOT/tools/env_defines.sh"

TARGET="${1:-}"
if [[ -z "$TARGET" ]]; then
  echo "usage: tools/build.sh <web|linux|apk|appbundle|windows|macos|ios> [args...]" >&2
  exit 2
fi
shift

case "$TARGET" in
  web) ARGS=(build web --release) ;;
  linux) ARGS=(build linux --release) ;;
  apk) ARGS=(build apk --release) ;;
  appbundle) ARGS=(build appbundle --release) ;;
  windows) ARGS=(build windows --release) ;;
  macos) ARGS=(build macos --release) ;;
  ios) ARGS=(build ios --release) ;;
  *)
    echo "unsupported target: $TARGET" >&2
    exit 2
    ;;
esac

cd "$ROOT/app"
DEFINES_FILE="$(mktemp /tmp/opencode/dart_defines.XXXXXX.json)"
trap 'rm -f "$DEFINES_FILE"' EXIT
write_flutter_defines "$DEFINES_FILE"
report_flutter_defines "$DEFINES_FILE"

flutter "${ARGS[@]}" --dart-define-from-file="$DEFINES_FILE" "$@"
