#!/bin/bash
# Self-check of day: bash commands/day/test.sh (a fake home in a temporary folder; nothing reaches a real board).
H="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/root/logbook" "$T/root/wiki/calls" "$T/skill/scripts"
printf -- '- Person: Ana\n' > "$T/root/WORKROOM.md"
printf '{"home":{"home":true,"board":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}\n' > "$T/root/boards.json"
printf '#!/bin/bash\n[ "$1 $4 $6" = "state https://board.nexusagents.co claude-ana" ] && cat "%s/state.json"\n' "$T" > "$T/skill/scripts/nexus-board.sh"
printf '{"cards":[{"n":1,"title":"In progress","tags":["doing"],"votes":{},"due":null,"comments":[{"text":"Paused: stopped here"}]},{"n":2,"title":"With a due date","tags":[],"votes":{},"due":"2026-12-01","comments":[]},{"n":3,"title":"Nothing","tags":[],"votes":{},"due":null,"comments":[]}]}\n' > "$T/state.json"
printf '# Pending\n\nText.\n\n- [ ] Open item\n- [x] Done item\n' > "$T/root/logbook/pending.md"
printf -- '- **10:00** Did something yesterday\n' > "$T/root/logbook/2026-12-07.md"
day() { HOME_ROOT="$T/root" XDG_STATE_HOME="$T/state" NEXUS_BOARD_SKILL="$T/skill" HOME_DAY_NOW="$1" /bin/bash "$H/commands/day/run" "${@:2}"; }
fail=0; ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

ok "before 08:00 the hook is quiet" '[ -z "$(echo "{\"session_id\":\"a\"}" | day 2026-12-08T07:59 check)" ]'
out=$(echo '{"session_id":"a"}' | day 2026-12-08T08:00 check)
ok "after 08:00 the hook speaks, with the missing wrap-up" '[[ $out == *"Morning Brief pending for 2026-12-08"*"2026-12-07"* ]]'
ok "once a day: the same session" '[ -z "$(echo "{\"session_id\":\"a\"}" | day 2026-12-08T09:00 check)" ]'
ok "once a day: another session" '[ -z "$(echo "{\"session_id\":\"b\"}" | day 2026-12-08T09:00 check)" ]'
ok "the mod of the session that got the day opens the brief, once" '[ -n "$(echo "{\"session_id\":\"mod-a\"}" | day 2026-12-08T09:00 check)" ] && [ -z "$(echo "{\"session_id\":\"mod-a\"}" | day 2026-12-08T09:00 check)" ]'
ok "the mod of another session does not" '[ -z "$(echo "{\"session_id\":\"mod-b\"}" | day 2026-12-08T09:00 check)" ]'
ok "next day, a mod first opens it and the hook stays quiet" '[ -n "$(echo "{\"session_id\":\"mod-z\"}" | day 2026-12-09T09:00 check)" ] && [ -z "$(echo "{\"session_id\":\"z\"}" | day 2026-12-09T09:00 check)" ]'
out=$(day 2026-12-08T09:00 open --agent claude-ana)
ok "open shows the open pending items only" '[[ $out == *"Open item"* && $out != *"Done item"* ]]'
ok "open shows doing with its state and an overdue card, not a bare one" '[[ $out == *"#1 In progress"*"Paused: stopped here"* && $out == *"#2 With a due date · due 2026-12-01 (overdue)"* && $out != *"Nothing"* ]]'
ok "open warns of the missing wrap-up" '[[ $out == *"MISSING for 2026-12-07"* ]]'
ok "without --agent, open says how to read the board" '[[ $(day 2026-12-08T09:00 open) == *"pass --agent"* ]]'
echo "Wrap of yesterday" > "$T/w.md"; day 2026-12-08T09:01 close --date 2026-12-07 --save "$T/w.md" >/dev/null
ok "with yesterday closed, nothing is missing" '[[ $(day 2026-12-08T09:02 status) != *missing* ]]'
echo "Top 3 v1" > "$T/b.md"; day 2026-12-08T09:05 open --save "$T/b.md" >/dev/null
echo "Top 3 v2" > "$T/b.md"; day 2026-12-08T09:10 open --save "$T/b.md" >/dev/null
f="$T/root/logbook/day/2026-12-08.md"
ok "a second save replaces the section" '[ "$(grep -c "^## Morning Brief" "$f")" = 1 ] && grep -q "Top 3 v2" "$f" && ! grep -q "Top 3 v1" "$f"'
ok "with the brief saved, the hook is quiet" '[ -z "$(echo "{\"session_id\":\"c\"}" | day 2026-12-08T11:00 check)" ]'
ok "status shows the day" '[[ $(day 2026-12-08T11:00 status) == *"Morning Brief done, Daily Wrap-up pending"* ]]'
ok "before 18:00 no close question" '[ -z "$(echo "{\"session_id\":\"c\"}" | day 2026-12-08T17:59 check)" ]'
ok "after 18:00 the close question, once" '[[ $(echo "{\"session_id\":\"c\"}" | day 2026-12-08T18:05 check) == "Daily Wrap-up: it is past 18:00"* ]] && [ -z "$(echo "{\"session_id\":\"d\"}" | day 2026-12-08T19:00 check)" ]'
ok "the mod never asks the close question" '[ -z "$(echo "{\"session_id\":\"mod-q\"}" | day 2026-12-10T18:30 check | grep "Daily Wrap-up:")" ]'
printf -- '- Person: Ana\n- Day start: 06:00\n\n## Home\n\n- Day start: 09:00\n- Day close: 20:00\n' > "$T/root/WORKROOM.md"
ok "Day start from ## Home: quiet at 08:59, speaks at 09:00" '[ -z "$(echo "{\"session_id\":\"w\"}" | day 2026-12-11T08:59 check)" ] && [ -n "$(echo "{\"session_id\":\"w\"}" | day 2026-12-11T09:00 check)" ]'
ok "Day close from ## Home: quiet at 19:00, asks at 20:00" '[ -z "$(echo "{\"session_id\":\"w\"}" | day 2026-12-11T19:00 check)" ] && [[ $(echo "{\"session_id\":\"w\"}" | day 2026-12-11T20:00 check) == "Daily Wrap-up: it is past 20:00"* ]]'
ok "another home on the same computer has its own day" '[ -n "$(echo "{\"session_id\":\"o\"}" | HOME_ROOT="$T/other" XDG_STATE_HOME="$T/state" HOME_DAY_NOW=2026-12-11T10:00 /bin/bash "$H/commands/day/run" check)" ]'
E="$T/empty"; mkdir -p "$E"
empty() { HOME_ROOT="$E" XDG_STATE_HOME="$T/state-e" HOME_DAY_NOW=2026-12-08T09:00 /bin/bash "$H/commands/day/run" "$@" 2>&1; }
ok "empty home: status answers" '[[ $(empty status) == *"Morning Brief pending"* ]]'
ok "empty home: the hook speaks, with no missing wrap-up" '[[ $(echo "{}" | empty check) == "Morning Brief pending for 2026-12-08: "* ]]'
for m in morning-brief daily-wrap-up; do mkdir -p "$T/root/events/$m"; printf '#!/bin/sh\necho "$HOME_EVENT_DATE" >> "%s/%s"\necho "Do this"; exit 1\n' "$T" "$m" > "$T/root/events/$m/x"; chmod +x "$T/root/events/$m/x"; done
echo "Text" > "$T/ev.md"
out=$(day 2026-12-10T09:00 open --save "$T/ev.md"; echo "rc $?")
ok "saving the brief runs its events, and a failed one does not fail the save" '[[ $out == *"saved in logbook/day/2026-12-10.md"*"events: morning-brief/x FAILED (exit 1): Do this"*"rc 0" ]] && [ ! -e "$T/daily-wrap-up" ]'
ok "saving the brief again runs nothing" '[[ $(day 2026-12-10T09:05 open --save "$T/ev.md") != *events* ]] && [ "$(cat "$T/morning-brief")" = 2026-12-10 ]'
day 2026-12-10T09:10 close --date 2026-12-09 --save "$T/ev.md" >/dev/null
ok "saving a late wrap-up runs its events with the date of that day" '[ "$(cat "$T/daily-wrap-up")" = 2026-12-09 ]'
ok "empty home: open has every section and says there is no board" '[[ $(empty open --agent x) == *"## Pending items"*"no Home board"*"## Logbook"* ]]'
ok "empty home: close answers" '[[ $(empty close) == *"Daily Wrap-up material for 2026-12-08"* ]]'
echo "First brief" > "$T/e.md"
ok "empty home: save creates logbook/day" 'empty open --save "$T/e.md" >/dev/null && grep -q "First brief" "$E/logbook/day/2026-12-08.md"'
exit $fail
