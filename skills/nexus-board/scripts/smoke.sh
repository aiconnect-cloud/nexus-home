#!/usr/bin/env bash
# Portable package self-check: Bash/curl/jq only, no service or repository needed.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
temp=$(mktemp -d)
trap 'rm -rf -- "$temp"' EXIT
export HOME=$temp/home XDG_CONFIG_HOME=$temp/config XDG_STATE_HOME=$temp/state XDG_CACHE_HOME=$temp/cache
script=$root/scripts/nexus-board.sh
"$BASH" "$script" help | jq -e '.version=="0.10.0" and (.options|has("--dry-run"))' >/dev/null
"$BASH" "$script" status | jq -e '.ok and .state==null' >/dev/null
"$BASH" "$script" join https://board.example/join/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --agent smoke --dry-run | jq -e '.dryRun and (.wouldRequest|not)' >/dev/null
"$BASH" "$script" send aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 'add Preview' --agent smoke --authorized --dry-run | jq -e '.dryRun and (.wouldWrite|not)' >/dev/null
if "$BASH" "$script" send aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 'invalid command' --agent smoke --authorized --dry-run >/dev/null 2>&1; then
  echo 'FAIL invalid preview accepted' >&2; exit 1
fi
[[ ! -e $temp/state && ! -e $temp/config && ! -e $temp/cache ]]
printf '%s\n' 'PASS packaged help, status, pure dry-run and invalid command rejection'
