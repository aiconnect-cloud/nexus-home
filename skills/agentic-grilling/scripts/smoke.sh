#!/usr/bin/env bash
set -euo pipefail
export PATH="/opt/homebrew/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT
export XDG_CONFIG_HOME="$TEST_ROOT/config"
export XDG_STATE_HOME="$TEST_ROOT/state"
node --input-type=module - "$SCRIPT_DIR/protocol.mjs" <<'JS'
import { pathToFileURL } from 'node:url';
const { validateView, humanKey } = await import(pathToFileURL(process.argv[2]));
validateView({type:'round',title:'Smoke',questions:[{id:'q1',title:'Scope',text:'Choose',options:[{id:'a',label:'Small'}],recommendation:{optionId:'a',reason:'Focused'}}]});
if ((await humanKey('a'.repeat(32))).length !== 64) throw new Error('Invalid human proof');
console.log('PASS: protocol and deterministic human proof');
JS
OUTPUT="$(HARNESS_DRY_RUN=1 node "$SCRIPT_DIR/cli.mjs" start <<'JSON'
{"type":"round","title":"Smoke","questions":[{"id":"q1","title":"Scope","text":"Choose","options":[{"id":"a","label":"Small"}],"recommendation":{"optionId":"a","reason":"Focused"}}]}
JSON
)"
printf '%s' "$OUTPUT" | jq -e '.ok == true and .dryRun == true' >/dev/null
[[ ! -e "$XDG_STATE_HOME" && ! -e "$XDG_CONFIG_HOME" ]]
printf '%s\n' 'PASS: standalone CLI dry-run performs no writes' 'PASS: 2 FAIL: 0'
