#!/usr/bin/env bash
# The release gate: every self-check, the manifest, the Nexus skill copies against SkillSafe, and the data scan.
# usage: NEXUS_HOME_SCAN_DENY=/path/outside/the/repo/names.txt maintainers/test.sh   (exits 1 if anything fails)
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
fail=0
step() { local name=$1; shift; if out=$("$@" 2>&1); then echo "ok: $name"; else echo "FAIL: $name"; printf '%s\n' "$out" | sed 's/^/    /' | tail -20; fail=1; fi; }

for t in $(git ls-files --cached --others --exclude-standard | grep -E '(^|/)test[^/]*\.sh$' | grep -v -E '^maintainers/test\.sh$|^skills/(nexus-|agentic-)' | LC_ALL=C sort); do
  step "$t" "$BASH" "$t"
done
# MEETING.md must match its recorded hash, and every blueprint file its hash: manifest.sh --check refuses both.
step "manifest (MEETING.md and blueprint hashes)" maintainers/manifest.sh --check
# A hand edit to a Nexus skill copy shows as "files differ"; a skill SkillSafe did not serve is not verified.
skills_ok() { local o; o=$(bin/home skills check 2>&1) || return 1; echo "$o"; ! echo "$o" | grep -q -E 'files differ|skipped|not found'; }
step "Nexus skills match SkillSafe" skills_ok
step "data scan" maintainers/scan.sh
[ $fail -eq 0 ] && echo "all checks passed" || echo "FAILED"
exit $fail
