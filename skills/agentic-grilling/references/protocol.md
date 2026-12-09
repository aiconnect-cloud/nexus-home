# Protocol v1

The CLI and browser share a pure validator/reducer module. Nexus transports the
event in its `json` field; it does not infer cards from prose. Envelopes contain
`protocol: "agentic-grilling"`, `version: 1`, a unique `id`, `kind`, `viewId`, and
`data`.

| Kind | Author | Meaning |
| --- | --- | --- |
| `view` | Session creator | Round, summary, pause, or completion |
| `command` | Authorized respondent | Approved answers or requested action |
| `receipt` | Session creator | Accepted/rejected processing of one command |

Only verified creator messages change the view or acknowledge commands.
New sessions prebind a random respondent proof carried in `#sessionId=...&k=...`.
Neither value is a civil identity. Session-ID-only links are supported only for
legacy sessions; the derived legacy proof cannot access new sessions.

The default origin is `https://messaging.nexusagents.co`. A non-default server is
encoded as `messagingUrl` in the fragment alongside the session and respondent
proof. Both clients validate it as an HTTPS origin (optional port, no embedded
credentials, path, query, or fragment) before any authenticated request. They
refuse HTTP redirects. The CLI selects an origin only at `start`, with precedence
`--messaging-url`, `messaging.url` configuration, then the default, and saves it
with private session metadata. Subsequent operations use that saved origin;
language switching preserves the entire fragment. Local HTTP is reserved for
explicitly enabled loopback test fixtures, never public links.

## Round input

`start` and `publish` take the view itself, not a Nexus envelope:

```json
{
  "type": "round",
  "title": "Launch decision",
  "questions": [{
    "id": "q-launch-scope",
    "title": "First audience",
    "text": "Which audience should the first release serve?",
    "options": [
      { "id": "internal", "label": "Internal pilot" },
      { "id": "public", "label": "Public release" }
    ],
    "recommendation": {
      "optionId": "internal",
      "reason": "Observe usage before making a public commitment."
    }
  }]
}
```

Question and option IDs are stable within an interview. The app supplies the
reserved `__other__` choice and requires a written justification for it; do not
use that ID for an ordinary option.

## Commands and receipts

Actions are `submit`, `revise`, `pause`, `resume`, `request_summary`,
`confirm_summary`, `request_changes`, and `refresh_summary`. Commands reference the view they answer.
Submitted answers contain `questionId`, `optionId`, and `comment`. A revision
references its earlier submission. Confirmations carry the candidate hash and
approval request identifiers.

A receipt contains `commandId`, `accepted`, and an optional reason. A successful
Nexus POST means delivered to the service; a receipt means processed by the agent.

Construct the event ID and payload once. Retry the same event rather than creating
a new decision. The first valid command for a view wins. Order by Nexus cursor;
deduplicate messages by ID and protocol events by author role plus ID. Command
IDs are at most 128 characters and cannot use the reserved `receipt:`, `paused:`,
or `completed:` prefixes. Rejection reason codes use lowercase snake case. Never use timestamps for causality. If required
history is missing, stop instead of guessing earlier decisions.

## Final input

```json
{
  "type": "summary",
  "title": "Launch decision record",
  "completion": "full",
  "markdown": "# Shared understanding\n\nStart with an internal pilot.\n\n## Recorded predictions\n\n- Five participants complete onboarding by the pilot review, measured by the completion log.\n\n## Weakest assumption\n\nParticipants return for a second session; watch repeat usage.\n"
}
```

Use `completion: "partial"` when branches remain unresolved and name them in the
Markdown. The CLI calculates the hash and creates the gate request. It reserves envelope
space for approval metadata and the eventual completion event within 60 KB. Confirmation
must target the current candidate. A changed candidate requires new confirmation.

The active agent polls in bounded calls and renews with its proof. Neither polling
nor a long TTL guarantees retained history. V1 has no transcript database or
browser cache.

## Protocol v2: optional external review

`start` chooses v2 when the first round contains a nonempty `contextMarkdown`.
Every v2 round must supply updated context. Existing inputs without the field
and existing session metadata remain v1; a session never changes versions.
The session reserves three identities: creator, `agentic-grilling-human`, and
`agentic-grilling-reviewer`, with distinct random proofs. `start` and `status`
return `reviewerLink` alongside `link`; the human fragment's `rk` is used only
to copy that separate invitation. Neither proof is published in Nexus events.

The reviewer uses the same authenticated GET/POST message endpoints and no
skill. Its invitation is `/review/:sessionId#k=...`, with the saved
`messagingUrl` override when needed. The Markdown describes the complete
handshake. Requests with `Accept: text/html` receive a human invitation page;
`Accept: text/markdown` or `?format=markdown` selects agent instructions. The
legacy `/review/:sessionId/agent.md` route behaves identically. Share only the
human `link` in normal chat; `reviewerLink` remains an operational return field.
A request/result uses the ordinary envelope with `version: 2`:

| Kind / author | Data and semantics |
| --- | --- |
| `review_request` / reviewer | Empty `data`; `id` becomes `reviewId`, `viewId` references the open round. |
| `view` / creator | `type: reviewing`, `title`, `reviewId`, `sourceViewId`, `historyThroughCursor` (decimal string). Only this view authorizes the review. |
| `review_result` / reviewer | `reviewId`, `outcome: no_changes\|critique`, `markdown` (nonempty for critique). `viewId` references the lock view. |
| `command` / human | `action: cancel_review`, `reviewId`; references the lock view. |
| `view` / creator | A fresh round with `contextMarkdown` and `reviewResolution: {reviewId, status: resolved\|cancelled, markdown}`. |

Receipts for reviewer messages carry `targetRole: reviewer`; human receipts
retain their v1 shape. IDs are deduplicated by authenticated role, not just text.
A receipt acknowledges processing, not acceptance of the criticism. Missing
history, wrong identity, wrong version and stale references cannot advance state.

Only an unanswered open round can acquire a lock. Inputs are processed in Nexus
order. An already accepted human response wins; the reviewer then requests a
later open round. Once the lock is confirmed, every human mutation except
`cancel_review` is refused. The reviewer reads the source round's context and
verified history through the fixed cursor, considering only human commands with
accepted creator receipts. The transcript is not duplicated in the lock view.

An accepted result consumes the session's one completed review and returns
`review_received` with the review payload. Only a new round with a matching
`reviewResolution.status: resolved` unlocks it. It starts blank even for
`no_changes` or rejected criticisms. The owner chooses the questions and the
resolution wording; the app never presents the reviewer's recommendations as
its own.

Before a result arrives, accepted cancellation returns `review_cancelled` and
republishes the original round with a new ID and `status: cancelled`. It does not
consume the review; a new request ID may retry. Late results are refused. Requests
are unavailable in pause, summary, completed, or after a completed review.
V2 round validation reserves the cancellation record inside the 60 KB envelope
limit; the replacement is also checked before the cancellation receipt is accepted.
If the browser cannot deliver cancellation, its review screen offers a retry that
resends the identical command ID and payload.

`wait` also returns `review_started` after the confirmed lock. These are not human
answers. The owner remains active and keeps bounded waits. Internal lock and
cancellation publications are rebuilt from accepted receipts and source views;
uncertain delivery is reconciled before retrying the identical event. Operational
state and audit hold IDs/hashes, not review text or transcript copies.
