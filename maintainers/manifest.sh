#!/usr/bin/env bash
# Records in nexus-home.json the sha256 of every blueprint file and the version of each Nexus skill copy in skills/.
# usage: maintainers/manifest.sh [--check]   (--check changes nothing and exits 1 if the manifest is out of date)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
m="$root/nexus-home.json"
check=
case "${1:-}" in "") ;; --check) check=1 ;; *) echo "usage: maintainers/manifest.sh [--check]" >&2; exit 2 ;; esac
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
ver() { sed -n 's/^ *version: *["'\'']\{0,1\}\([^"'\'']*\)["'\'']\{0,1\} *$/\1/p' "$1" 2>/dev/null | head -1 || true; }
fail() { echo "manifest: $1" >&2; exit 1; }

# MEETING.md is a copy that maintainers/sync-meeting.sh records; an edit here breaks the copy.
[ "$(sha "$root/MEETING.md")" = "$(jq -r '.meeting.sha256' "$m")" ] || fail "MEETING.md does not match the hash that maintainers/sync-meeting.sh recorded; never edit it here"
jq -e '.skills | all(.download | test("^https://"))' "$m" >/dev/null || fail "every skill in nexus-home.json needs an https download link"

# Not blueprint files: the manifest itself, the seeds, the blueprint-only files and the Nexus skills (bin/home skills update owns those).
skip=$(jq -r '"nexus-home.json", .seeds[], .blueprintOnly[], (.skills[].skill | "skills/" + . + "/")' "$m")
skipped() {
  local q
  while IFS= read -r q; do
    case $q in */) [[ $1 == "$q"* ]] && return 0 ;; *) [ "$1" = "$q" ] && return 0 ;; esac
  done <<< "$skip"
  return 1
}

files=$(git -C "$root" ls-files --cached --others --exclude-standard | LC_ALL=C sort -u | while IFS= read -r p; do
  [ -f "$root/$p" ] && [ ! -L "$root/$p" ] || continue # links (.claude/skills) and files deleted but still in the index
  skipped "$p" || printf '%s\t%s\n' "$p" "$(sha "$root/$p")"
done | jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add // {}')

versions=$(jq -r '.skills[].skill' "$m" | while IFS= read -r s; do
  v=$(ver "$root/skills/$s/SKILL.md"); [ -n "$v" ] || fail "skills/$s/SKILL.md is missing or has no version; run bin/home skills update $s"
  printf '%s\t%s\n' "$s" "$v"
done | jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add // {}')

jq --indent 2 --argjson files "$files" --argjson v "$versions" '.skills |= map(.version = $v[.skill]) | .files = $files' "$m" > "$m.tmp"
if cmp -s "$m" "$m.tmp"; then rm -f "$m.tmp"; echo "nexus-home.json is up to date ($(jq '.files | length' "$m") blueprint files)"; exit 0; fi
if [ -n "$check" ]; then rm -f "$m.tmp"; fail "nexus-home.json is out of date; run maintainers/manifest.sh"; fi
mv "$m.tmp" "$m"
echo "nexus-home.json updated ($(jq '.files | length' "$m") blueprint files)"
