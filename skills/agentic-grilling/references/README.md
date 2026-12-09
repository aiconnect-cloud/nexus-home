# Agentic Grilling skill

A governed decision interview for Codex and Claude Code. The agent publishes
cards in the web app and receives answers over Nexus without copying them into
chat. See [SKILL.md](../SKILL.md) for the method and
[references/protocol.md](protocol.md) for the message contract.

## Install and check

Place the complete extracted skill folder in your agent's skill directory:
`.agents/skills/agentic-grilling` for Codex or
`.claude/skills/agentic-grilling` for Claude Code. Keep every included file.

Required on macOS/Linux: Node.js 22+, Python 3 with `fcntl`, Bash 3.2+ and `jq`.
The Bash included with macOS is supported. The operational Governed Harness
components are included; no separate harness skills or npm installation is
required. The package works with files extracted without executable permission.

Resolve `SKILL_DIR` to the installed folder, then run from any directory:

```bash
SKILL_DIR="/absolute/path/to/installed/agentic-grilling"
bash "$SKILL_DIR/scripts/agentic-grilling.sh" preflight
```

Preflight reports JSON with `ok` and individual checks. It checks prerequisites
and the pinned bundle without network requests, installation or state writes.
Missing prerequisites must be fixed before starting. `start` also performs these
checks. There is no automatic installation of system software.

## Commands

```bash
bash "$SKILL_DIR/scripts/agentic-grilling.sh" start < first-round.json
bash "$SKILL_DIR/scripts/agentic-grilling.sh" start --messaging-url https://nexus.example < first-round.json
bash "$SKILL_DIR/scripts/agentic-grilling.sh" publish --session SESSION_ID < next-view.json
bash "$SKILL_DIR/scripts/agentic-grilling.sh" wait --session SESSION_ID --timeout 55
bash "$SKILL_DIR/scripts/agentic-grilling.sh" status --session SESSION_ID
```

Use stdin pipes or heredocs for real interviews; input filenames above are
examples, not a requirement to persist interview text. The direct entry point
is `node "$SKILL_DIR/scripts/cli.mjs"`.

After `start` succeeds, send its complete `link` as a clickable Markdown link in
a user-visible chat message before the first `wait` for answers. Use a progress/update
message to keep the turn active. `status` can retrieve the same private link
after an interruption; resend it if delivery is missing, uncertain, or the user
cannot find it. Keep the remaining operational output private.
Only `received` with `accepted: true` represents a processed human command.
Rejected output contains no answers.
Repeat bounded `wait` calls while active; a `pending` response is not completion
and the user must not need to send an extra chat message. Pause stops waiting;
resumption requires the active agent. See the skill for uncertain-delivery recovery.

## Version notices

`start`, `wait` and `status` return a `skill` object with `version`, `status` and,
when known, `latest`, `downloadUrl` and the last successful `checkedAt`. The
statuses are `current`, `outdated`, `ahead`, `modified`, `unknown` and `disabled`.
Matching versions also compare the published file hashes with the installed
files. `outdated` and `modified` print one warning line on stderr; the agent
relays the link to the human and continues. There is no automatic installation.

The check uses a single unauthenticated GET through the app's `/skills/agentic-grilling/version`
route, at most once every 24 hours. It sends no session credentials or interview
content, refuses redirects, and limits responses to 64 KiB and five seconds.
The private cache is under `${XDG_CACHE_HOME:-~/.cache}/agentic-grilling`, shared
by interviews and protected by the existing operating-system lock. Failures
retain the last validated metadata; a failed attempt is also cached for a day.
A missing or unwritable cache degrades to `unknown` without blocking commands.
Preflight and `HARNESS_DRY_RUN=1` remain free of version HTTP and cache writes.

Set `AGENTIC_GRILLING_UPDATE_CHECK=off` to disable the check. For compatible
installations or local fixtures, `AGENTIC_GRILLING_UPDATE_URL` overrides the
metadata URL (default `https://grilling.nexusagents.co/skills/agentic-grilling/version`).
Only HTTPS or loopback HTTP URLs without credentials, query or fragment are
accepted. Download links must remain on the metadata origin.

## Configuration and custom servers

Precedence for new sessions is explicit `--messaging-url`, configured
`messaging.url`, then `https://messaging.nexusagents.co`. The flag is accepted
only by `start` and `preflight`. Origins must use HTTPS, may include a port, and
cannot contain credentials, paths, queries or fragments. A custom server must
implement the Nexus API, verified sessions, the requested TTL and browser CORS.

The private link carries `messagingUrl` in its fragment only for a nondefault
origin. The app validates it before sending credentials. Subsequent operations
use the server saved with the session; they cannot migrate it to a new server.
Existing links without an override retain the default. HTTP is allowed only by
the explicit localhost test harness, never by public links.

Configuration uses the bundled runtime in namespace `agentic-grilling`:

| Key | Default |
| --- | --- |
| `messaging.url` | `https://messaging.nexusagents.co` |
| `app.url` | `https://grilling.nexusagents.co/` |
| `session.ttl` | `2592000` seconds; the server must accept it |
| `poll.seconds` | `5` |
| `request.timeout` | `15` seconds |
| `approval.ttl` | `3600` seconds |

Environment overrides such as `HARNESS_MESSAGING_URL` and `HARNESS_APP_URL`
precede configuration files. `XDG_CONFIG_HOME` and `XDG_STATE_HOME` select local
roots. `AGENTIC_GRILLING_BASH_BIN` and `AGENTIC_GRILLING_PYTHON_BIN` select system
interpreters. Explicit `HARNESS_RUNTIME_BIN` and `HARNESS_APPROVAL_GATE_BIN`
overrides remain available for development; unrelated binaries on PATH are not
automatically selected.

## Governance, privacy and licensing

The bundled runtime and gate are pinned to revision
`e8e7050ef4481dc64e3e37a2796e55f4c26e767c`. Original scripts, SHA-256 hashes and
provenance are included. See [the upstream attribution](governed-harness-license.md)
and [the skill license](LICENSE.md).

Audit and checkpoint failures stop advancement. Only observability is fail-open.
Private state stores credentials, IDs and hashes; it does not store interview
text. Final confirmation is bound to the exact candidate and does not execute
the plan. The approval window can expire independently of the session; the app
can request a fresh candidate.

The browser keeps unsent drafts in memory. History remains ephemeral in Nexus;
expiry or missing history can prevent recovery. A stopped agent cannot receive
answers until resumed. Downloaded Markdown is the user's independent copy.

Kernel locks require a local filesystem on macOS/Linux. A bounded `wait` owns
its session lock while running; concurrent callers may receive `SESSION_BUSY`
after five seconds. Stop older CLI workers before upgrading across lock versions.

## Optional independent verification

The [public Governed Harness collection](https://skillsafe.aiconnect.store/ericsantos/collections/governed-harness)
provides optional `harness-lint` and `harness-audit` tools. They are not required
for interviews. Maintainers can use them to verify the six conventions and
actual audit behavior. The `references/evals/` directory contains interview-quality cases;
a successful transport receipt alone does not prove interview quality.

In a source repository checkout, run `npm run check` and the real-harness probe.
To smoke-test any installed package independently, run:

```bash
bash "$SKILL_DIR/scripts/smoke.sh"
```

## External reviewer (0.4.1)

Add `contextMarkdown` to the first round and every later round to enable v2.
`start` returns `link` and `reviewerLink`; share only `link` in normal chat.
The person opens the in-app “Invite an agent to review” panel and copies the
invitation. The same URL shows HTML to humans and Markdown to agents. Opening
or copying it does not lock the interview. Legacy `/agent.md` invitations remain
supported.
The invited agent needs only HTTP access and the instructions at that link.
Keep the owner active while reviewing. A review locks human answers until the
owner processes a result or cancellation. Handle `review_started`,
`review_received`, and `review_cancelled` as documented in the skill and protocol.

One result is allowed per session. The owner accepts or rejects the critique and
publishes a fresh, blank round with a matching `reviewResolution`. A cancelled
attempt may retry. Existing v1 sessions and first-round inputs without
`contextMarkdown` retain their prior behavior. Do not upgrade a live v1 session.

## Hooklog lifecycle events (0.5.2)

After Messaging confirms session creation, `start` posts
`{ event: "grilling_session_created", schema: 1, sessionId }` to
`<app.url>/events/session-created`. After publishing a summary (full or partial),
including reconciliation of an uncertain publication, the skill posts
`{ event: "grilling_summary_published", schema: 1, sessionId }` to
`<app.url>/events/summary-published`. Confirmation by the human is a separate step.

These unauthenticated JSON requests carry no proofs, questions, answers or summary
content. They preserve the configured app mount, omit query and fragment, refuse
redirects and time out after three seconds. Failure warns on stderr and leaves
the successful interview operation intact. There is no queue or retry: crashes
between Messaging and telemetry can lose events. Reopening the browser, status,
and replaying history do not emit events. Older installed skills do not emit them.

The Matrix hooklog 1.0.0 plugin receives both events at the destination derived
from appId (no hookSlug). Its public actions accept arbitrary JSON objects;
captured events are telemetry, not authenticated evidence of session activity.
