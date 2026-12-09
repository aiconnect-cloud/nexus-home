#!/usr/bin/env bash
# Restore helper of the home-board skill. It never writes to a board.
#   restore.sh plan <backup dir>                 lists the steps to recreate the open cards and writes each description in <backup dir>/restore/<n>.md
#   restore.sh pending <backup dir> <session>    rewrites the card links of logbook/pending.md with <backup dir>/id-map.json ({"old": new, ...})
set -euo pipefail
usage="usage: restore.sh plan <backup dir> | restore.sh pending <backup dir> <new session>"
cmd=${1:-} dir=${2:-}; dir=${dir%/}
[ -f "$dir/state.json" ] || { echo "$usage" >&2; exit 2; }
src="backups/${dir#*backups/}"
case $cmd in
  plan)
    mkdir -p "$dir/restore"
    for n in $(jq -r '[.cards[] | select(.removed != true and (.tags | index("done") | not))] | sort_by(.n)[] | .n' "$dir/state.json"); do
      jq -j --argjson n "$n" '.cards[] | select(.n == $n) | .description // ""' "$dir/state.json" > "$dir/restore/$n.md"
      jq -r --argjson n "$n" --arg src "$src" --arg file "$dir/restore/$n.md" '.cards[] | select(.n == $n) |
        "Card #\(.n): \(.title)\n  send \"add \(.title)\" and read the new number N with state\n"
        + (if (.description // "") != "" then "  send \"describe N\" --markdown --file \($file)\n" else "" end)
        + (.tags | map("  send \"tag N \(.)\"\n") | join(""))
        + "  send \"comment N Restored from \($src), card #\(.n).\"\n  add \"\(.n)\": N to \($src)/id-map.json\n"' "$dir/state.json"
    done
    ;;
  pending)
    new=${3:-}
    [[ $new =~ ^[0-9a-f]{32,64}$ ]] || { echo "$usage" >&2; exit 2; }
    [ -f "$dir/id-map.json" ] || { echo "restore.sh: write $dir/id-map.json while you recreate the cards" >&2; exit 2; }
    root=${HOME_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}
    file="$root/logbook/pending.md"
    old=$(jq -r .sessionId "$dir/state.json")
    # [#12](<app>/#s=<old>&card=12) becomes [#N](<app>/#s=<new>&card=N); a card missing from the map keeps its old link.
    jq -Rr --slurpfile m "$dir/id-map.json" --arg old "$old" --arg new "$new" '
      gsub("\\[#(?<n>[0-9]+)\\]\\((?<u>[^)#]*#s=)" + $old + "&card=(?<c>[0-9]+)\\)";
        if $m[0][.c] then "[#\($m[0][.c])](\(.u)\($new)&card=\($m[0][.c]))" else "[#\(.n)](\(.u)\($old)&card=\(.c))" end)' "$file" > "$file.tmp"
    changed=$(diff "$file" "$file.tmp" | grep -c '^>' || true)
    mv "$file.tmp" "$file"
    echo "logbook/pending.md: $changed lines updated"
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
