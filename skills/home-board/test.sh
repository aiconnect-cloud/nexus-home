#!/bin/bash
# Self-check of the restore helper: bash skills/home-board/test.sh (no network; exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/restore.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
OLD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa NEW=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
export HOME_ROOT="$T/home"
D="$HOME_ROOT/backups/boards/home/2026-12-01"
mkdir -p "$D" "$HOME_ROOT/logbook"
cat > "$D/state.json" <<EOF
{"sessionId":"$OLD","cards":[
 {"n":5,"title":"Fifth","tags":["doing"],"removed":false,"description":"Line one\nLine two"},
 {"n":2,"title":"Second","tags":[],"removed":false,"description":""},
 {"n":3,"title":"Done","tags":["done"],"removed":false,"description":"x"},
 {"n":4,"title":"Removed","tags":[],"removed":true,"description":""}]}
EOF
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }

check "plan: open cards in number order" "$("$R" plan "$D")" "Card #2: Second
  send \"add Second\" and read the new number N with state
  send \"comment N Restored from backups/boards/home/2026-12-01, card #2.\"
  add \"2\": N to backups/boards/home/2026-12-01/id-map.json

Card #5: Fifth
  send \"add Fifth\" and read the new number N with state
  send \"describe N\" --markdown --file $D/restore/5.md
  send \"tag N doing\"
  send \"comment N Restored from backups/boards/home/2026-12-01, card #5.\"
  add \"5\": N to backups/boards/home/2026-12-01/id-map.json"
check "plan: description file" "$(cat "$D/restore/5.md")" "Line one
Line two"
cat > "$HOME_ROOT/logbook/pending.md" <<EOF
# Pending

- [ ] [#5](https://board.example/#s=$OLD&card=5) Fifth
- [ ] [#2](https://board.example/#s=$OLD&card=2) Second and [#3](https://board.example/#s=$OLD&card=3) done
- [ ] [#7](https://board.example/#s=cccccccccccccccccccccccccccccccccccccccccccccccc&card=7) Another board
- [ ] Passing item
EOF
check "pending: no map yet" "$("$R" pending "$D" "$NEW" 2>&1; echo "exit $?")" "restore.sh: write $D/id-map.json while you recreate the cards
exit 2"
echo '{"5": 2, "2": 1}' > "$D/id-map.json"
check "pending: lines updated" "$("$R" pending "$D" "$NEW")" "logbook/pending.md: 2 lines updated"
check "pending: links" "$(sed -n '3,6p' "$HOME_ROOT/logbook/pending.md")" "- [ ] [#2](https://board.example/#s=$NEW&card=2) Fifth
- [ ] [#1](https://board.example/#s=$NEW&card=1) Second and [#3](https://board.example/#s=$OLD&card=3) done
- [ ] [#7](https://board.example/#s=cccccccccccccccccccccccccccccccccccccccccccccccc&card=7) Another board
- [ ] Passing item"
check "bad session" "$("$R" pending "$D" nope 2>&1; echo "exit $?")" "usage: restore.sh plan <backup dir> | restore.sh pending <backup dir> <new session>
exit 2"
exit $fail
