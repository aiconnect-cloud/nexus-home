#!/usr/bin/env bash
# Logbook of the home: one short entry per valuable action, one file per day.
#   log.sh "short line"     adds an entry now
#   log.sh                  shows today
#   log.sh -d YYYY-MM-DD    shows another day
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)" dir="$root/logbook"
if [ "${1:-}" = "-d" ]; then cat "$dir/${2:?date YYYY-MM-DD}.md"; exit; fi
file="$dir/$(date +%F).md"
if [ $# -eq 0 ]; then cat "$file" 2>/dev/null || echo "No entries today."; exit; fi
# On by default; the person turns it off with "- Logbook: off" under "## Home" in WORKROOM.md.
if grep -qiE '^- *logbook: *off' "$root/WORKROOM.md" 2>/dev/null; then echo "The logbook is off in WORKROOM.md; nothing written."; exit 0; fi
mkdir -p "$dir"
[ -f "$file" ] || printf '# Logbook: %s\n\n' "$(date +%F)" > "$file"
printf -- '- **%s** %s\n' "$(date +%H:%M)" "$*" >> "$file"
tail -n 1 "$file"
