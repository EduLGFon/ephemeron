#!/usr/bin/env bash
# Build the snap with OAuth client ids imported from env/*.json.
#
# The snapcraft flutter plugin has no build-args option, so snapcraft.yaml
# overrides its build step and reads app/oauth_defines.json. This script writes
# that file (gitignored), runs snapcraft, and removes it afterwards.
#
# Usage: tools/build_snap.sh [snapcraft args...]
#   tools/build_snap.sh --use-lxd
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=tools/env_defines.sh
source "$ROOT/tools/env_defines.sh"

DEFINES_FILE="$ROOT/app/oauth_defines.json"
trap 'rm -f "$DEFINES_FILE"' EXIT
write_flutter_defines "$DEFINES_FILE"
report_flutter_defines "$DEFINES_FILE"

cd "$ROOT"
snapcraft "$@"
