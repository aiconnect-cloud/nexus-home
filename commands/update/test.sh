#!/bin/bash
# Self-check of update: bash commands/update/test.sh (exits 1 if a case fails). Two blueprint versions are built with
# maintainers/manifest.sh in temporary folders, and the update reads the second one from a file:// tarball, with no network.
R="$(cd "$(dirname "$0")/../.." && pwd)"
[ -f "$R/maintainers/manifest.sh" ] || { echo "skipped: builds blueprints with maintainers/manifest.sh, which only the blueprint repository has"; exit 0; }
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
fail=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }
manifest() { (cd "$1" && git init -q . && /bin/bash maintainers/manifest.sh >/dev/null) || { echo "FAIL: manifest.sh in $1"; exit 1; }; }

# Version 1 of a small blueprint.
v=$T/v1
put "$v/MEETING.md" meeting; put "$v/HOME.md" "home v1"; put "$v/CLAUDE.md" "claude v1"; put "$v/gone.md" gone; put "$v/gone-edited.md" gone
put "$v/commands/foo/run" "#!/bin/sh"; chmod +x "$v/commands/foo/run"
put "$v/AGENTS.md" "agents v1"; put "$v/INDEX.md" "index v1"; put "$v/wiki/a.md" "page v1"; put "$v/BOOTSTRAP.md" "bootstrap v1"
put "$v/skills/nexus-x/SKILL.md" $'---\nname: nexus-x\nmetadata:\n  version: "1.0.0"\n---'
mkdir -p "$v/.claude" "$v/maintainers"; ln -s ../skills "$v/.claude/skills"; cp "$R/maintainers/manifest.sh" "$v/maintainers/"
jq -n --arg m "$(sha "$v/MEETING.md")" '{schema: 1, name: "nexus-home", version: "0.1.0", repository: "https://github.com/example/nexus-home",
  meeting: {sha256: $m}, skills: [{skill: "nexus-x", version: "", download: "https://skills.example.test/nexus-x/download"}], files: {},
  seeds: ["AGENTS.md", "INDEX.md", "logbook/", "wiki/", "raw/", "backups/"], blueprintOnly: ["BOOTSTRAP.md", "maintainers/"]}' > "$v/nexus-home.json"
manifest "$v"
check "manifest: blueprint files only, with their hashes" '[ "$(jq -c ".files | keys" "$v/nexus-home.json")" = "[\"CLAUDE.md\",\"HOME.md\",\"MEETING.md\",\"commands/foo/run\",\"gone-edited.md\",\"gone.md\"]" ] && [ "$(jq -r ".files[\"HOME.md\"]" "$v/nexus-home.json")" = "$(sha "$v/HOME.md")" ]'
check "manifest: the skill version comes from its copy" '[ "$(jq -r ".skills[0].version" "$v/nexus-home.json")" = 1.0.0 ]'
cp "$v/nexus-home.json" "$T/m1"; (cd "$v" && /bin/bash maintainers/manifest.sh >/dev/null)
check "manifest: a second run changes nothing" 'cmp -s "$T/m1" "$v/nexus-home.json" && (cd "$v" && /bin/bash maintainers/manifest.sh --check >/dev/null)'
put "$v/MEETING.md" edited; check "manifest: refuses an edited MEETING.md" '! (cd "$v" && /bin/bash maintainers/manifest.sh >/dev/null 2>&1)'; put "$v/MEETING.md" meeting

# The person's home: version 1 after the bootstrap, with the person's own files and edits.
h=$T/home; mkdir "$h"; (cd "$v" && tar --exclude .git -cf - .) | (cd "$h" && tar -xf -); rm -rf "$h/BOOTSTRAP.md" "$h/maintainers"
put "$h/WORKROOM.md" workroom; put "$h/boards.json" '{}'; put "$h/agents/claude-ana.md" agent; put "$h/commands/mine/run" mine; put "$h/events/morning-brief/x" "my event"
put "$h/HOME.md" "home v1, with a rule of mine"; put "$h/gone-edited.md" "mine now"

# Version 2: changes to blueprint files, seeds and blueprint-only files, a new command, two files dropped, a newer skill.
w=$T/nexus-home-2; mkdir "$w"; (cd "$v" && tar --exclude .git -cf - .) | (cd "$w" && tar -xf -)
for f in HOME.md CLAUDE.md commands/foo/run AGENTS.md INDEX.md wiki/a.md BOOTSTRAP.md; do put "$w/$f" "$f v2"; done
put "$w/events/morning-brief/x" "event v2"; put "$w/events/morning-brief/new" "event v2" # a version that lists events, by mistake or not
put "$w/commands/bar/run" "#!/bin/sh"; chmod +x "$w/commands/bar/run"; rm "$w/gone.md" "$w/gone-edited.md"
sed -i.bak 's/1.0.0/1.1.0/' "$w/skills/nexus-x/SKILL.md" && rm "$w/skills/nexus-x/SKILL.md.bak"
jq '.version = "0.2.0"' "$w/nexus-home.json" > "$w/m" && mv "$w/m" "$w/nexus-home.json"; manifest "$w"
tar --exclude .git -czf "$T/v2.tgz" -C "$T" nexus-home-2
export HOME_ROOT="$h" NEXUS_HOME_TARBALL="file://$T/v2.tgz"
U="$R/commands/update/run"

out=$("$U" --dry-run 2>&1)
check "dry run lists the plan" 'echo "$out" | grep -q "would have replaced CLAUDE.md" && echo "$out" | grep -q "(dry run: nothing changed)"'
check "dry run changes nothing" '[ "$(cat "$h/CLAUDE.md")" = "claude v1" ] && [ ! -e "$h/HOME.md.new" ] && [ ! -e "$h/commands/bar/run" ] && [ -f "$h/gone.md" ] && [ "$(jq -r .version "$h/nexus-home.json")" = 0.1.0 ]'

out=$("$U" 2>&1); rc=$?
check "update exits 0" '[ $rc -eq 0 ]'
check "replaces an untouched blueprint file" '[ "$(cat "$h/CLAUDE.md")" = "CLAUDE.md v2" ] && [ "$(cat "$h/commands/foo/run")" = "commands/foo/run v2" ] && [ -x "$h/commands/foo/run" ]'
check "adds a new blueprint file, executable" '[ -x "$h/commands/bar/run" ]'
check "keeps an edited file and saves the new one as .new" '[ "$(cat "$h/HOME.md")" = "home v1, with a rule of mine" ] && [ "$(cat "$h/HOME.md.new")" = "HOME.md v2" ] && echo "$out" | grep -q "kept HOME.md (edited here); the new version is HOME.md.new"'
check "removes a dropped untouched file, keeps a dropped edited one" '[ ! -e "$h/gone.md" ] && [ "$(cat "$h/gone-edited.md")" = "mine now" ]'
check "never touches seeds or the person's files" '[ "$(cat "$h/AGENTS.md")" = "agents v1" ] && [ "$(cat "$h/INDEX.md")" = "index v1" ] && [ "$(cat "$h/wiki/a.md")" = "page v1" ] && [ "$(cat "$h/WORKROOM.md")" = workroom ] && [ -f "$h/boards.json" ] && [ -f "$h/agents/claude-ana.md" ] && [ -f "$h/commands/mine/run" ]'
check "never adds or replaces a day event" '[ "$(jq -r ".files | has(\"events/morning-brief/new\")" "$w/nexus-home.json")" = true ] && [ "$(cat "$h/events/morning-brief/x")" = "my event" ] && [ ! -e "$h/events/morning-brief/new" ] && [ ! -e "$h/events/morning-brief/x.new" ]'
check "does not bring back blueprint-only files" '[ ! -e "$h/BOOTSTRAP.md" ] && [ ! -e "$h/maintainers" ]'
check "leaves the Nexus skills to bin/home skills update" 'grep -q "1.0.0" "$h/skills/nexus-x/SKILL.md" && echo "$out" | grep -q "nexus-x 1.0.0 -> 1.1.0; run: bin/home skills update"'
check "records the new manifest and says which version became which" '[ "$(jq -r .version "$h/nexus-home.json")" = 0.2.0 ] && echo "$out" | grep -q "nexus-home 0.1.0 -> 0.2.0"'

out=$("$U" 2>&1)
check "a second run changes nothing" 'echo "$out" | grep -q "already up to date" && ! echo "$out" | grep -qE "replaced|added|removed|kept"'

# A download that does not match its own manifest, or that names a path outside the home, changes nothing.
x=$T/nexus-home-3; rm -rf "$x"; cp -R "$w" "$x"; put "$x/CLAUDE.md" "tampered"; jq '.version = "0.3.0"' "$x/nexus-home.json" > "$x/m" && mv "$x/m" "$x/nexus-home.json"
tar --exclude .git -czf "$T/v3.tgz" -C "$T" nexus-home-3
out=$(NEXUS_HOME_TARBALL="file://$T/v3.tgz" "$U" 2>&1); rc=$?
check "refuses a download that does not match its manifest" '[ $rc -eq 1 ] && echo "$out" | grep -q "nothing was changed" && [ "$(cat "$h/CLAUDE.md")" = "CLAUDE.md v2" ] && [ "$(jq -r .version "$h/nexus-home.json")" = 0.2.0 ]'
put "$x/CLAUDE.md" "CLAUDE.md v2"; jq --arg h "$(sha "$x/CLAUDE.md")" '.files["../escape.md"] = $h' "$x/nexus-home.json" > "$x/m" && mv "$x/m" "$x/nexus-home.json"
tar --exclude .git -czf "$T/v3.tgz" -C "$T" nexus-home-3
out=$(NEXUS_HOME_TARBALL="file://$T/v3.tgz" "$U" 2>&1); rc=$?
check "refuses a path outside the home" '[ $rc -eq 1 ] && echo "$out" | grep -q "unsafe entry" && [ ! -e "$T/escape.md" ]'
exit $fail
