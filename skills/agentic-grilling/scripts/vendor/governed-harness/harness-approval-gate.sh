#!/usr/bin/env bash
# harness-approval-gate — transport-agnostic core of the Human Approval Gate.
#
# Implements the repo checklist item "a Human Approval Gate guards critical
# actions" as a small arbiter:
#
#   request  build + persist an approval request; prints the request event
#   decide   consume one decision event from stdin; validate; checkpoint on grant
#   pending  list open requests (crash recovery / inspection)
#
# Zero transport references: this file is the arbiter and knows no bus. The
# send/wait wrappers that carry it over a message bus are the channel adapter
# and live outside this skill, under examples/ in the repo.
#
# Provenance: promoted from examples/nexus-approval-gate/approval-gate.sh. The
# two must stay behaviourally identical; scripts/smoke.sh asserts it (check
# "no drift vs examples/nexus-approval-gate") and fails loudly when they
# diverge, so the packaged copy can never silently rot.
#
# stdout: exactly one JSON object (event, verdict, or dry-run preview)
# stderr: human hints
# exit:   0 granted/ok · 1 validation or operational error · 2 usage
#         3 denied · 4 no valid decision (APPROVAL_PENDING / APPROVAL_TIMEOUT)
set -euo pipefail

NS="${HARNESS_NS:-harness-approval-gate}"
RUNTIME="${HARNESS_RUNTIME_BIN:-harness-runtime}"
EVENT_VERSION="1.0"

# ------------------------------------------------------------------ helpers
usage() {
  cat >&2 <<'EOF'
usage:
  harness-approval-gate [--ns <ns>] request --action <text> --evidence <file>
                   [--summary <text>] [--dry-run-uri <uri>] [--source <uri>]
                   [--run-id <id>] [--correlation-id <id>] [--ttl <seconds>]
  harness-approval-gate [--ns <ns>] decide --request-id <id> [--approvers <a,b,c>]
                   (decision event JSON on stdin; empty stdin = wait timed out)
  harness-approval-gate [--ns <ns>] pending
  harness-approval-gate [--ns <ns>] status
EOF
  exit 2
}

now_iso()   { date -u +%Y-%m-%dT%H:%M:%SZ; }
now_epoch() { date -u +%s; }
epoch_iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
mint_hex()  { od -An -N8 -tx1 /dev/urandom | tr -d ' \n'; }
sha_file() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
is_dryrun() { [[ -n "${HARNESS_DRY_RUN:-}" ]]; }
# Edges only. Deleting interior whitespace would fold 'ali<NBSP>ce@x' into
# 'alice@x' ([[:space:]] is locale-aware) and collapse a whitespace-only
# approver to "", which then matches the empty entry a trailing comma leaves.
trim() { local s="${1#"${1%%[![:space:]]*}"}"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }

state_root()  { printf '%s/harness/%s/approvals' "${XDG_STATE_HOME:-$HOME/.local/state}" "$NS"; }
pending_dir() { printf '%s/pending' "$(state_root)"; }
decided_dir() { printf '%s/decided' "$(state_root)"; }
expired_dir() { printf '%s/expired' "$(state_root)"; }

# err_json <errorCode> <message> <remediation> <exitCode> [requestId] [extra-json]
# Every rejection leaves exactly ONE audit line — all failure paths route
# through here, and richer context (e.g. the offending approver) rides the
# optional extra-json object instead of a second, separate audit event.
err_json() {
  local extra="${6:-}"
  [[ -n "$extra" ]] || extra='{}'
  audit "approval.rejected" "$(jq -cn --arg ec "$1" --arg rid "${5:-}" --argjson extra "$extra" \
    '{errorCode:$ec} + (if $rid != "" then {requestId:$rid} else {} end) + $extra')"
  jq -cn --arg ec "$1" --arg msg "$2" --arg rem "$3" --arg rid "${5:-}" \
    '{ok:false, errorCode:$ec, message:$msg, remediation:$rem}
     + (if $rid != "" then {requestId:$rid} else {} end)'
  exit "$4"
}

audit() { # audit <event> <data-json>  — best-effort append to the local events.jsonl trail
  "$RUNTIME" --ns "$NS" audit "$1" --data "$2" >/dev/null 2>&1 \
    || echo "harness-approval-gate: audit '$1' failed (is harness-runtime on PATH?)" >&2
}

# cfg <key> <default> — resolve a setting through the runtime's config primitive:
# env (HARNESS_<KEY>) -> $XDG_CONFIG_HOME/<ns>/config.json -> shared harness
# config.json -> <default>. Lets an operator pin the approver allowlist and the
# request TTL per machine instead of re-exporting them into every shell.
cfg() {
  local out
  out=$("$RUNTIME" --ns "$NS" config get "$1" --default "$2" 2>/dev/null \
        | jq -r '.value // empty' 2>/dev/null) || out=""
  printf '%s' "${out:-$2}"
}

# emit_decision <event> <field=value>... — fail-open, redacted external signal.
# Gate outcomes are exactly what belongs on a dashboard; the approver's identity
# is NOT emitted (it stays in the local trail, which never leaves the machine).
emit_decision() {
  local event="$1"; shift
  local args=()
  local f
  for f in "$@"; do args+=(--field "$f"); done
  "$RUNTIME" --ns "$NS" emit "$event" ${args[@]+"${args[@]}"} >/dev/null 2>&1 || true
}

# ------------------------------------------------------------------ request
cmd_request() {
  local action="" evidence="" summary="" dryrun_uri="" source_uri="" run_id="" corr="" ttl=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --action)         shift; [[ $# -gt 0 ]] || usage; action="$1"; shift ;;
      --evidence)       shift; [[ $# -gt 0 ]] || usage; evidence="$1"; shift ;;
      --summary)        shift; [[ $# -gt 0 ]] || usage; summary="$1"; shift ;;
      --dry-run-uri)    shift; [[ $# -gt 0 ]] || usage; dryrun_uri="$1"; shift ;;
      --source)         shift; [[ $# -gt 0 ]] || usage; source_uri="$1"; shift ;;
      --run-id)         shift; [[ $# -gt 0 ]] || usage; run_id="$1"; shift ;;
      --correlation-id) shift; [[ $# -gt 0 ]] || usage; corr="$1"; shift ;;
      --ttl)            shift; [[ $# -gt 0 ]] || usage; ttl="$1"; shift ;;
      *) echo "harness-approval-gate: unknown request argument '$1'" >&2; usage ;;
    esac
  done
  [[ -n "$action" && -n "$evidence" ]] || { echo "harness-approval-gate: request needs --action and --evidence" >&2; usage; }
  # No --ttl: fall back to config (env -> ns config.json -> shared -> 3600).
  [[ -n "$ttl" ]] || ttl="$(cfg ttl 3600)"
  [[ "$ttl" =~ ^[0-9]+$ && "$ttl" -gt 0 ]] || { echo "harness-approval-gate: --ttl must be a positive integer" >&2; usage; }
  [[ -f "$evidence" ]] || err_json "EVIDENCE_MISSING" \
    "evidence file '$evidence' not found" \
    "run the Dry Run first; its report is the evidence the human approves" 1

  local rid corr_id runid hash req_ts exp_epoch exp_iso src
  rid="apr_$(mint_hex)"
  corr_id="${corr:-${HARNESS_CORRELATION_ID:-corr_$(mint_hex)}}"
  runid="${run_id:-run_$(mint_hex)}"
  hash="sha256:$(sha_file "$evidence")"
  req_ts=$(now_iso)
  exp_epoch=$(( $(now_epoch) + ttl ))
  exp_iso=$(epoch_iso "$exp_epoch")
  src="${source_uri:-skill://$NS}"

  local event
  event=$(jq -cn \
    --arg type "aiconnect.approval.requested" --arg v "$EVENT_VERSION" \
    --arg id "evt_$(mint_hex)" --arg corr "$corr_id" --arg runid "$runid" \
    --arg rid "$rid" --arg src "$src" --arg time "$req_ts" --arg exp "$exp_iso" \
    --arg action "$action" --arg summary "$summary" --arg hash "$hash" --arg uri "$dryrun_uri" \
    '{type:$type, version:$v, id:$id, correlationId:$corr, runId:$runid,
      requestId:$rid, source:$src, subject:("approval/"+$rid), time:$time,
      expiresAt:$exp,
      data:({action:$action, evidenceHash:$hash}
            + (if $summary != "" then {summary:$summary} else {} end)
            + (if $uri != "" then {dryRunUri:$uri} else {} end))}')

  if is_dryrun; then
    jq -cn --argjson ev "$event" \
      '{ok:true, dryRun:true, would:{persistPending:true, publish:false, event:$ev}}'
    return 0
  fi

  mkdir -p "$(pending_dir)"
  # tmp + mv: a crash mid-write must never leave a truncated pending file
  jq -cn --argjson ev "$event" --argjson expEpoch "$exp_epoch" \
    '{requestId:$ev.requestId, correlationId:$ev.correlationId, runId:$ev.runId,
      evidenceHash:$ev.data.evidenceHash, expiresAtEpoch:$expEpoch, event:$ev}' \
    > "$(pending_dir)/$rid.json.tmp"
  mv "$(pending_dir)/$rid.json.tmp" "$(pending_dir)/$rid.json"

  export HARNESS_CORRELATION_ID="$corr_id"
  audit "approval.requested" "$(jq -cn --arg rid "$rid" --arg h "$hash" '{requestId:$rid, evidenceHash:$h}')"

  printf '%s\n' "$event"
}

# ------------------------------------------------------------------ decide
expire_request() { # expire_request <pending-file> <pending-json>
  local pfile="$1" pending="$2" rid
  rid=$(jq -r '.requestId' <<<"$pending")
  mkdir -p "$(expired_dir)"
  mv "$pfile" "$(expired_dir)/$rid.json"
  audit "approval.expired" "$(jq -cn --arg rid "$rid" '{requestId:$rid}')"
  emit_decision "approval" "decision=expired" "requestId=$rid"
  jq -cn --argjson p "$pending" --arg id "evt_$(mint_hex)" --arg time "$(now_iso)" --arg v "$EVENT_VERSION" \
    '{type:"aiconnect.approval.expired", version:$v, id:$id,
      correlationId:$p.correlationId, runId:$p.runId, requestId:$p.requestId,
      source:$p.event.source, subject:("approval/"+$p.requestId), time:$time,
      data:{ok:false, errorCode:"APPROVAL_TIMEOUT",
            message:"no decision before expiresAt",
            remediation:"re-run the dry run and issue a new approval request; this requestId is void"}}'
  exit 4
}

# claim_decided <decision> <dfile> <rid> — write the replay barrier, atomically.
# ln(2) fails EEXIST when another decide already committed, so exactly one of N
# concurrent consumers wins and the losers get the documented refusal instead of
# a second grant. The tmp name carries the pid: a shared one lets one process mv
# another's file out from under it (loser dies under set -e, no JSON, no audit).
# ponytail: link(2) exclusivity is unreliable on old NFS; XDG_STATE_HOME is local disk.
claim_decided() {
  local tmp="$2.$$.tmp"
  # Unguarded, a full disk or a read-only state dir would kill decide under
  # set -e: exit 1, empty stdout, no audit line — the one thing this file's
  # contract forbids.
  if ! mkdir -p "$(dirname "$2")" 2>/dev/null || ! printf '%s\n' "$1" > "$tmp" 2>/dev/null; then
    err_json "DECIDE_WRITE_FAILED" "could not stage the replay barrier under '$(dirname "$2")'" \
      "check free space and permissions on the state dir, then retry the same decision" 1 "$3"
  fi
  if ! ln "$tmp" "$2" 2>/dev/null; then
    rm -f "$tmp"
    # EEXIST is the race we are policing; anything else (no hardlink support on
    # this filesystem, ENOSPC, EACCES) must not masquerade as a prior decision.
    [[ -e "$2" ]] || err_json "DECIDE_WRITE_FAILED" "could not create the replay barrier '$2'" \
      "the state dir must be a filesystem that supports hard links; check free space and permissions, then retry" 1 "$3"
    err_json "APPROVAL_ALREADY_DECIDED" "request '$3' was already decided" \
      "a decision is consumed exactly once; issue a new request for a new action" 1 "$3"
  fi
  rm -f "$tmp"
}

cmd_decide() {
  local rid="" approvers="${APPROVAL_APPROVERS:-}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --request-id) shift; [[ $# -gt 0 ]] || usage; rid="$1"; shift ;;
      --approvers)  shift; [[ $# -gt 0 ]] || usage; approvers="$1"; shift ;;
      *) echo "harness-approval-gate: unknown decide argument '$1'" >&2; usage ;;
    esac
  done
  # Neither --approvers nor APPROVAL_APPROVERS: fall back to config
  # (HARNESS_APPROVERS -> $XDG_CONFIG_HOME/<ns>/config.json -> shared -> empty).
  [[ -n "$approvers" ]] || approvers="$(cfg approvers "")"

  local decision
  decision=$(cat)

  # Dry-run NEVER grants: exit 0 from decide means "gate passed", so the
  # preview must stay non-zero or a leaked HARNESS_DRY_RUN bypasses the gate.
  if is_dryrun; then
    jq -cn --arg rid "$rid" --arg has "$([[ -n "$decision" ]] && echo yes || echo no)" \
      '{ok:false, dryRun:true, errorCode:"DRY_RUN",
        would:{decide:$rid, decisionOnStdin:($has=="yes"), consumeRequest:false}}'
    exit 4
  fi

  # Resolve the requestId: flag wins; else take it from the decision event.
  if [[ -z "$rid" ]]; then
    [[ -n "$decision" ]] || err_json "APPROVAL_PENDING" \
      "empty stdin and no --request-id; no decision to consume" \
      "pass --request-id <id> from the request event so the arbiter knows which request is open" 4
    rid=$(jq -r '.requestId // empty' <<<"$decision" 2>/dev/null || true)
    [[ -n "$rid" ]] || err_json "DECISION_INVALID" "decision event has no requestId" \
      "the approval app must echo the request's requestId" 1
  fi
  # The rid becomes a file name; reject anything that could traverse paths.
  [[ "$rid" =~ ^apr_[0-9a-f]+$ ]] || err_json "DECISION_INVALID" \
    "requestId '$rid' is not a valid request id" \
    "request ids look like apr_<hex>; echo the id from the request event" 1

  local pfile dfile pending
  pfile="$(pending_dir)/$rid.json"
  dfile="$(decided_dir)/$rid.json"

  [[ -f "$dfile" ]] && err_json "APPROVAL_ALREADY_DECIDED" \
    "request '$rid' was already decided" \
    "a decision is consumed exactly once; issue a new request for a new action" 1 "$rid"
  [[ -f "$pfile" ]] || err_json "REQUEST_UNKNOWN" \
    "no pending request '$rid'" \
    "check 'harness-approval-gate pending'; the request may have expired or never existed" 1 "$rid"

  pending=$(cat "$pfile")
  export HARNESS_CORRELATION_ID
  HARNESS_CORRELATION_ID=$(jq -r '.correlationId' <<<"$pending")

  # Expiry beats everything: a late decision (or no decision) must fail closed.
  local exp_epoch
  exp_epoch=$(jq -r '.expiresAtEpoch' <<<"$pending")
  if (( $(now_epoch) > exp_epoch )); then
    [[ -n "$decision" ]] && echo "harness-approval-gate: decision arrived after expiresAt — voiding request" >&2
    expire_request "$pfile" "$pending"
  fi

  # Empty stdin on a still-open request: the wait gave up early. Keep it open.
  if [[ -z "$decision" ]]; then
    err_json "APPROVAL_PENDING" \
      "no decision yet for '$rid'; request is still open" \
      "poll the authorizations session again; the pending request survives restarts" 4 "$rid"
  fi

  # Validate the decision event.
  # Exactly ONE object, and its .data an object: a JSON *stream* would let two
  # separately-invalid documents assemble into a grant (jq reads the last value
  # of each field), and a non-object .data crashes the field reads below with an
  # exit code outside the documented set.
  jq -es 'length==1 and (.[0]|type=="object")
          and ((.[0]|has("data")|not) or (.[0].data|type=="object"))' \
    <<<"$decision" >/dev/null 2>&1 \
    || err_json "DECISION_INVALID" "stdin is not exactly one decision object" \
       "feed exactly one decision event (aiconnect.approval.granted|denied)" 1 "$rid"
  local dtype drid approver dhash note verdict
  dtype=$(jq -r '.type // empty' <<<"$decision")
  drid=$(jq -r '.requestId // empty' <<<"$decision")
  approver=$(jq -r '.data.approver // empty' <<<"$decision")
  dhash=$(jq -r '.data.evidenceHash // empty' <<<"$decision")
  note=$(jq -r '.data.note // empty' <<<"$decision")
  verdict=$(jq -r '.data.decision // empty' <<<"$decision")

  [[ "$dtype" == "aiconnect.approval.granted" || "$dtype" == "aiconnect.approval.denied" ]] \
    || err_json "DECISION_INVALID" "unexpected event type '$dtype'" \
       "decisions must be aiconnect.approval.granted or aiconnect.approval.denied" 1 "$rid"
  [[ -n "$approver" && -n "$dhash" ]] \
    || err_json "DECISION_INVALID" "decision lacks data.approver or data.evidenceHash" \
       "the approval app must state who approved and echo the evidenceHash" 1 "$rid"
  [[ "$drid" == "$rid" ]] \
    || err_json "DECISION_INVALID" "decision requestId '$drid' does not match '$rid'" \
       "the wait wrapper should filter by requestId before piping to decide" 1 "$rid"

  # Approve-what-was-previewed: the hash must echo the request's.
  local phash
  phash=$(jq -r '.evidenceHash' <<<"$pending")
  [[ "$dhash" == "$phash" ]] || err_json "APPROVAL_EVIDENCE_MISMATCH" \
    "decision evidenceHash does not match the request's dry-run evidence" \
    "the human approved a different preview; re-run the dry run and request again" 1 "$rid"

  # An empty allowlist accepts anyone (documented, warned about below) — so a
  # config.json that exists but cannot be read must NOT degrade into one. Config
  # lookup is fail-open by design; the gate is not. Checked here, not at the top
  # of decide, so every refusal that comes first keeps its documented exit code.
  if [[ -z "$approvers" ]]; then
    local cfgfile
    for cfgfile in "${XDG_CONFIG_HOME:-$HOME/.config}/$NS/config.json" \
                   "${XDG_CONFIG_HOME:-$HOME/.config}/harness/config.json"; do
      # -f, matching the runtime's own lookup: a directory or a fifo at that
      # path is not a config file this gate has any business judging.
      [[ -f "$cfgfile" ]] || continue
      jq . "$cfgfile" >/dev/null 2>&1 || err_json "CONFIG_UNREADABLE" \
        "config '$cfgfile' is unreadable or not valid JSON; refusing to fall back to an empty allowlist" \
        "fix or remove the file so the approver allowlist resolves deterministically" 1 "$rid"
    done
  fi

  # Identity: exact-match allowlist (defense in depth; session RBAC is the perimeter).
  # Whitespace-tolerant: "a@x, b@y" must not lock out b@y.
  # Entry by entry, not a substring test on the joined list: the latter admits any
  # contiguous run of it ("b@y,c@z" as one approver) and writes that fiction into
  # the trail and the checkpoint note as the identity that cleared the gate.
  if [[ -n "$approvers" ]]; then
    local listed=1 entry want
    want="$(trim "$approver")"
    while IFS= read -r entry; do
      entry="$(trim "$entry")"
      # Skip empties: a trailing comma is an ordinary typo, not an allowlist slot.
      [[ -n "$entry" && "$entry" == "$want" ]] && listed=0
    done < <(tr ',' '\n' <<<"$approvers")
    if [[ "$listed" -ne 0 ]]; then
      err_json "APPROVER_UNAUTHORIZED" \
        "approver '$approver' is not in the allowlist" \
        "set --approvers/APPROVAL_APPROVERS to the people allowed to clear this gate" 1 "$rid" \
        "$(jq -cn --arg who "$approver" '{approver:$who}')"
    fi
  else
    echo "harness-approval-gate: WARNING — empty approver allowlist; any approver is accepted. Set APPROVAL_APPROVERS in production." >&2
  fi

  # The verdict comes from the event type alone; a disagreeing data.decision
  # means a broken approval app — fail closed, never guess.
  [[ -z "$verdict" || "$verdict" == "${dtype##*.}" ]] || err_json "DECISION_INVALID" \
    "event type '$dtype' disagrees with data.decision '$verdict'" \
    "the approval app must set data.decision to match the event type" 1 "$rid"

  if [[ "$dtype" == "aiconnect.approval.denied" ]]; then
    claim_decided "$decision" "$dfile" "$rid"
    rm -f "$pfile"
    audit "approval.denied" "$(jq -cn --arg rid "$rid" --arg who "$approver" --arg note "$note" '{requestId:$rid, approver:$who, note:$note}')"
    emit_decision "approval" "decision=denied" "requestId=$rid"
    jq -cn --arg rid "$rid" --arg who "$approver" --arg note "$note" --arg corr "$HARNESS_CORRELATION_ID" \
      '{ok:false, decision:"denied", errorCode:"APPROVAL_DENIED",
        requestId:$rid, approver:$who, note:$note, correlationId:$corr}'
    exit 3
  fi

  # Grant: decided file first (replay barrier), then the evidence checkpoint.
  # The checkpoint is keyed by requestId, one key per request. (The runtime's
  # state.json write is itself an unlocked read-modify-write, so two grants of
  # DIFFERENT requests landing in the same millisecond can still lose one
  # scoreboard entry — the trail keeps both. Fixing that belongs in the runtime.)
  # On checkpoint failure the barrier is rolled back so the documented
  # remediation (retry the same decision) works.
  claim_decided "$decision" "$dfile" "$rid"
  local cp_out
  if ! cp_out=$("$RUNTIME" --ns "$NS" checkpoint "approval:$rid" --evidence "$dfile" \
        --note "granted by $approver" 2>/dev/null); then
    rm -f "$dfile"
    err_json "CHECKPOINT_FAILED" \
      "harness-runtime checkpoint failed; gate NOT passed" \
      "check that harness-runtime is on PATH (or set HARNESS_RUNTIME_BIN) and retry decide with the same decision" 1 "$rid"
  fi
  # A swapped-in runtime may print nothing or non-JSON on success.
  cp_out=$(jq -cs 'if length==1 then .[0] else {} end' <<<"$cp_out" 2>/dev/null || echo '{}')
  rm -f "$pfile"
  audit "approval.granted" "$(jq -cn --arg rid "$rid" --arg who "$approver" '{requestId:$rid, approver:$who}')"
  emit_decision "approval" "decision=granted" "requestId=$rid"

  jq -cn --arg rid "$rid" --arg who "$approver" --arg note "$note" \
    --arg corr "$HARNESS_CORRELATION_ID" --argjson cp "$cp_out" \
    '{ok:true, decision:"granted", requestId:$rid, approver:$who, note:$note,
      correlationId:$corr, checkpoint:($cp.checkpoint // ("approval:"+$rid))}'
}

# ------------------------------------------------------------------ pending
cmd_pending() {
  if [[ -d "$(pending_dir)" ]]; then
    find "$(pending_dir)" -name '*.json' -exec cat {} + 2>/dev/null | jq -cs '.'
  else
    echo '[]'
  fi
}

# ------------------------------------------------------------------ status
# Disk scoreboard: the gate's own checkpoints (one per granted request, keyed
# approval:<requestId>) read back from state.json — not from memory or prose.
cmd_status() {
  "$RUNTIME" --ns "$NS" status
}

# ------------------------------------------------------------------ main
[[ $# -gt 0 ]] || usage
if [[ "$1" == "--ns" ]]; then
  shift; [[ $# -gt 0 ]] || usage; NS="$1"; shift
fi
# The ns becomes a directory under the state root: one segment, no traversal.
# (Checked before err_json can run, since err_json audits into this very ns.)
[[ "$NS" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$NS" != *..* ]] \
  || { echo "harness-approval-gate: namespace '$NS' is invalid: one skill-name segment, no '/' or '..'" >&2; exit 2; }
[[ $# -gt 0 ]] || usage
cmd="$1"; shift
case "$cmd" in
  request) cmd_request "$@" ;;
  decide)  cmd_decide "$@" ;;
  pending) cmd_pending "$@" ;;
  status)  cmd_status "$@" ;;
  *) echo "harness-approval-gate: unknown command '$cmd'" >&2; usage ;;
esac
