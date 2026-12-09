# Provenance and maintenance

Protocol source: `aiconnect-cloud/nexus-board`, `app/public/js/app.js` (`parseCommand`, `applyCommand`, `fold`), base `e307a935c59c0203e299b1a73179248be0426446`. Shared context schema 1 (skill 0.5.0) additionally uses `app/public/js/context.js` (`documentOf`, `fold`, `collect`) as the canonical validation and projection source. The jq reducer ports the browser protocol rather than requiring JavaScript at runtime. Numbering, refusal precedence/messages, author checks, whitespace and UTF-16 lengths must stay equivalent. Tests in repository `tests/skill/parity.js` generate `fixtures.json`, run the exact browser functions and jq over the same histories and compare full boards/results, including shared context references and tombstones. Live missing-time tests use one fixed observation clock; bootstrap missing times remain null. Update both reducers and fixtures for any protocol change.

Transport reference: Eric Santos's Messaging skill **0.14.5**, `scripts/nexus.sh`, from https://clawhub.ai/ericsantos/skills/messaging and https://clawhub.ai/api/v1/skills/messaging/file?path=scripts%2Fnexus.sh&version=0.14.5, inspected 2026-10-01. Original script SHA-256: `e0f76aabd07fd763db05193db65ccc7eb48f3c55677afaec8b3eb03c13f5acf9`. Reused the URL normalization approach, server-precedence/session-binding pattern, owner-only storage and curl JSON transport conventions. This is a separately implemented board client, not a bundled installation of Messaging. Changes: XDG directories, strict URL validation, no binding override with existing credentials, per-server/session namespaces, atomic archive transactions, locking, paginated incremental replay and durable uncertain-send reconciliation. No create/claim/pairing/alias/monitor commands from Messaging are bundled. The MIT-0 license is preserved in [license.md](license.md).

XDG reference: https://specifications.freedesktop.org/basedir/latest/ (absolute environment paths; config/state separation). Server ordering is based on decimal cursor strings, independent of timestamps. Node and Python are only repository test tools; the distributed runtime needs Bash/curl/jq and Unix tools. `context pull` additionally requires an available SHA-256 utility (`sha256sum` or `shasum`) to verify downloaded contents; list and synchronization do not need it.

Parity scope: deployments with `acceptUnverified=false` (the browser default). This client always rejects unverified events. Enabling that setting in a deployment requires reviewing both reducers and fixtures before relying on parity. Bootstrap deduplication scans archived events for each incoming event and can cost O(n²); pagination commits each page and is capped at 10,000 pages.

Identity revision (card #70, skill 0.3.0): the sole app identity is `nexus-board`. The browser and jq reducers recognize its verified events; prior identities are not aliases. Fixtures include foreign prior-identity events as negative cases. No compatibility markers or automatic reconstruction of previous-identity snapshots are provided.

Update check (card #17, skill 0.4.0): the CLI compares its installed files with the `files` list of SkillSafe's `/version` answer, the same path/SHA-256 pairs behind its `content_hash`, and only reports the result. It never downloads or installs updates, and the app is unchanged.

Content revision (cards #1/#13, skill 0.6.0): browser and jq accept schema-1 describe/comment JSON, text rename and admin edits. Full UTF-16 and refusal parity remains mandatory. The browser-only card-content.js builds a limited Markdown projection with DOM nodes; no user content goes through innerHTML.

Tag revision (card #15, skill 0.7.0): browser/jq text tag and untag transitions, five tags per card, ASCII slug validation and no-op preservation. No automatic meaning for done; parity and replay tests cover the whole state.

Own skill routes (card #15, skill 0.9.1): version checks use the production Board
route. The Matrix skillsafe plugin preserves provider ZIP bytes and rewrites
metadata download_url to the installation. Publish this skill only after the
release containing those routes is deployed to production.

Due dates (0.10.0): `due N YYYY-MM-DD|clear` is author/admin only, arithmetic calendar validation (2000–2999), nullable `due` in cards and snapshots. Browser and jq share transitions and no-op results. Content schema 3 rebuilds retained events, including old unknown-command due lines. No tags affect status.
