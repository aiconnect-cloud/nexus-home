#!/bin/bash
# Self-check of skills: bash commands/skills/test.sh (exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
skill() { mkdir -p "$1/$2"; printf -- '---\nname: %s\nmetadata:\n  version: "%s"\n---\n%s\n' "$2" "$3" "${4:-body}" > "$1/$2/SKILL.md"; }
pub() { skill "$T/pkg" "$1" "$2" "$3"; mkdir -p "$T/src/$1"; (cd "$T/pkg" && zip -qr - "$1") > "$T/src/$1/download"; }
mkdir -p "$T/home/skills"
skill "$T/home/skills" same 1.0.0;   pub same 1.0.0
skill "$T/home/skills" old 0.8.0;    pub old 0.10.0
skill "$T/home/skills" edited 2.0.0 local; pub edited 2.0.0
skill "$T/home/skills" ahead 1.2.0;  pub ahead 1.1.0
skill "$T/home/skills" missing 1.0.0
pub fresh 3.0.0
mkdir -p "$T/home/skills/local"; echo '# no version' > "$T/home/skills/local/SKILL.md"
ln -s "$T/home/skills/same" "$T/home/skills/linked"
export HOME_ROOT="$T/home" SKILLSAFE_SKILLS_URL="file://$T/src"
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }
check "check" "$("$R")" "ahead: installed 1.2.0 is ahead of the published 1.1.0 (kept)
edited: 2.0.0, files differ from the published 2.0.0 (kept)
missing: not found on SkillSafe, skipped
old: outdated 0.8.0 -> 0.10.0
same: current 1.0.0
run: home skills update"
check "check leaves files" "$(grep version "$T/home/skills/old/SKILL.md")" '  version: "0.8.0"'
check "update one" "$("$R" update old)" "old: updated 0.8.0 -> 0.10.0"
check "update replaced" "$(grep version "$T/home/skills/old/SKILL.md")" '  version: "0.10.0"'
check "install a new one" "$("$R" update fresh)" "fresh: updated none -> 3.0.0"
check "installed" "$(grep version "$T/home/skills/fresh/SKILL.md")" '  version: "3.0.0"'
check "edited kept" "$(tail -1 "$T/home/skills/edited/SKILL.md")" "local"
printf '{"skills": [{"skill": "same", "download": "file://%s/src/same/download"}]}\n' "$T" > "$T/home/nexus-home.json"
check "with nexus-home.json: only its skills, from its links" "$(env -u SKILLSAFE_SKILLS_URL "$R")" "same: current 1.0.0"
rm "$T/home/nexus-home.json"
check "bad subcommand" "$("$R" nope 2>&1; echo "exit $?")" "unknown subcommand: nope (use check or update)
exit 2"
exit $fail
