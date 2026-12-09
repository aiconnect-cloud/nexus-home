#!/bin/bash
# Self-check of board-backup: bash commands/board-backup/test.sh (a fake nexus-board skill, no network; exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
S1=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa S2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
mkdir -p "$T/fake/scripts"
# The fake skill answers state for S1 and S2 (with a key field and a k= link to clean) and fails for any other session.
cat > "$T/fake/scripts/nexus-board.sh" <<EOF
case "\$2" in
  $S1|$S2) sed "s/SID/\$2/" <<'JSON'
{"sessionId":"SID","lastSync":"2026-12-01T10:00:00Z","meta":{"name":"Home Ana"},"sessionKey":"secret",
 "cards":[
  {"n":2,"title":"Second","author":"claude-ana","tags":["doing"],"removed":false,"description":"Line one\nLine two","comments":[{"agent":"claude-ana","text":"See https://grill.example/s/x#k=abc123&v=1"}]},
  {"n":1,"title":"First","author":"ana","tags":[],"removed":false,"description":"","comments":[]},
  {"n":3,"title":"Done one","author":"ana","tags":["done"],"removed":false,"description":"","comments":[]},
  {"n":4,"title":"Removed","author":"ana","tags":[],"removed":true,"description":"","comments":[]}]}
JSON
  ;;
  *) echo '{"error":"not_joined"}'; exit 1 ;;
esac
EOF
export HOME_ROOT="$T/home" NEXUS_BOARD_SKILL="$T/fake"
mkdir -p "$HOME_ROOT"; day=$(date +%F)
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }

check "no agent" "$("$R" 2>&1; echo "exit $?")" "usage: home board-backup --agent ID [--session SESSION [--name NAME]] [--app URL]
exit 2"
check "no boards.json" "$("$R" --agent claude-ana 2>&1; echo "exit $?")" "board-backup: no boards.json; pass --session
exit 2"
printf '{"home":{"name":"Home Ana","board":"%s","type":0,"home":true},"side":{"name":"Side","board":"%s","type":0}}\n' "$S1" "$S2" > "$HOME_ROOT/boards.json"
check "every board of boards.json" "$("$R" --agent claude-ana)" "home: backups/boards/home/$day (3 cards, 2 open)
side: backups/boards/side/$day (3 cards, 2 open)"
D="$HOME_ROOT/backups/boards/home/$day"
check "no key field" "$(jq 'has("sessionKey")' "$D/state.json")" "false"
check "k= redacted" "$(grep -c 'k=abc123' "$D/state.json" "$D/cards.md" | cut -d: -f2 | paste -sd, -)" "0,0"
check "cards.md in number order, without removed cards" "$(grep '^## ' "$D/cards.md")" "## #1 First
## #2 Second
## #3 Done one"
check "cards.md tag and description" "$(sed -n '/^## #2/,/^## #3/p' "$D/cards.md" | sed -n '3p;5,6p')" "Tag: doing. Author: claude-ana.
Line one
Line two"
check "--session with --name" "$("$R" --agent claude-ana --session "$S2" --name extra)" "extra: backups/boards/extra/$day (3 cards, 2 open)"
check "--session without --name" "$("$R" --agent claude-ana --session "$S1" | cut -d: -f1)" "aaaaaaaa"
out=$("$R" --agent claude-ana --session cccccccccccccccccccccccccccccccccccccccccccccccc 2>&1); rc=$?
check "a board that fails" "$out / $rc / $(ls "$HOME_ROOT/backups/boards" | grep -c cccc)" "cccccccc: could not read the board; join it first with the nexus-board skill as claude-ana / 1 / 0"
check "a name that leaves the folder" "$("$R" --agent claude-ana --session "$S1" --name ../x 2>&1; echo "exit $?")" "../x: not a valid board name for a folder
exit 1"
printf '{"home":{"name":"Home Ana","board":"%s","type":0,"home":true}}\n' "$S2" > "$HOME_ROOT/boards.json"
check "another board on the same day goes beside it" "$("$R" --agent claude-ana)" "home: backups/boards/home/$day-bbbbbbbb (3 cards, 2 open)"
check "the earlier backup stays" "$(jq -r .sessionId "$D/state.json")" "$S1"
check "the same board on the same day replaces its own" "$("$R" --agent claude-ana)" "home: backups/boards/home/$day-bbbbbbbb (3 cards, 2 open)"
exit $fail
