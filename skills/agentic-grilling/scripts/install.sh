#!/usr/bin/env bash
set -euo pipefail
# Installation is explicit and never replaces an existing skill.
if [[ $# -ne 1 ]]; then
  printf '%s\n' 'Usage: install.sh <skill-directory> (for example .agents/skills)' >&2
  exit 2
fi
SKILL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="$1/agentic-grilling"
if [[ -e "$DESTINATION" || -L "$DESTINATION" ]]; then
  printf '%s\n' 'Destination already exists; no files changed.' >&2
  exit 1
fi
mkdir -p "$1"
RELATIVE_ROOT="$(node -e 'const p=require("node:path"); process.stdout.write(p.relative(p.resolve(process.argv[1]),process.argv[2]));' "$1" "$SKILL_ROOT")"
ln -s "$RELATIVE_ROOT" "$DESTINATION"
printf 'Installed: %s\n' "$DESTINATION"
