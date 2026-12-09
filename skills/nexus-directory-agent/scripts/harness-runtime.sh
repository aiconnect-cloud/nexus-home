#!/usr/bin/env bash
# harness-runtime — shared CLI giving skills the 6 harness
# conventions as ready primitives (config, on-disk audit, redacted fail-open
# observability, evidence-bearing arbiter, dry-run, disk scoreboard).
#
# This is the OPERATIONAL runtime: free-form, per-skill checkpoints. It does
# NOT enforce checkpoint order (that is devcycle's INSTITUTIONAL job) — skills
# define their own steps.
#
# stdout: JSON envelope { _apiVersion, ok, ... }  (help/version-help excepted)
# stderr: human-readable hints
# exit:   0 on ok, 1 on error
#
# Storage (XDG):
#   ${XDG_STATE_HOME:-~/.local/state}/harness/<ns>/state.json
#   ${XDG_STATE_HOME:-~/.local/state}/harness/<ns>/events.jsonl
#   ${XDG_CONFIG_HOME:-~/.config}/<ns>/config.json        (per-skill)
#   ${XDG_CONFIG_HOME:-~/.config}/harness/config.json     (shared fallback)
#
# Primitives below are copied from cli/devcycle.sh (the canonical
# source) per the repo's own precedent (devcycle-repo-ensure copies rather
# than sources): keep this tool decoupled from the load-bearing CLI.
# Local reviewed patches are recorded in ../provenance.json.
#
# Schema version: 1

set -euo pipefail

HARNESS_RUNTIME_VERSION="0.1.0"
API_VERSION="1.0"
SCHEMA_VERSION=1

ACTOR="${HARNESS_ACTOR:-${USER:-agent}}"
NS_OVERRIDE=""
NS=""
CORRELATION_ID=""

# ------------------------------------------------------------------
# Output helpers
# ------------------------------------------------------------------

# copied from cli/devcycle.sh emit_json (canonical source)
emit_json() {
  echo "$1"
}

# copied from cli/devcycle.sh ok_json (canonical source)
ok_json() {
  # $1 = additional JSON object fields (e.g. '"ns":"my-skill"')
  # $2 = optional JSON array of warning strings (use [] if none / unused)
  local extra="${1:-}"
  local warnings="${2:-}"
  local base="\"_apiVersion\":\"$API_VERSION\",\"ok\":true"
  if [[ -n "$extra" ]]; then
    base="$base,$extra"
  fi
  if [[ -n "$warnings" && "$warnings" != "[]" ]]; then
    base="$base,\"warnings\":$warnings"
  fi
  emit_json "{$base}"
}

# copied from cli/devcycle.sh err_json (canonical source), minus the embedded
# observability call — error reporting has no side effect on this tool.
err_json() {
  # $1 = errorCode, $2 = remediation, $3 = optional extra fields
  local code="$1"
  local rem="$2"
  local extra="${3:-}"
  local rem_json
  rem_json=$(jq -Rn --arg s "$rem" '$s')

  local payload="\"_apiVersion\":\"$API_VERSION\",\"ok\":false,\"errorCode\":\"$code\",\"remediation\":$rem_json"
  if [[ -n "$extra" ]]; then
    payload="$payload,$extra"
  fi
  emit_json "{$payload}"
  exit 1
}

# copied from cli/devcycle.sh hint (canonical source)
hint() {
  echo "$*" >&2
}

# copied from cli/devcycle.sh now_iso (canonical source)
now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

# Guard a value-taking flag: $1 = flag, $2 = remaining $# (flag itself + rest).
# Emits MISSING_ARG (not a set -u shell crash) when the operand is absent.
_need_arg() {
  [[ "$2" -ge 2 ]] || err_json "MISSING_ARG" "Flag '$1' requires a value."
}

# ------------------------------------------------------------------
# Paths (namespaced per calling skill)
# ------------------------------------------------------------------

state_root() { echo "${XDG_STATE_HOME:-$HOME/.local/state}/harness"; }
ns_dir()      { echo "$(state_root)/$1"; }
state_file()  { echo "$(ns_dir "$1")/state.json"; }
events_file() { echo "$(ns_dir "$1")/events.jsonl"; }
config_root() { echo "${XDG_CONFIG_HOME:-$HOME/.config}"; }
ns_config()   { echo "$(config_root)/$1/config.json"; }
shared_config() { echo "$(config_root)/harness/config.json"; }

# ------------------------------------------------------------------
# Namespace resolution + state seeding
# ------------------------------------------------------------------

# Sets the global NS (echoing would let command-substitution swallow the
# err_json envelope on failure). Precedence modeled on devcycle resolve_project_id.
resolve_ns() {
  if [[ -n "${NS_OVERRIDE:-}" ]]; then NS="$NS_OVERRIDE"
  elif [[ -n "${HARNESS_NS:-}" ]]; then NS="$HARNESS_NS"
  else err_json "MISSING_NS" "Pass --ns <skill-name> or set HARNESS_NS."; fi
  # Single skill-name segment only — no path separators / traversal in state paths.
  if ! [[ "$NS" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || [[ "$NS" == *..* ]]; then
    err_json "INVALID_NS" "Namespace '$NS' is invalid: use one skill-name segment of letters, digits, '.', '_', '-' (no '/', backslash, or '..')."
  fi
}

# Idempotent: create the ns dir and seed v1 state.json if absent. Every command
# that reads/writes state calls this first — removes any NOT_INITIALIZED path.
_ensure_ns() {
  local ns="$1" sf seed ts
  sf=$(state_file "$ns")
  mkdir -p "$(ns_dir "$ns")"
  if [[ ! -f "$sf" ]]; then
    ts=$(now_iso)
    seed=$(jq -n --argjson sv "$SCHEMA_VERSION" --arg ns "$ns" --arg ts "$ts" \
      '{schemaVersion:$sv, ns:$ns, createdAt:$ts, updatedAt:$ts, checkpoints:{}}')
    write_json "$sf" "$seed"
  fi
}

# ------------------------------------------------------------------
# Event log + atomic state write
# ------------------------------------------------------------------

# Append one event line to events.jsonl. Built with jq so a caller event name or
# --data key containing quotes can't produce invalid JSONL; ts/type/correlation_id
# always win ($extra is the LEFT operand), so --data cannot spoof trail metadata.
log_event() {
  # $1 = ns, $2 = event type, $3 = optional JSON OBJECT of extra fields.
  # Requires CORRELATION_ID already resolved by the caller.
  local ns="$1" type="$2" extra="${3:-}"
  [[ -z "$extra" ]] && extra='{}'
  jq -cn --arg ts "$(now_iso)" --arg type "$type" --arg cid "$CORRELATION_ID" --argjson extra "$extra" \
    '$extra + {ts:$ts, type:$type, correlation_id:$cid}' >> "$(events_file "$ns")"
}

# atomic write idiom from cli/devcycle.sh write_state (canonical source)
write_json() {
  # $1 = target path, $2 = JSON content. Atomic via tmp+rename on same fs.
  local target="$1"
  local content="$2"
  local tmp
  tmp=$(mktemp "${target}.XXXXXX")
  chmod 600 "$tmp"
  printf '%s' "$content" | jq '.' > "$tmp"
  mv "$tmp" "$target"
}

# ------------------------------------------------------------------
# Config lookups (dotted keys via getpath(split(".")))
# ------------------------------------------------------------------

# Echo JSON value if present & non-null; return 0 when found, 1 otherwise.
_config_lookup() {
  local f="$1" k="$2"
  [[ -f "$f" ]] || return 1
  if jq -e --arg k "$k" 'getpath($k|split("."))!=null' "$f" >/dev/null 2>&1; then
    jq -c --arg k "$k" 'getpath($k|split("."))' "$f"
    return 0
  fi
  return 1
}

# Echo raw string value (jq -r) or empty; always returns 0. For observability URL.
_config_lookup_raw() {
  local f="$1" k="$2"
  [[ -f "$f" ]] || return 0
  jq -r --arg k "$k" 'getpath($k|split("."))//empty' "$f" 2>/dev/null || true
}

# ------------------------------------------------------------------
# Dry-run
# ------------------------------------------------------------------

_is_dryrun() { [[ -n "${HARNESS_DRY_RUN:-}" ]]; }

_dryrun_json() {
  # $1 = ns, $2 = wouldHave JSON object. Echoes correlationId when resolved,
  # mirroring the real envelope (init dry-run has no cycle, so omits it).
  local cid=""
  if [[ -n "$CORRELATION_ID" ]]; then
    cid=",\"correlationId\":$(jq -Rn --arg c "$CORRELATION_ID" '$c')"
  fi
  ok_json "\"ns\":\"$1\",\"dryRun\":true$cid,\"wouldHave\":$2"
}

# ------------------------------------------------------------------
# Redaction (copied card-hashing rule from cli/devcycle.sh _emit_observability_event)
# ------------------------------------------------------------------

_redact() {
  # Hash URL-like or long (>100 char) values; pass scalars through.
  local v="$1"
  if [[ "$v" == *"://"* || ${#v} -gt 100 ]]; then
    local checksum=(sha256sum)
    command -v sha256sum >/dev/null || checksum=(shasum -a 256)
    printf '%s' "$v" | "${checksum[@]}" 2>/dev/null | cut -c1-8 || printf 'hashed'
  else
    printf '%s' "$v"
  fi
}

# ------------------------------------------------------------------
# Correlation id (per-cycle; mints once, propagated to every event)
# ------------------------------------------------------------------

# Cunha um UUID v4. Prefere uuidgen; cai para /dev/urandom (od/tr/printf,
# todos POSIX) com os bits de versão (4) e variante (8-b) forçados.
_gen_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    local u; u=$(uuidgen | tr '[:upper:]' '[:lower:]')
    # Validate v4 — uuidgen is v4 on supported platforms, but trust-but-verify.
    if [[ "$u" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ]]; then
      printf '%s' "$u"; return
    fi
  fi
  local h
  h=$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')
  printf '%s-%s-4%s-%x%s-%s\n' \
    "${h:0:8}" "${h:8:4}" "${h:13:3}" \
    "$(( 0x${h:16:1} & 3 | 8 ))" "${h:17:3}" "${h:20:12}"
}

# Resolve o correlation_id do ciclo no global CORRELATION_ID.
# Precedência: flag (arg $1) -> $HARNESS_CORRELATION_ID -> novo UUID v4.
# Ids vindos de flag/env são aceitos verbatim (podem ser trace-ids externos).
resolve_correlation_id() {
  if [[ -n "${1:-}" ]]; then CORRELATION_ID="$1"
  elif [[ -n "${HARNESS_CORRELATION_ID:-}" ]]; then CORRELATION_ID="$HARNESS_CORRELATION_ID"
  else CORRELATION_ID="$(_gen_uuid)"; fi
}
# ------------------------------------------------------------------
# Commands
# ------------------------------------------------------------------

# mirror cli/devcycle.sh cmd_version
cmd_version() {
  ok_json "\"version\":\"$HARNESS_RUNTIME_VERSION\",\"apiVersion\":\"$API_VERSION\",\"schemaVersion\":$SCHEMA_VERSION"
}

cmd_init() {
  resolve_ns
  local ns="$NS" sf already="false"
  sf=$(state_file "$ns")
  [[ -f "$sf" ]] && already="true"

  if _is_dryrun; then
    _dryrun_json "$ns" "$(jq -cn --arg sd "$(ns_dir "$ns")" --arg cp "$(ns_config "$ns")" --argjson already "$already" \
      '{action:"init", already:$already, stateDir:$sd, configPath:$cp}')"
    return
  fi

  _ensure_ns "$ns"
  ok_json "\"ns\":\"$ns\",\"action\":\"init\",\"already\":$already,\"stateDir\":\"$(ns_dir "$ns")\",\"configPath\":\"$(ns_config "$ns")\""
}

cmd_status() {
  resolve_ns
  local ns="$NS" state
  # Read-only: never seed state (mirrors config get). Empty scoreboard if absent.
  local sf; sf=$(state_file "$ns")
  if [[ -f "$sf" ]]; then state=$(jq -c '.' "$sf"); else state="null"; fi
  ok_json "\"ns\":\"$ns\",\"state\":$state"
}

cmd_config() {
  local sub="${1:-}"
  case "$sub" in
    get) shift; cmd_config_get "$@" ;;
    "")  err_json "MISSING_ARG" "'harness-runtime config' requires a subcommand: get <key>." ;;
    *)   err_json "UNKNOWN_COMMAND" "Unknown config subcommand '$sub'. Try 'config get <key>'." ;;
  esac
}

cmd_config_get() {
  resolve_ns
  local ns="$NS" key="" has_default=0 default_val=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --default) _need_arg "$1" "$#"; has_default=1; default_val="$2"; shift 2 ;;
      --*) err_json "UNKNOWN_FLAG" "Unknown flag '$1' for 'config get'." ;;
      *) if [[ -z "$key" ]]; then key="$1"; shift; else err_json "MISSING_ARG" "'config get' takes a single <key>."; fi ;;
    esac
  done
  [[ -z "$key" ]] && err_json "MISSING_ARG" "'harness-runtime config get <key>' requires a key."

  local keyenv envvar envval value="" source=""
  keyenv=$(printf '%s' "$key" | tr 'a-z.-' 'A-Z__')
  envvar="HARNESS_${keyenv}"
  envval="${!envvar:-}"

  if [[ -n "$envval" ]]; then
    value=$(jq -Rn --arg s "$envval" '$s'); source="env"
  elif value=$(_config_lookup "$(ns_config "$ns")" "$key"); then
    source="ns-config"
  elif value=$(_config_lookup "$(shared_config)" "$key"); then
    source="shared-config"
  elif [[ "$has_default" -eq 1 ]]; then
    value=$(jq -Rn --arg s "$default_val" '$s'); source="default"
  else
    err_json "CONFIG_KEY_MISSING" "No value for '$key'. Set $envvar, add it to $(ns_config "$ns"), or pass --default."
  fi

  ok_json "\"ns\":\"$ns\",\"key\":$(jq -Rn --arg s "$key" '$s'),\"value\":$value,\"source\":\"$source\""
}

cmd_audit() {
  resolve_ns
  local ns="$NS" event="" data="" cid_flag=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --correlation-id) _need_arg "$1" "$#"; cid_flag="$2"; shift 2 ;;
      --data) _need_arg "$1" "$#"; data="$2"; shift 2 ;;
      --*) err_json "UNKNOWN_FLAG" "Unknown flag '$1' for 'audit'." ;;
      *) if [[ -z "$event" ]]; then event="$1"; shift; else err_json "MISSING_ARG" "'audit' takes a single <event-type>."; fi ;;
    esac
  done
  [[ -z "$event" ]] && err_json "MISSING_ARG" "'harness-runtime audit <event-type>' requires an event type."
  if [[ -n "$data" ]] && ! printf '%s' "$data" | jq -e 'type=="object"' >/dev/null 2>&1; then
    err_json "MISSING_ARG" "--data must be a JSON object, e.g. --data '{\"key\":\"value\"}'."
  fi
  resolve_correlation_id "$cid_flag"

  local dataj="$data"; [[ -z "$dataj" ]] && dataj="{}"

  if _is_dryrun; then
    local wline
    wline=$(jq -cn --arg ts "$(now_iso)" --arg type "$event" --arg cid "$CORRELATION_ID" --argjson data "$dataj" '$data + {ts:$ts,type:$type,correlation_id:$cid}')
    _dryrun_json "$ns" "$(jq -cn --argjson append "$wline" '{append:$append}')"
    return
  fi

  _ensure_ns "$ns"
  log_event "$ns" "$event" "$dataj"
  ok_json "\"ns\":\"$ns\",\"event\":$(jq -Rn --arg s "$event" '$s'),\"recorded\":true,\"correlationId\":$(jq -Rn --arg c "$CORRELATION_ID" '$c')"
}

# emit: external best-effort signal. Redaction is STRUCTURAL — there is no
# free-text channel; only repeated --field k=v scalar pairs, URL-like / long
# values hashed. Fail-open: stays ok:true / exit 0 even when curl fails.
cmd_emit() {
  resolve_ns
  local ns="$NS" event="" cid_flag=""
  local fields_k=() fields_v=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --correlation-id) _need_arg "$1" "$#"; cid_flag="$2"; shift 2 ;;
      --field)
        _need_arg "$1" "$#"
        local pair="$2"; shift 2
        [[ "$pair" == *=* ]] || err_json "MISSING_ARG" "--field expects 'key=value', got '$pair'."
        fields_k+=("${pair%%=*}")
        fields_v+=("${pair#*=}")
        ;;
      --*) err_json "UNKNOWN_FLAG" "Unknown flag '$1' for 'emit'." ;;
      *) if [[ -z "$event" ]]; then event="$1"; shift; else err_json "MISSING_ARG" "'emit' takes a single <event-type>."; fi ;;
    esac
  done
  [[ -z "$event" ]] && err_json "MISSING_ARG" "'harness-runtime emit <event-type>' requires an event type."
  resolve_correlation_id "$cid_flag"

  local url="${HARNESS_OBSERVABILITY_URL:-}"
  if [[ -z "$url" ]]; then url=$(_config_lookup_raw "$(ns_config "$ns")" "observability.url"); fi
  if [[ -z "$url" ]]; then url=$(_config_lookup_raw "$(shared_config)" "observability.url"); fi

  local payload extra_fields="{}"
  payload=$(jq -cn --arg source harness --arg ns "$ns" --arg event "$event" --arg ts "$(now_iso)" --arg cid "$CORRELATION_ID" \
    '{source:$source, ns:$ns, event:$event, ts:$ts, correlation_id:$cid}')
  local i n="${#fields_k[@]}"
  for ((i=0; i<n; i++)); do
    local red; red=$(_redact "${fields_v[$i]}")
    extra_fields=$(printf '%s' "$extra_fields" | jq -c --arg k "${fields_k[$i]}" --arg v "$red" '. + {($k):$v}')
  done
  # Base metadata (source/ns/event/ts/correlation_id) wins — caller --field can never spoof it.
  payload=$(printf '%s' "$payload" | jq -c --argjson e "$extra_fields" '$e + .')

  local urlstate="none"; [[ -n "$url" ]] && urlstate="configured"

  if _is_dryrun; then
    # Hermetic redaction-verification path: no network, payload is what WOULD be sent.
    _dryrun_json "$ns" "$(jq -cn --arg url "$urlstate" --argjson sent "$payload" '{url:$url, sent:$sent}')"
    return
  fi

  if [[ -z "$url" ]]; then
    ok_json "\"ns\":\"$ns\",\"event\":$(jq -Rn --arg s "$event" '$s'),\"emitted\":false,\"url\":\"none\",\"correlationId\":$(jq -Rn --arg c "$CORRELATION_ID" '$c')"
    return
  fi

  # copied from cli/devcycle.sh _emit_observability_event (canonical source): fail-open POST
  curl -s -X POST "$url" \
    -H "Content-Type: application/json" \
    -d "$payload" \
    --max-time 2 --connect-timeout 1 \
    >/dev/null 2>&1 || true
  ok_json "\"ns\":\"$ns\",\"event\":$(jq -Rn --arg s "$event" '$s'),\"emitted\":true,\"url\":\"configured\",\"sent\":$payload,\"correlationId\":$(jq -Rn --arg c "$CORRELATION_ID" '$c')"
}

# checkpoint: the generic, order-free evidence arbiter (devcycle gate pass,
# without the fixed gate order). Missing evidence is an ok:false hard stop.
cmd_checkpoint() {
  resolve_ns
  local ns="$NS" name="" evidence="" note="" have_evidence=0 cid_flag=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --correlation-id) _need_arg "$1" "$#"; cid_flag="$2"; shift 2 ;;
      --evidence) _need_arg "$1" "$#"; evidence="$2"; have_evidence=1; shift 2 ;;
      --note)     _need_arg "$1" "$#"; note="$2"; shift 2 ;;
      --*) err_json "UNKNOWN_FLAG" "Unknown flag '$1' for 'checkpoint'." ;;
      *) if [[ -z "$name" ]]; then name="$1"; shift; else err_json "MISSING_ARG" "'checkpoint' takes a single <name>."; fi ;;
    esac
  done
  [[ -z "$name" ]] && err_json "MISSING_ARG" "'harness-runtime checkpoint <name>' requires a name."
  if [[ "$have_evidence" -eq 0 || -z "$evidence" ]]; then
    # mirror cli/devcycle.sh gate_pass MISSING_EVIDENCE hard-stop
    local name_json; name_json=$(jq -cRn --arg s "$name" '$s')
    err_json "MISSING_EVIDENCE" "'harness-runtime checkpoint $name' requires --evidence <path|url|note>." "\"ns\":\"$ns\",\"checkpoint\":$name_json"
  fi
  resolve_correlation_id "$cid_flag"

  local ts; ts=$(now_iso)
  local note_json="null"
  [[ -n "$note" ]] && note_json=$(jq -Rn --arg s "$note" '$s')
  local ev_json; ev_json=$(jq -cRn --arg s "$evidence" '[$s]')

  if _is_dryrun; then
    _dryrun_json "$ns" "$(jq -cn --arg n "$name" --argjson ev "$ev_json" --argjson note "$note_json" --arg ts "$ts" --arg actor "$ACTOR" --arg cid "$CORRELATION_ID" \
      '{checkpoint:{name:$n, evidence:$ev, note:$note, ts:$ts, actor:$actor, correlation_id:$cid}}')"
    return
  fi

  _ensure_ns "$ns"
  local state new
  state=$(cat "$(state_file "$ns")")
  new=$(printf '%s' "$state" | jq \
    --arg n "$name" --argjson ev "$ev_json" --argjson note "$note_json" --arg ts "$ts" --arg actor "$ACTOR" \
    '.checkpoints[$n]={evidence:$ev, note:$note, ts:$ts, actor:$actor} | .updatedAt=$ts')
  write_json "$(state_file "$ns")" "$new"

  # Local trail is authoritative and may hold evidence; external emit carries none.
  # log_event stamps the same CORRELATION_ID; the nested emit gets it via flag
  # (highest precedence) so both legs of one cycle share one id.
  log_event "$ns" "checkpoint.pass" "$(jq -cn --arg c "$name" '{checkpoint:$c, hasEvidence:true}')"
  cmd_emit "checkpoint" --field "name=$name" --correlation-id "$CORRELATION_ID" >/dev/null 2>&1 || true

  ok_json "\"ns\":\"$ns\",\"checkpoint\":$(jq -Rn --arg s "$name" '$s'),\"evidence\":$ev_json,\"note\":$note_json,\"ts\":\"$ts\",\"correlationId\":$(jq -Rn --arg c "$CORRELATION_ID" '$c')"
}

cmd_help() {
  cat <<'EOF'
harness-runtime — shared CLI giving skills the 6 harness conventions as primitives.

Usage: harness-runtime [--ns <skill>] <command> [args]

Commands:
  version                              Print version + API/schema version (JSON)
  init                                 Create state dir + seed state.json for the ns
  config get <key> [--default <v>]     Resolve a config value (env -> ns -> shared -> default)
  audit <event> [--data <json>]        Append one line to the ns events.jsonl audit trail
  emit <event> [--field k=v]...        Best-effort, redacted observability signal (fail-open)
  checkpoint <name> --evidence <e>     Record an evidence-bearing checkpoint (--note optional)
  status                               Print the ns scoreboard (state.json) as JSON
  help                                 This message

Namespace (required for all but version/help):
  --ns <skill>     or     env HARNESS_NS

Dry-run:
  Set HARNESS_DRY_RUN=1 so every mutating command reports what it WOULD do, no writes.

Correlation:
  audit/emit/checkpoint take --correlation-id <id>; else $HARNESS_CORRELATION_ID; else a minted UUID v4.
  Stamped on every event line + emit payload; echoed as correlationId in the envelope. Redaction-exempt.

Output:
  stdout = JSON envelope { _apiVersion, ok, ... }   (help excepted)
  stderr = human hints
  exit   = 0 on ok, 1 on error
EOF
}

# ------------------------------------------------------------------
# Arg parsing (mirror cli/devcycle.sh: strip global --ns, then dispatch)
# ------------------------------------------------------------------

POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ns) _need_arg "$1" "$#"; NS_OVERRIDE="$2"; shift 2 ;;
    -h|--help) cmd_help; exit 0 ;;
    -V|--version) cmd_version; exit 0 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
set -- ${POSITIONAL[@]+"${POSITIONAL[@]}"}

CMD="${1:-help}"
shift || true

case "$CMD" in
  version|--version|-V) cmd_version ;;
  init)        cmd_init "$@" ;;
  status)      cmd_status "$@" ;;
  config)      cmd_config "$@" ;;
  audit)       cmd_audit "$@" ;;
  emit)        cmd_emit "$@" ;;
  checkpoint)  cmd_checkpoint "$@" ;;
  help|--help|-h) cmd_help ;;
  *) err_json "UNKNOWN_COMMAND" "Unknown command '$CMD'. Run 'harness-runtime help'." ;;
esac
