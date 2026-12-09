#!/bin/bash
# Self-check of doctor: bash commands/doctor/test.sh (exits 1 if a case fails). Tool lines depend on the machine and are not checked.
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
echo '{"skills": [{"skill": "nexus-x", "version": "1.0.0"}]}' > "$T/nexus-home.json"
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }
run() { HOME_ROOT="$T" "$R" | grep -v -E '^(ok|miss|warn) +(bash|curl|jq|node|unzip|python3|git)( |:|$)'; }

check "empty home" "$(run)" "miss  .claude/skills: should be a link to ../skills; agents that read it will not see the skills
miss  .agents/skills: should be a link to ../skills; agents that read it will not see the skills
miss  skill nexus-x: run bin/home skills update nexus-x
miss  skill home-board: part of the blueprint; run bin/home update
miss  skill wiki-search: part of the blueprint; run bin/home update
miss  skill wrap-up: part of the blueprint; run bin/home update
miss  skill logbook: part of the blueprint; run bin/home update
miss  skill home-cli: part of the blueprint; run bin/home update
warn  WORKROOM.md: not written yet; ask your agent to read BOOTSTRAP.md
warn  boards.json: no Home board with a session yet; the bootstrap creates it
warn  board backup: none yet; run bin/home board-backup --agent <your id>"
HOME_ROOT="$T" "$R" >/dev/null; check "missing exits 1" "$?" "1"

mkdir -p "$T/skills/nexus-x" "$T/skills/home-board" "$T/skills/wiki-search" "$T/skills/wrap-up" "$T/skills/logbook" "$T/skills/home-cli" "$T/.claude" "$T/.agents" "$T/backups/boards/home/2026-01-01" "$T/backups/boards/home/2026-01-08"
touch "$T/skills/nexus-x/SKILL.md" "$T/skills/home-board/SKILL.md" "$T/skills/wiki-search/SKILL.md" "$T/skills/wrap-up/SKILL.md" "$T/skills/logbook/SKILL.md" "$T/skills/home-cli/SKILL.md"
ln -s ../skills "$T/.claude/skills"; ln -s ../skills "$T/.agents/skills"
printf '# Workroom\n\n## Home\n\n- Directory: https://directory.example.test\n' > "$T/WORKROOM.md"
echo '{"home": {"name": "Home Ana", "home": true, "type": 0, "board": "s1"}}' > "$T/boards.json"
check "ready home" "$(run)" "ok    .claude/skills
ok    .agents/skills
ok    skill nexus-x
ok    skill home-board
ok    skill wiki-search
ok    skill wrap-up
ok    skill logbook
ok    skill home-cli
ok    WORKROOM.md
ok    boards.json, with the Home board
ok    Directory in WORKROOM.md (each agent checks its account with the nexus-directory-agent skill)
ok    board backup 2026-01-08"

touch "$T/BOOTSTRAP.md"; echo '{"home": {"name": "Home Ana", "home": true, "type": 0}}' > "$T/boards.json"
check "setup not finished" "$(run | grep -E 'BOOTSTRAP|boards.json')" "warn  BOOTSTRAP.md: the setup is not finished; ask your agent to read it
warn  boards.json: no Home board with a session yet; the bootstrap creates it"
rm "$T/BOOTSTRAP.md"

touch "$T/HOME.md.new"
check "new version left by update" "$(run | grep -F '.new')" "warn  HOME.md.new: a new version from bin/home update of a file you edited; compare the two and keep what you want"
rm "$T/HOME.md.new"

touch -t 202001010000 "$T/backups/boards/home/2026-01-08"
check "old backup" "$(run | tail -1)" "warn  board backup: the last one (2026-01-08) is older than 7 days; run bin/home board-backup --agent <your id>"
# Node is optional for the home, but its version matters for these four app skills.
mkdir -p "$T/bin"
for version in v18.20.0 v22.1.0 broken; do
  printf '#!/bin/sh\necho %s\n' "$version" > "$T/bin/node"; chmod +x "$T/bin/node"
  line=$(PATH="$T/bin:$PATH" HOME_ROOT="$T" "$R" | grep -E '^(ok|warn) +node')
  case $version in v22*) expected=ok ;; *) expected=warn ;; esac
  check "node $version" "${line%% *}" "$expected"
  check "node explains all four skills" "$(echo "$line" | grep -c 'nexus-bridge, nexus-docs, nexus-canvas and agentic-grilling')" "1"
done
exit $fail
