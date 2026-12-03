#!/usr/bin/env bash
# Build the snap with OAuth client ids imported from env/*.json.
#
# The snapcraft flutter plugin has no build-args option, so snapcraft.yaml
# overrides its build step and reads app/oauth_defines.json. This script writes
# that file (gitignored), runs snapcraft, and removes it afterwards.
#
# snapcraft copies the whole app source. A host app/build/ contains CMakeCache
# files with host paths and breaks the in-container build, so the script builds
# from a temporary clean copy instead of the live tree.
#
# Usage: tools/build_snap.sh [snapcraft args...]
#   tools/build_snap.sh --use-lxd
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=tools/env_defines.sh
source "$ROOT/tools/env_defines.sh"

PROJECT_DIR="$(mktemp -d /tmp/opencode/ephemeron-snap.XXXXXX)"
trap 'rm -rf "$PROJECT_DIR"' EXIT

mkdir -p "$PROJECT_DIR"
tar -C "$ROOT" \
  --exclude='app/build' \
  --exclude='app/.dart_tool' \
  --exclude='app/.packages' \
  --exclude='app/.flutter-plugins-dependencies' \
  --exclude='app/linux/flutter/ephemeral' \
  -cf - app snap | tar -x -C "$PROJECT_DIR"

DEFINES_FILE="$PROJECT_DIR/app/oauth_defines.json"
write_flutter_defines "$DEFINES_FILE"
report_flutter_defines "$DEFINES_FILE"

cd "$PROJECT_DIR"
snapcraft "$@"

shopt -s nullglob
snaps=("$PROJECT_DIR"/*.snap)
if (( ${#snaps[@]} == 0 )); then
  echo "error: snapcraft produced no .snap file" >&2
  exit 1
fi
cp -f "${snaps[@]}" "$ROOT/"
echo "snap copied to $ROOT/${snaps[0]##*/}" >&2
