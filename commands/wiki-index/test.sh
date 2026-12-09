#!/bin/bash
# Self-check of wiki-index: bash commands/wiki-index/test.sh (exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/wiki/people" "$T/wiki/calls"
printf -- '---\nname: "Ana Lima"\ndescription: Product lead at Acme.\n---\n# Ana\n' > "$T/wiki/people/ana-lima.md"
printf -- '---\nname: Carla Reis\n---\n# Carla\n' > "$T/wiki/people/carla-reis.md"
printf -- '---\nname: Kickoff with Acme\ndescription: The first call.\n---\n' > "$T/wiki/calls/2026-01-15-kickoff-1a2b3c4d.md"
printf -- '---\nname: About\ndescription: What this wiki is.\n---\n' > "$T/wiki/about.md"
printf '# A page without front matter\n' > "$T/wiki/calls/notes.md"
out=$(HOME_ROOT="$T" "$R")
want='# Index

The entry point of the wiki: one line per page, grouped by folder. `bin/home wiki-index` rebuilds it from the `name` and `description` of each page.

## Wiki

- [About](wiki/about.md): What this wiki is.

## Calls

- [Kickoff with Acme](wiki/calls/2026-01-15-kickoff-1a2b3c4d.md): The first call.

## People

- [Ana Lima](wiki/people/ana-lima.md): Product lead at Acme.
- [Carla Reis](wiki/people/carla-reis.md)

## Pages without name in the front matter

- wiki/calls/notes.md'
fail=0
[ "$(cat "$T/INDEX.md")" = "$want" ] && echo "ok: index" || { echo "FAIL: index"; cat "$T/INDEX.md"; fail=1; }
[ "$out" = "INDEX.md: 4 pages" ] && echo "ok: count" || { echo "FAIL: count: $out"; fail=1; }
exit $fail
