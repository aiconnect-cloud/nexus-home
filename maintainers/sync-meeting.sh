#!/usr/bin/env bash
# Copies MEETING.md from a Nexus Meeting clone at a tag or ref, byte for byte, and records its origin in nexus-home.json.
# usage: maintainers/sync-meeting.sh <nexus-meeting clone> [ref]   (ref defaults to the clone's latest tag)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
clone="${1:?usage: maintainers/sync-meeting.sh <nexus-meeting clone> [ref]}"
ref="${2:-$(git -C "$clone" describe --tags --abbrev=0)}"
path=app/starter/template/MEETING.md
commit=$(git -C "$clone" rev-parse "$ref^{commit}")
git -C "$clone" show "$commit:$path" > "$root/MEETING.md"
if command -v sha256sum >/dev/null; then sha=$(sha256sum "$root/MEETING.md" | cut -d' ' -f1); else sha=$(shasum -a 256 "$root/MEETING.md" | cut -d' ' -f1); fi
jq --arg ref "$ref" --arg commit "$commit" --arg path "$path" --arg sha "$sha" \
  '.meeting = {ref: $ref, commit: $commit, path: $path, sha256: $sha}' "$root/nexus-home.json" > "$root/nexus-home.json.tmp"
mv "$root/nexus-home.json.tmp" "$root/nexus-home.json"
echo "MEETING.md <- $ref ($commit), sha256 $sha"
