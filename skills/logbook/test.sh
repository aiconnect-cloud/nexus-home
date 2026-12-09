#!/bin/bash
# Self-check of the logbook: bash skills/logbook/test.sh (exits 1 if a case fails).
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/skills/logbook"; cp "$(cd "$(dirname "$0")" && pwd)/log.sh" "$T/skills/logbook/"
L="$T/skills/logbook/log.sh"; today=$(date +%F)
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }
check "empty day" "$("$L")" "No entries today."
"$L" "Card 3 created on the Home board" >/dev/null
"$L" "Plan written" >/dev/null
check "header" "$(head -1 "$T/logbook/$today.md")" "# Logbook: $today"
check "entries" "$(grep -c '^- \*\*[0-9][0-9]:[0-9][0-9]\*\* ' "$T/logbook/$today.md")" "2"
check "show a day" "$("$L" -d "$today" | tail -1 | sed 's/^- \*\*[0-9:]*\*\* //')" "Plan written"
printf -- '# Workroom\n\n## Home\n\n- Logbook: off\n' > "$T/WORKROOM.md"
check "off in WORKROOM.md" "$("$L" "Not written")" "The logbook is off in WORKROOM.md; nothing written."
check "nothing added when off" "$(grep -c '^- \*\*' "$T/logbook/$today.md")" "2"
exit $fail
