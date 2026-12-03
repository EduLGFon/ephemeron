#!/usr/bin/env bash
# Shared OAuth/client defines for Flutter builds.
#
# Source this file, then call write_flutter_defines <out.json>. Values come
# from env/*.json (gitignored) or from explicit environment variables, which
# take precedence. Flutter only reads these at compile time, so every run and
# build entry point must pass the generated file to --dart-define-from-file.
#
# Never prints client ids or secrets; report_flutter_defines prints key names
# only.

_ephemeron_defines_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

_json_value() {
  local file="$1"
  local query="$2"
  [[ -f "$file" ]] || return 0
  jq -er "$query" "$file" 2>/dev/null || true
}

# write_flutter_defines <output.json>
# Adds BACKEND_BASE_URL when it is exported. Empty values are omitted so an
# unconfigured platform degrades to "sign-in not configured" instead of
# silently using a stale client.
write_flutter_defines() {
  local out="$1"
  local root="${EPHEMERON_ROOT:-$_ephemeron_defines_root}"
  local android web web_secret linux linux_secret backend

  android="${GOOGLE_ANDROID_CLIENT_ID:-$(_json_value "$root/env/android.json" '.installed.client_id')}"
  web="${GOOGLE_WEB_CLIENT_ID:-$(_json_value "$root/env/web.json" '.web.client_id')}"
  web_secret="${GOOGLE_WEB_CLIENT_SECRET:-$(_json_value "$root/env/web.json" '.web.client_secret')}"
  linux="${GOOGLE_LINUX_CLIENT_ID:-$(_json_value "$root/env/linux.json" '.installed.client_id')}"
  linux_secret="${GOOGLE_LINUX_CLIENT_SECRET:-$(_json_value "$root/env/linux.json" '.installed.client_secret')}"
  backend="${BACKEND_BASE_URL:-}"

  mkdir -p "$(dirname "$out")"
  umask 077
  jq -n \
    --arg android "$android" \
    --arg web "$web" \
    --arg web_secret "$web_secret" \
    --arg linux "$linux" \
    --arg linux_secret "$linux_secret" \
    --arg backend "$backend" \
    '{
      GOOGLE_ANDROID_CLIENT_ID: $android,
      GOOGLE_WEB_CLIENT_ID: $web,
      GOOGLE_WEB_CLIENT_SECRET: $web_secret,
      GOOGLE_LINUX_CLIENT_ID: $linux,
      GOOGLE_LINUX_CLIENT_SECRET: $linux_secret,
      BACKEND_BASE_URL: $backend
    } | with_entries(select(.value != ""))' > "$out"
}

# report_flutter_defines <defines.json>
# Prints configured key names (no values) so setup mistakes are visible.
report_flutter_defines() {
  local out="$1"
  local keys
  keys="$(jq -r 'keys[]' "$out" 2>/dev/null | sort | tr '\n' ' ')"
  printf 'OAuth defines: %s\n' "${keys:-none}" >&2
}
