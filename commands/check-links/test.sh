#!/bin/bash
# Self-check of check-links: bash commands/check-links/test.sh (exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/wiki/a" "$T/raw/calls" "$T/process"
touch "$T/raw/calls/x.md" "$T/wiki/b.md" "$T/process/p.md"
cat > "$T/wiki/a/page.md" <<'EOF'
---
name: Teste
source_raw:
  - raw/calls/x.md
  - raw/calls/missing.md
related:
  - ../b.md
  - ../nope.md
superseded_by: ../../process/p.md
---
[ok](../b.md) [ok anchor](../b.md#sec) [ok process](../../process/p.md) [ok dir](../)
[broken](../missing.md) [url](https://x.dev/a.md) [anchor](#top) [mail](mailto:a@b.c)
`[code span](nope.md)` [encoded](../b%20c.md)
```
[fenced](nope.md)
```
EOF
cat > "$T/raw/calls/ignored.md" <<'EOF'
[raw is immutable and not checked](nope.md)
EOF
want="wiki/a/page.md:5: source_raw: raw/calls/missing.md
wiki/a/page.md:8: related: ../nope.md
wiki/a/page.md:12: ../missing.md
wiki/a/page.md:13: ../b%20c.md"
got=$(HOME_ROOT="$T" "$R"); code=$?
fail=""
[ "$got" = "$want" ] && [ $code = 1 ] && echo "ok broken links found, exit 1" || { echo "FAIL broken:"; echo "$got"; fail=1; }
touch "$T/wiki/missing.md" "$T/raw/calls/missing.md" "$T/wiki/nope.md" "$T/wiki/b c.md"
got=$(HOME_ROOT="$T" "$R"); code=$?
[ "$got" = "no broken links" ] && [ $code = 0 ] && echo "ok clean tree, exit 0" || { echo "FAIL clean: $got"; fail=1; }
got=$(HOME_ROOT="$T" "$R" process); [ "$got" = "no broken links" ] && echo "ok given path" || { echo "FAIL path: $got"; fail=1; }
[ -z "$fail" ] && echo "all cases ok" || { echo "FAILED"; exit 1; }
