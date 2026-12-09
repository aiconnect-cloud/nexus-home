# Governance and recovery — 0.8.0

The adapter in `scripts/governance.sh` uses the bundled `harness-runtime`
primitives. Its [provenance](../scripts/vendor/governed-harness/provenance.json)
records the source revision, source digest and local adaptations. The
runtime is MIT-licensed; preserve the [license](governed-harness-license.md).
The Board client remains MIT-0. No separate harness installation is required.

## Local proof

Each valid invocation, except `help`, `status` and dry-run, mints one opaque
correlation ID. It records `operation.started`, a `request.started` before each
Messaging request, and `operation.finished`. Preflight syntax errors exit
without starting an operation. Transport receipts, replay results and verified
app replies remain separate facts in the board archive; audit entries do not
replace them. Discovery and update checks are covered by the invocation, not
individual request records.

The harness directory is `${XDG_STATE_HOME:-$HOME/.local/state}/harness/nexus-board/`.
Relative XDG paths fall back to HOME. `events.jsonl` is append-only; evidence
files record command name, exit code, outcome and request count. Successful
commands alone get `checkpoint.pass` referencing their evidence file. Refusals
and uncertain sends never become successful checkpoints. `state.json` retains
checkpoints and the last operation, including failed or uncertain outcomes.
`nexus-board.sh status` reads this scoreboard without contacting any server.
It does not synchronize a board or establish that an old checkpoint is current.

Directories are 700 and files are 600. A short shared `lock` serializes harness
writes, separate from each agent's board lock. It is released before emitting
telemetry; an uncertain send never holds it between invocations. Lock contention
is bounded to 100 attempts. A recorded PID is checked with `kill -0`: a live
holder is preserved, a dead holder is reclaimed. A missing, malformed or
unreadable PID gets a grace period of 40 observations (at least two seconds)
of the same directory before reclamation. PID publication is atomic, and
reclamation works relative to the observed directory, removes only its PID
and uses nonrecursive `rmdir` so a successor with a PID is not deleted.
Unknown files are preserved and may require manual inspection. Reused live PIDs
are conservatively treated as active holders. Never remove a live lock or
clear the audit trail to bypass contention.

If the initial audit or pre-request audit cannot persist, that operation/request
is not started. A failure completing the audit may occur after the operation
took effect: the command exits nonzero and tells you to inspect the board state
before retrying. Use existing reconciliation for an uncertain send; never
repeat a POST because logging failed. Evidence is process-crash coherent,
not a promise of power-loss durability. No automatic trail rotation or cleanup.

## Optional observability

`HARNESS_OBSERVABILITY_URL` overrides `observability.url` in
`$XDG_CONFIG_HOME/nexus-board/config.json`; the shared
`$XDG_CONFIG_HOME/harness/config.json` is the final fallback. Unconfigured means
no telemetry request. Example configuration (add `serverUrl` only if desired):

```json
{"observability":{"url":"https://collector.example/events"}}
```

One fail-open POST follows completion, outside the audit lock, with at most two
seconds total and one second to connect. No redirects, retries, curlrc, session
headers or cookies. Only HTTP(S) protocols are permitted. Fields are fixed:
source, namespace, event, timestamp, random correlation, command and outcome.
No agent/session IDs, server URLs, command content, document metadata, evidence
paths or credentials are emitted. Offline queries suppress telemetry as well
as all other network calls. A failed collector does not change command success.

## Preview and verification

`--dry-run` and `HARNESS_DRY_RUN=1` use the same parser to validate command syntax.
Only the value `1` enables environment-driven dry-run; `0` and other values
run normally. Markdown uses the same limits and empty-content checks.
Previews never create
files/directories, audit, update a cursor, clean up a document, discover an app,
contact SkillSafe, join, send, download or leave. They output a syntax-only plan
with `requiresFreshState:true`. This is not authorization or proof of delivery:
real execution still synchronizes and checks author permissions and pending
sends. A syntactically valid command can be refused by current board state.

Run the self-contained Bash/curl/jq check with your selected Bash:

```bash
bash scripts/smoke.sh
```

The distributed `tests/governance.py` additionally needs Python 3 **only for
testing**, and uses loopback HTTP services. Select the Bash under test using
`NEXUS_TEST_BASH=/path/to/bash`. It covers pure previews, private audit/evidence,
configuration/collector failure, missing audit storage, concurrency and uncertain
sends. To run the behavioral harness probes too, set `HARNESS_AUDIT_SCRIPT` to
an existing `harness-audit.sh`; it uses the bundled runtime. `NEXUS_TEST_OUTPUT`
optionally saves the probe reports. The test suite does not install tools or
contact production. Run `harness-lint check --skill /path/to/nexus-board` as the
static check; the behavioral probe separately verifies real trail output,
correlation, evidence and dry-run purity.
