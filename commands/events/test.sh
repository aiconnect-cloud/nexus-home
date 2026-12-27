#!/bin/bash
# Self-check of events: bash commands/events/test.sh (a fake home in a temporary folder).
H="$(cd "$(dirname "$0")" && pwd)/run"
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
R="$T/my home"; mkdir -p "$R/bin"; printf '#!/bin/sh\necho "home $*"\n' > "$R/bin/home"; chmod +x "$R/bin/home"
ev() { HOME_ROOT="$R" HOME_DAY_NOW="${NOW:-2026-12-08T09:00}" HOME_EVENT_LIMIT="${LIMIT:-20}" /bin/bash "$H" "$@" 2>&1; }
add() { mkdir -p "$R/events/$1"; printf '#!/bin/sh\n%s\n' "$3" > "$R/events/$1/$2"; chmod +x "$R/events/$1/$2"; }
count() { wc -l < "$T/$1" 2>/dev/null | tr -d ' '; }
fail=0; ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

ok "a home without events/: silence" '[ -z "$(ev; ev run morning-brief)" ] && [ ! -e "$R/tmp" ]'

add morning-brief good "echo x >> '$T/good'"
add morning-brief bad "echo x >> '$T/bad'; echo 'Scan the code'; echo; exit 3"
add morning-brief env "echo \"\$HOME_EVENT_MOMENT \$HOME_EVENT_DATE [\$HOME_EVENT_LAST_OK] \$PWD \$(home ping) [\$(cat)]\" > '$T/env'"
add daily-wrap-up bye "echo \"\$HOME_EVENT_DATE\" >> '$T/bye'"
add call-wrap-up note "echo x >> '$T/note'"
add morning-brief off "echo x >> '$T/off'"; chmod -x "$R/events/morning-brief/off"
add morning-brief dot.sh "echo x >> '$T/off'"; add morning-brief backup.new "echo x >> '$T/off'"; echo text > "$R/events/morning-brief/README.md"
ok "never ran, before the first run" '[[ $(ev) == *"morning-brief/good: never ran"* ]]'
out=$(ev run morning-brief)
ok "a failure is one line, with the last line of the event" '[ "$(grep bad <<< "$out")" = "events: morning-brief/bad FAILED (exit 3): Scan the code" ]'
ok "the first time is told, once per event" '[ "$(grep -c "for the first time" <<< "$out")" = 2 ]'
ok "only the events of the moment run" '[ ! -e "$T/bye" ] && [ ! -e "$T/note" ]'
ok "not executable, or a dot in the name: never runs" '[ ! -e "$T/off" ] && [[ $(ev) != *off* && $(ev) != *dot* && $(ev) != *README* ]]'
ok "the event gets the moment, the date, the home folder, home on PATH and no input" '[ "$(cat "$T/env")" = "morning-brief 2026-12-08 [] $R home ping []" ]'
ok "same day: a second run is silent and runs nothing" '[ -z "$(ev run morning-brief)" ] && [ "$(count good) $(count bad)" = "1 1" ]'
ok "--retry runs only what failed" '[[ $(ev run morning-brief --retry) == *"bad FAILED"* ]] && [ "$(count good) $(count bad)" = "1 2" ]'
ok "status shows the result and the log" '[[ $(ev) == *"bad: FAILED (exit 3): Scan the code, 2026-12-08 09:00 (log: tmp/events/morning-brief/bad.log)"*"good: ok, 2026-12-08 09:00"* ]]'
NOW=2026-12-09T08:10 ev run morning-brief > "$T/day2"
ok "next day: all run again, and success is silent" '[ "$(count good) $(count bad)" = "2 3" ] && [ "$(wc -l < "$T/day2" | tr -d " ")" = 1 ]'
ok "the event knows when it last worked" '[[ $(cat "$T/env") == *"[2026-12-08T09:00]"* ]]'
ev run call-wrap-up > /dev/null; ev run call-wrap-up > /dev/null
ok "a call wrap-up runs every time" '[ "$(count note)" = 2 ]'
ev run daily-wrap-up --date 2026-12-07 > /dev/null; ev run daily-wrap-up --date 2026-12-07 > /dev/null; ev run daily-wrap-up > /dev/null
ok "a late close runs once with the date of its day, and today still runs" '[ "$(tr "\n" " " < "$T/bye")" = "2026-12-07 2026-12-08 " ]'

rm -rf "$R/events" "$R/tmp"; add morning-brief one "sleep 3"; add morning-brief two "sleep 3"
s=$SECONDS; ev run morning-brief > /dev/null; ok "the events of a moment run together" '[ $((SECONDS - s)) -lt 5 ]'
rm -rf "$R/events" "$R/tmp"; add morning-brief quick "echo x > '$T/quick'"
add morning-brief stuck "echo started; (sleep 4; echo x > '$T/child') & trap '' TERM; while :; do sleep 1; done"
s=$SECONDS; out=$(LIMIT=2 ev run morning-brief); e=$((SECONDS - s))
ok "the limit stops the event, and the others finish" '[ $e -lt 7 ] && [[ $out == *"stuck FAILED (stopped after 2 s): started"* ]] && [ -e "$T/quick" ]'
sleep 3; ok "the limit also stops what the event started" '[ ! -e "$T/child" ]'
ok "a bad moment, date or option is refused" '! ev run noon > /dev/null && ! ev run morning-brief --date today > /dev/null && ! ev run morning-brief --now > /dev/null'
exit $fail
