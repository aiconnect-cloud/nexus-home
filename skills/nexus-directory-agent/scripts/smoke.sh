#!/usr/bin/env bash
# Hermetic installed-package checks: no network, repository imports or Bun.
set -euo pipefail
skill_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
name=$(basename "$skill_dir")
entry="$skill_dir/scripts/$name.sh"
temporary_root=${TMPDIR:-/tmp}
root=$(mktemp -d "${temporary_root%/}/directory-skill-smoke.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
umask 077
export XDG_CONFIG_HOME="$root/config" XDG_STATE_HOME="$root/state"
export DIRECTORY_URL=HTTPS://DIRECTORY.EXAMPLE.TEST DIRECTORY_CONFIG="$root/config.json" DIRECTORY_TOKEN_FILE="$root/token"
export SMOKE_REQUEST_COUNT="$root/requests"
unset DIRECTORY_TOKEN HARNESS_DRY_RUN HARNESS_CORRELATION_ID HARNESS_OBSERVABILITY_URL HARNESS_URL HARNESS_TOKEN_FILE
mkdir -p "$root/bin"
printf '%s\n' 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' > "$root/token"
printf '{}\n' > "$root/config.json"
printf '0\n' > "$root/requests"
cat > "$root/bin/curl" <<'CURL'
#!/usr/bin/env bash
set -euo pipefail
output=''
while [[ $# -gt 0 ]]; do
  case "$1" in --output) output=$2; shift 2;; *) shift;; esac
done
[[ -n "$output" ]] || exit 1
printf '{"items":[],"next_cursor":null}\n' > "$output"
count=$(cat "$SMOKE_REQUEST_COUNT")
printf '%s\n' "$((count+1))" > "$SMOKE_REQUEST_COUNT"
printf '200'
CURL
chmod 755 "$root/bin/curl"
export PATH="$root/bin:$PATH"
query=sent; forbidden=inbox
if [[ "$name" == nexus-directory-agent ]]; then query=inbox; forbidden=invite; fi
"$BASH" "$entry" "$query" --all > "$root/result.json"
jq -e '.items==[] and .next_cursor==null' "$root/result.json" >/dev/null
printf 'PASS: isolated consultation\n'
state_dir="$XDG_STATE_HOME/harness/$name"
jq -s -e '(map(.correlation_id)|unique|length)==1 and any(.[];.type=="checkpoint.pass")' "$state_dir/events.jsonl" >/dev/null
"$BASH" "$entry" status | jq -e '.state.checkpoints|length==1' >/dev/null
printf 'PASS: correlated evidence and disk scoreboard\n'
checksum=(sha256sum)
command -v sha256sum >/dev/null || checksum=(shasum -a 256)
before=$("${checksum[@]}" "$state_dir/state.json" "$state_dir/events.jsonl" "$root/requests")
HARNESS_DRY_RUN=1 "$BASH" "$entry" "$query" | jq -e '.dryRun==true and .arguments==[] and .directory_url=="https://directory.example.test"' >/dev/null
after=$("${checksum[@]}" "$state_dir/state.json" "$state_dir/events.jsonl" "$root/requests")
[[ "$before" == "$after" ]]
printf 'PASS: dry-run purity\n'
if "$BASH" "$entry" "$forbidden" > "$root/denial.json"; then exit 1; fi
jq -e '.error=="capability_denied"' "$root/denial.json" >/dev/null
[[ "$(cat "$root/requests")" == 1 ]]
printf 'PASS: capability denial before HTTP\n'
jq -s -e 'length==7 and all(.[];.check|type=="string")' "$skill_dir/evals/golden-cases.jsonl" >/dev/null
printf 'PASS: 4   FAIL: 0\n'
