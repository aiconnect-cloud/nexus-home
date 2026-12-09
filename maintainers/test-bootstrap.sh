#!/bin/bash
# Self-check of the BOOTSTRAP.md removal line (step 12): bash maintainers/test-bootstrap.sh (exits 1 if a case fails).
# It runs the exact line from BOOTSTRAP.md in a copy of the blueprint.
R="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
line=$(grep -m1 "jq -r '.blueprintOnly\[\]' nexus-home.json" "$R/BOOTSTRAP.md" | sed 's/^ *//')
fail=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
check "the line is in BOOTSTRAP.md" '[ -n "$line" ]'

mkdir "$T/home"; (cd "$R" && tar --exclude=.git -cf - .) | (cd "$T/home" && tar -xf -)
(cd "$T/home" && eval "$line")
for p in $(jq -r '.blueprintOnly[]' "$R/nexus-home.json"); do
  check "removes $p" "[ ! -e \"$T/home/$p\" ]"
done
check "keeps the rules, commands and skills" '[ -f "$T/home/HOME.md" ] && [ -x "$T/home/bin/home" ] && [ -d "$T/home/skills/nexus-board" ] && [ -L "$T/home/.claude/skills" ]'

# Only relative paths inside the home: an absolute path or one with .. is ignored.
mkdir -p "$T/out" "$T/h2/keep"; touch "$T/out/x"
printf '{"blueprintOnly": ["/%s", "../out", "keep/../../out", "keep/"]}\n' "${T#/}/out" > "$T/h2/nexus-home.json"
(cd "$T/h2" && eval "$line")
check "ignores absolute and .. paths" '[ -f "$T/out/x" ]'
check "removes a relative folder" '[ ! -e "$T/h2/keep" ]'
exit $fail
