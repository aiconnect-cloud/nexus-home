#!/bin/bash
# Self-check of what wrap-up and wiki-search rely on, in a copy of the blueprint: bash skills/wrap-up/test.sh (exits 1 if a case fails).
# A meeting page and a session page written in the wrap-up format enter INDEX.md and pass check-links; a plain-text search finds them with their date.
# The agent's own judgment (what to record, the person's confirmation) is not tested here.
B="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -R "$B/bin" "$B/commands" "$B/TEMPLATE.md" "$T/"
# Fixtures are independent of the person's existing wiki, sources and pending items.
mkdir -p "$T/wiki/people" "$T/wiki/calls" "$T/wiki/sessions" "$T/raw/sessions" "$T/logbook"
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }

# The front-matter keys of the page in SKILL.md are the ones this check writes.
keys=$(awk '/^```markdown/ { on = 1; next } on && /^---$/ { n++; if (n == 2) exit; next } on && n == 1 && /^[a-z_]+:/ { sub(/:.*/, ""); print }' "$B/skills/wrap-up/SKILL.md" | paste -sd' ' -)
check "page keys in SKILL.md" "$keys" "name description status updated owner manual source_raw related tags date meeting_folder"

mkdir -p "$T/raw/calls/2026-01-15-1a2b3c4d"
printf '# Pilot kickoff\n\n- Decision: the pilot starts on 2026-02-01 (#12).\n' > "$T/raw/calls/2026-01-15-1a2b3c4d/claude-ana.md"
printf '# Pricing review\n\n- Action: Ana sends the new price list.\n' > "$T/raw/sessions/2026-01-20-pricing-review.md"
printf -- '---\nname: Ana Lima\ndescription: The person of this home.\nstatus: stable\nupdated: 2026-01-10\nowner: ana-lima\nmanual: true\nsource_raw: []\nrelated: []\n---\n\n# Ana Lima\n' > "$T/wiki/people/ana-lima.md"
cat > "$T/wiki/calls/2026-01-15-pilot-kickoff-1a2b3c4d.md" <<'EOF'
---
name: Pilot kickoff with Acme
description: The pilot with Acme starts on 2026-02-01.
status: stable
updated: 2026-01-15
owner: ana-lima
manual: false
source_raw:
  - raw/calls/2026-01-15-1a2b3c4d/claude-ana.md
related:
  - ../people/ana-lima.md
tags: [call]
date: 2026-01-15
meeting_folder: "2026-01-15 Pilot kickoff 1a2b3c4d"
---

# Pilot kickoff with Acme

> The pilot starts on 2026-02-01.

## Decisions
- The pilot starts on 2026-02-01 (#12).

## Related
- [Ana Lima](../people/ana-lima.md): the person of this home
EOF
cat > "$T/wiki/sessions/2026-01-20-pricing-review.md" <<'EOF'
---
name: Pricing review
description: Ana sends the new price list.
status: stable
updated: 2026-01-20
owner: ana-lima
manual: false
source_raw:
  - raw/sessions/2026-01-20-pricing-review.md
related:
  - ../calls/2026-01-15-pilot-kickoff-1a2b3c4d.md
tags: [session]
date: 2026-01-20
---

# Pricing review

## Action items
- [ ] Ana sends the new price list.
EOF

# Criterion 17: INDEX.md is right after wiki-index, and check-links passes.
check "wiki-index" "$("$T/bin/home" wiki-index)" "INDEX.md: 3 pages"
check "call in INDEX.md" "$(grep -c '^- \[Pilot kickoff with Acme\](wiki/calls/2026-01-15-pilot-kickoff-1a2b3c4d.md): ' "$T/INDEX.md")" "1"
check "session in INDEX.md" "$(grep -c '^- \[Pricing review\](wiki/sessions/2026-01-20-pricing-review.md): ' "$T/INDEX.md")" "1"
check "check-links" "$("$T/bin/home" check-links; echo "exit $?")" "no broken links
exit 0"
rm "$T/raw/calls/2026-01-15-1a2b3c4d/claude-ana.md"
"$T/bin/home" check-links >/dev/null; check "check-links sees a missing source" "$?" "1"

# Criterion 18: the plain-text search of wiki-search finds the page and its date, with grep only (no rg, no index service).
page=$(cd "$T" && grep -ril "pilot" wiki/calls/)
check "search finds the page" "$page" "wiki/calls/2026-01-15-pilot-kickoff-1a2b3c4d.md"
check "the page carries its date" "$(sed -n 's/^date: *//p' "$T/$page")" "2026-01-15"
exit $fail
