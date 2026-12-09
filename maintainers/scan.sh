#!/usr/bin/env bash
# The data gate before a release: looks for keys and tokens, e-mails, home-folder paths, long hex ids and denied names in every file of the repository and in the commit messages since the last tag.
# usage: NEXUS_HOME_SCAN_DENY=/path/outside/the/repo/names.txt maintainers/scan.sh [path...]
# The deny list (one name or term per line) never enters this repository. maintainers/scan-allow.txt lists reviewed findings, one "path:match" per line.
# Prints one line per finding (path:line: kind: match) and exits 1 if there is any.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
export LC_ALL=en_US.UTF-8
deny=${NEXUS_HOME_SCAN_DENY:-}
[ -n "$deny" ] && [ -f "$deny" ] || { echo "scan: set NEXUS_HOME_SCAN_DENY to a file of names to deny, kept outside the repository" >&2; exit 2; }
case "$(cd "$(dirname "$deny")" && pwd)/" in "$root"/*) echo "scan: the deny list must live outside the repository" >&2; exit 2 ;; esac
allow="$root/maintainers/scan-allow.txt"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

if [ $# -gt 0 ]; then printf '%s\n' "$@"; else git ls-files --cached --others --exclude-standard; fi |
  while IFS= read -r p; do [ -f "$p" ] && [ ! -L "$p" ] && printf '%s\n' "$p"; done > "$tmp/files"
grep -v -x 'maintainers/scan-allow.txt' "$tmp/files" > "$tmp/scan" || true

# Commit messages go public with the history, so they pass the same patterns; a finding reads "commit <sha>:<line>".
if [ $# -eq 0 ] && git rev-parse -q --verify HEAD >/dev/null; then
  mkdir "$tmp/commit"
  range=HEAD; tag=$(git describe --tags --abbrev=0 2>/dev/null) && range="$tag..HEAD"
  git log --format=%H "$range" | while read -r h; do git log -1 --format=%B "$h" > "$tmp/commit/$h"; printf '%s\n' "$tmp/commit/$h"; done >> "$tmp/scan"
fi

# Values nexus-home.json records on purpose (file hashes, the Meeting commit and hash) are not ids.
jq -r '[.. | strings | select(test("^[0-9a-f]{32,}$"))] | .[]' nexus-home.json > "$tmp/hashes" 2>/dev/null || : > "$tmp/hashes"

find_() { # kind, grep options...
  local kind=$1; shift
  xargs grep -I -n -o -H "$@" < "$tmp/scan" 2>/dev/null |
    awk -v k="$kind" '{ i=index($0,":"); r=substr($0,i+1); j=index(r,":"); print substr($0,1,i-1) "\t" substr(r,1,j-1) "\t" k "\t" substr(r,j+1) }' || true
}
{
  find_ key -E -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' -e '(sk|rk)-[A-Za-z0-9_-]{20,}' -e 'gh[pousr]_[A-Za-z0-9]{30,}' \
    -e 'xox[abprs]-[A-Za-z0-9-]{10,}' -e 'AKIA[0-9A-Z]{16}' -e 'AIza[0-9A-Za-z_-]{35}'
  find_ key -i -E -e '(api[_-]?key|secret|token|password|passwd)["'"'"' ]*[:=] *["'"'"']?[A-Za-z0-9_/+-]{16,}'
  find_ email -E -e '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
  # A path starts the word: "$T/home/skills" in a test is not a home folder.
  find_ path -E -e '(^|[^A-Za-z0-9_}.-])/(Users|home)/[A-Za-z][A-Za-z0-9._-]*'
  find_ hex -i -E -e '[0-9a-f]{32,}'
  find_ name -i -w -F -f "$deny"
} | awk -F'\t' -v hashes="$tmp/hashes" -v allow="$allow" -v cdir="$tmp/commit/" '
  BEGIN { while ((getline h < hashes) > 0) ok[h]=1; while ((getline a < allow) > 0) if (a !~ /^#/ && a != "") al[a]=1 }
  index($1, cdir) == 1 { $1 = "commit " substr($1, length(cdir) + 1) }
  $3 == "email" && $4 ~ /@example\.(com|org|net)$|\.(test|example|invalid|localhost)$/ { next }
  $3 == "email" && ($4 == "git@github.com" || $4 == "noreply@anthropic.com") { next }
  $3 == "path" { sub(/^[^\/]/, "", $4); sub(/\.+$/, "", $4) }
  $3 == "path" && $4 ~ /^\/(Users|home)\/(you|your-name|name|user)$/ { next }
  $3 == "hex" && (tolower($4) in ok) { next }
  # Placeholder ids in tests repeat one character (aaaa...).
  $3 == "hex" { s=tolower($4); c=substr(s,1,1); gsub(c,"",s); if (s == "") next }
  ($1 ":" $4) in al { next }
  { print $1 ":" $2 ": " $3 ": " $4; n++ }
  END { exit n > 0 }'
