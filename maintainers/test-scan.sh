#!/bin/bash
# Self-check of maintainers/scan.sh: bash maintainers/test-scan.sh (exits 1 if a case fails). It scans a throwaway repository with planted findings.
R="$(cd "$(dirname "$0")/.." && pwd)"
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/maintainers" "$T/repo/skills/app"
cp "$R/maintainers/scan.sh" "$T/repo/maintainers/"
printf 'Zed Quill\nAcmecorp\n' > "$T/deny.txt"
k=$(printf '%064d' 7 | tr 0 a | sed 's/a$/b/') # 63 a's and a b: a long hex that is not a placeholder
cd "$T/repo" && git init -q
printf '{"files":{"x":"%s"}}\n' "$(printf '%064d' 0 | tr 0 c | sed 's/c$/d/')" > nexus-home.json
cat > clean.md <<EOF
Write to ana@example.com or bob@host.test; the folder is \$T/home/skills or /Users/you.
Hash $(jq -r '.files.x' nexus-home.json) is recorded; placeholder $(printf '%048d' 0 | tr 0 a).
EOF
# Built at run time, so this file does not trip the scan of the real repository.
mail="zed@""acmecorp.io" dir="/Us""ers/zed"
cat > dirty.md <<EOF
Ask zed quill at $mail, in $dir/home.
api_key = "$k"
EOF
printf 'author Acmecorp\n' > skills/app/LICENSE
printf 'skills/app/LICENSE:Acmecorp\n' > maintainers/scan-allow.txt
out=$(NEXUS_HOME_SCAN_DENY="$T/deny.txt" maintainers/scan.sh 2>&1); rc=$?
fail=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
check "exits 1 with findings" '[ $rc -eq 1 ]'
check "finds a denied name, any case" 'echo "$out" | grep -q "^dirty.md:1: name: zed quill"'
check "finds a real e-mail" 'echo "$out" | grep -q "dirty.md:1: email: $mail"'
check "finds a home-folder path" 'echo "$out" | grep -q "dirty.md:1: path: $dir"'
check "finds a key" 'echo "$out" | grep -q "dirty.md:2: key: "'
check "finds a long hex" 'echo "$out" | grep -q "dirty.md:2: hex: $k"'
check "clean file passes (example mail, test path, recorded hash, placeholder id)" '! echo "$out" | grep -q "^clean.md"'
check "allow list accepts a reviewed finding" '! echo "$out" | grep -q "skills/app/LICENSE"'
check "the deny list must live outside" 'cp "$T/deny.txt" deny.txt; ! NEXUS_HOME_SCAN_DENY="$T/repo/deny.txt" maintainers/scan.sh >/dev/null 2>&1; rm deny.txt'
rm dirty.md
check "clean repository exits 0" 'NEXUS_HOME_SCAN_DENY="$T/deny.txt" maintainers/scan.sh'
git add -A && git -c user.name=Test -c user.email=test@example.test commit -q -m "Fix from zed quill" -m "Co-Authored-By: Bot <noreply@anthropic.com>"
out=$(NEXUS_HOME_SCAN_DENY="$T/deny.txt" maintainers/scan.sh 2>&1)
check "finds a denied name in a commit message" 'echo "$out" | grep -q "^commit [0-9a-f]*:1: name: zed quill"'
check "the co-author address in a message is not a finding" '! echo "$out" | grep -q "noreply@anthropic.com"'
exit $fail
