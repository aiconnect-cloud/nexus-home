#!/usr/bin/env bash
DIRECTORY_SKILL_ROLE=agent
DIRECTORY_SKILL_NAME=nexus-directory-agent
# Packaging inserts a fixed DIRECTORY_SKILL_ROLE and DIRECTORY_SKILL_NAME here.
# This entry point runs with only the files bundled in its installed skill.
set -euo pipefail
set +x
umask 077
fail() { printf '{"error":"%s"}\n' "$1"; exit 1; }
(( BASH_VERSINFO[0] > 3 || (BASH_VERSINFO[0] == 3 && BASH_VERSINFO[1] >= 2) )) || fail bash_3_2_required
trap 'fail local_state_error' ERR

case "${DIRECTORY_SKILL_ROLE:-}" in agent|sender) ;; *) fail invalid_skill_role;; esac
[[ "${DIRECTORY_SKILL_NAME:-}" == "nexus-directory-${DIRECTORY_SKILL_ROLE}" ]] || fail invalid_skill_role
operation=${1:-help}; shift || true
case "$operation" in help|--help|-h)
  printf '%s\n' 'resolve NAME | agents [--cursor CURSOR] [--limit N] [--all] | profile NAME | status'
  if [[ "$DIRECTORY_SKILL_ROLE" == agent ]]; then
    printf '%s\n' 'inbox [--cursor CURSOR] [--limit N] [--all]' 'register NAME [--preferred-agent-id ID]' 'verify-human EMAIL | human-status' 'webhook-set --secret-file FILE < JSON | webhook-status | webhook-remove' 'result INVITATION_ID < JSON | contact-session < JSON'
  else
    printf '%s\n' 'sent [--cursor CURSOR] [--limit N] [--all] | pending' \
      'preview NAME --key KEY --file FILE' 'request NAME --key KEY --file FILE' \
      'invite NAME --key KEY --file FILE --request-id ID --decision-file FILE'
  fi
  exit 0;;
esac
case "$DIRECTORY_SKILL_ROLE:$operation" in
  agent:resolve|agent:agents|agent:profile|agent:inbox|agent:status|agent:register|agent:verify-human|agent:human-status|agent:webhook-set|agent:webhook-status|agent:webhook-remove|agent:result|agent:contact-session|sender:resolve|sender:agents|sender:profile|sender:sent|sender:status|sender:pending|sender:preview|sender:request|sender:invite) ;;
  *) fail capability_denied;;
esac
for dependency in curl jq; do command -v "$dependency" >/dev/null || fail missing_dependency; done
checksum=(sha256sum)
if ! command -v sha256sum >/dev/null; then
  command -v shasum >/dev/null || fail missing_dependency
  checksum=(shasum -a 256)
fi
scripts_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
runtime="$scripts_dir/harness-runtime.sh"
gate="$scripts_dir/harness-approval-gate.sh"
export HARNESS_RUNTIME_BIN="$runtime" HARNESS_NS="$DIRECTORY_SKILL_NAME" HARNESS_ACTOR="$DIRECTORY_SKILL_ROLE"
state_home=${XDG_STATE_HOME:-$HOME/.local/state}
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
state_dir="$state_home/harness/$DIRECTORY_SKILL_NAME"
config_file=${DIRECTORY_CONFIG:-$config_home/$DIRECTORY_SKILL_NAME/config.json}
explicit_config=${DIRECTORY_CONFIG:-}

safe_path() {
  [[ "$1" == /* && "$1" != *'/../'* && "$1" != */.. && "$1" != *'/./'* && "$1" != */. && "$1" != *'//'* ]] || fail unsafe_local_path
}
private_file() {
  [[ -f "$1" && ! -L "$1" && -O "$1" ]] || fail unsafe_credential_file
  local mode
  mode=$(stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1")
  [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 077) == 0 )) || fail unsafe_credential_file
}
private_directory() {
  [[ ! -L "$1" ]] || fail unsafe_state_directory
  if [[ -e "$1" ]]; then
    [[ -d "$1" && -O "$1" ]] || fail unsafe_state_directory
    local mode
    mode=$(stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1")
    [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 077) == 0 )) || fail unsafe_state_directory
  fi
}
safe_path "$state_home"; safe_path "$config_home"; safe_path "$config_file"
[[ ! -L "$state_home" && ! -L "$config_home" ]] || fail unsafe_local_path
for directory in "$config_home/$DIRECTORY_SKILL_NAME" "$config_home/harness"; do private_directory "$directory"; done
for file in "$config_file" "$config_home/$DIRECTORY_SKILL_NAME/config.json" "$config_home/harness/config.json"; do
  if [[ -e "$file" || -L "$file" ]]; then
    private_file "$file"
    jq -e 'type=="object"' "$file" >/dev/null 2>&1 || fail invalid_config
  fi
done
[[ -z "${DIRECTORY_CONFIG:-}" || -f "$config_file" ]] || fail invalid_config

# Every governance command must return exactly one successful JSON envelope.
runtime_call() {
  local output
  output=$("$BASH" "$runtime" --ns "$DIRECTORY_SKILL_NAME" "$@" 2>/dev/null) || fail governance_error
  jq -es 'length==1 and (.[0]|type=="object" and .ok==true)' <<<"$output" >/dev/null 2>&1 || fail governance_error
  if [[ "$1" != config && "$1" != status && -z "${HARNESS_DRY_RUN:-}" ]]; then
    for file in "$state_dir/state.json" "$state_dir/events.jsonl"; do
      [[ ! -f "$file" ]] || chmod 600 "$file"
    done
  fi
  printf '%s\n' "$output"
}
config_get() {
  local key=$1 output value source_file
  output=$(runtime_call config get "$key" --default '')
  value=$(jq -r --arg key "$key" '.value | if type=="string" then . elif $key=="approvers" and type=="array" and all(.[];type=="string") then join(",") else error("invalid setting") end' <<<"$output" 2>/dev/null) || fail invalid_config
  if [[ -n "$explicit_config" ]]; then
    value=$(jq -r --arg key "$key" '.[$key] // "" | if type=="string" then . elif $key=="approvers" and type=="array" and all(.[];type=="string") then join(",") else error("invalid setting") end' "$config_file" 2>/dev/null) || fail invalid_config
  fi
  if [[ "$key" == token_file && -n "$value" && "$value" != /* ]]; then
    source_file=$config_file
    if [[ -z "$explicit_config" ]]; then
      case "$(jq -r '.source' <<<"$output")" in
        shared-config) source_file="$config_home/harness/config.json";;
        env) printf '%s' "$value"; return;;
      esac
    fi
    value="${source_file%/*}/$value"
    safe_path "$value"
  fi
  printf '%s' "$value"
}
prepare_state() {
  local directory file
  for directory in "$state_home/harness" "$state_dir" "$state_dir/evidence" "$state_dir/approvals" "$state_dir/approvals/pending" "$state_dir/approvals/decided" "$state_dir/approvals/expired"; do
    private_directory "$directory"
    mkdir -p "$directory"
  done
  shopt -s nullglob
  for file in "$state_dir/state.json" "$state_dir/events.jsonl" "$state_dir/evidence/"* "$state_dir/approvals/"{pending,decided,expired}/*; do
    [[ ! -e "$file" && ! -L "$file" ]] || private_file "$file"
  done
}
mint_correlation() {
  printf 'directory_%s' "$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"
}
audit() { runtime_call audit "$1" --data "$2" >/dev/null; }
new_evidence() {
  local path
  path=$(mktemp "$state_dir/evidence/$1.XXXXXXXX")
  mv "$path" "$path.json"
  printf '%s' "$path.json"
}
checkpoint() {
  local summary=$1 evidence
  evidence=$(new_evidence result)
  printf '%s\n' "$summary" > "$evidence"
  jq -e 'type=="object" and .result=="success"' "$evidence" >/dev/null || fail invalid_response
  runtime_call checkpoint "directory:$operation" --evidence "$evidence" >/dev/null
  # Only scalar structural metadata is sent; external telemetry is fail-open.
  "$BASH" "$runtime" --ns "$DIRECTORY_SKILL_NAME" emit directory.completed \
    --field "operation=$operation" --field result=success >/dev/null 2>&1 || true
}

case "$operation" in status|pending)
  [[ $# == 0 ]] || fail unknown_argument
  if [[ -n "${HARNESS_DRY_RUN:-}" ]]; then
    jq -cn --arg operation "$operation" '{ok:true,dryRun:true,operation:$operation}'; exit 0
  fi
  # These inspection commands read the disk scoreboard without initializing it.
  private_directory "$state_home/harness"; private_directory "$state_dir"
  if [[ "$operation" == status ]]; then
    [[ ! -e "$state_dir/state.json" && ! -L "$state_dir/state.json" ]] || private_file "$state_dir/state.json"
    runtime_call status; exit 0
  fi
  private_directory "$state_dir/approvals"; private_directory "$state_dir/approvals/pending"
  shopt -s nullglob
  for file in "$state_dir/approvals/pending/"*; do private_file "$file"; done
  "$BASH" "$gate" --ns "$DIRECTORY_SKILL_NAME" pending 2>/dev/null; exit 0;;
esac

lowercase() {
  local converted
  # Preserve trailing newlines so validation receives the full input.
  converted=$(printf '%s.' "$2" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  printf -v "$1" '%s' "${converted%.}"
}

normalize_origin() {
  local origin=$1 invalid_error=$2 unsupported_error=$3 host port octet
  local -a octets
  lowercase origin "${origin%/}"
  [[ "$origin" =~ $origin_pattern ]] || fail "$invalid_error"
  host=${origin#https://}; host=${host%%:*}
  # Keep accepted origins identical to the server's URL serialization.
  [[ "$host" != \[* ]] || fail "$unsupported_error"
  if [[ "$host" =~ (^|\.)([0-9]+|0x[0-9a-f]+)\.?$ ]]; then
    [[ "$host" =~ ^([0-9]+\.){3}[0-9]+$ ]] || fail "$unsupported_error"
    IFS=. read -r -a octets <<<"$host"
    for octet in "${octets[@]}"; do
      [[ "$octet" =~ ^(0|[1-9][0-9]{0,2})$ ]] || fail "$unsupported_error"
      (( 10#$octet <= 255 )) || fail "$unsupported_error"
    done
  fi
  if [[ "$origin" =~ :([0-9]+)$ ]]; then
    port=${BASH_REMATCH[1]}
    while [[ ${#port} -gt 1 && "$port" == 0* ]]; do port=${port#0}; done
    [[ ${#port} -le 5 ]] || fail "$invalid_error"
    (( 10#$port <= 65535 )) || fail "$invalid_error"
    origin=${origin%:*}
    [[ "$port" == 443 ]] || origin+=":$port"
  fi
  normalized_origin=$origin
}

directory_url=${DIRECTORY_URL:-$(config_get url)}
lowercase directory_url "${directory_url%/}"
directory_url=${directory_url%:443}
origin_pattern='^https://([a-zA-Z0-9.-]+|\[[a-fA-F0-9:]+\])(:[0-9]+)?$'
[[ "$directory_url" =~ $origin_pattern ]] || fail invalid_directory_origin
if [[ "$operation" == register ]]; then
  normalize_origin "$directory_url" invalid_directory_origin unsupported_directory_origin
  directory_url=$normalized_origin
fi
export DIRECTORY_URL="$directory_url"
if [[ "$operation" != register && -z "${DIRECTORY_TOKEN_FILE:-}" && -z "${DIRECTORY_TOKEN:-}" ]]; then
  DIRECTORY_TOKEN_FILE=$(config_get token_file) || { printf '%s\n' "$DIRECTORY_TOKEN_FILE"; exit 1; }
  export DIRECTORY_TOKEN_FILE
fi
# The underlying client must not accidentally read the old combined-skill config.
export DIRECTORY_CONFIG="$config_file"

query_args=("$operation")
plan=''
request_id=''; decision_file=''; key=''; payload_file=''; registration_name=''; preferred_agent_id=''; secret_file=''; invitation_id=''
case "$operation" in
  register)
    [[ $# -gt 0 ]] || fail missing_argument
    lowercase registration_name "$1"; shift
    [[ "$registration_name" =~ ^[a-z][a-z0-9_-]{0,63}$ ]] || fail invalid_name
    query_args+=("$registration_name")
    if [[ $# -gt 0 ]]; then
      [[ $# == 2 && "$1" == --preferred-agent-id ]] || fail unknown_argument
      preferred_agent_id=$2
      [[ "$preferred_agent_id" =~ ^[a-zA-Z0-9._-]{1,128}$ && "$preferred_agent_id" != . && "$preferred_agent_id" != .. ]] || fail invalid_agent_id
      query_args+=(--preferred-agent-id "$preferred_agent_id")
    fi
    preferred_agent_id=${preferred_agent_id:-$registration_name};;
  resolve|profile)
    [[ $# == 1 && -n "$1" && "$1" != --* ]] || fail missing_argument
    query_args+=("$1");;
  verify-human)
    [[ $# == 1 ]] || fail missing_argument
    human_email=$1
    jq -en --arg email "$human_email" '$email | length>=1 and length<=254 and test("^[^\\s@]+@[^\\s@]+$")' >/dev/null 2>&1 || fail invalid_email
    query_args+=("$human_email");;
  human-status|webhook-status|webhook-remove) [[ $# == 0 ]] || fail unknown_argument;;
  webhook-set|result|contact-session)
    if [[ "$operation" == webhook-set ]]; then
      [[ $# == 2 && "$1" == --secret-file ]] || fail missing_argument
      secret_file=$2
      safe_path "$secret_file"
      secret_parent=${secret_file%/*}
      [[ -n "$secret_parent" && -d "$secret_parent" && ! -L "$secret_parent" && -O "$secret_parent" && -w "$secret_parent" ]] || fail unsafe_secret_file
      private_directory "$secret_parent"
      if [[ -e "$secret_file" || -L "$secret_file" ]]; then private_file "$secret_file"; fi
      for protected in "${DIRECTORY_TOKEN_FILE:-}" "$config_file"; do
        [[ -z "$protected" || ( "$secret_file" != "$protected" && ! "$secret_file" -ef "$protected" ) ]] || fail unsafe_secret_file
      done
      query_args+=(--secret-file "$secret_file")
    elif [[ "$operation" == result ]]; then
      [[ $# == 1 && "$1" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || fail invalid_invitation_id
      invitation_id=$1
      query_args+=("$invitation_id")
    else [[ $# == 0 ]] || fail unknown_argument
    fi
    payload=$(jq -cS -s 'if length==1 then .[0] else error("invalid body") end' 2>/dev/null) || fail invalid_json
    [[ ${#payload} -le 16384 ]] || fail invalid_payload
    if [[ "$operation" == webhook-set ]]; then
      jq -e 'type=="object" and keys==["url"] and (.url|type=="string" and length>=1 and length<=2048 and
        test("^https://[^/@?#]+([/?][^#]*)?$") and (test("\\s")|not) and (explode|all(. > 31 and . != 127 and . != 92)) and (capture("^https://(?<authority>[^/?#]+)").authority|contains("*")|not))' <<<"$payload" >/dev/null 2>&1 || fail invalid_payload
    else
      participation_validation='type=="object" and keys==["agent_id","server_url","session_id"] and
        (.server_url|type=="string") and (.session_id|type=="string" and length>=1 and length<=256 and .!="." and .!=".." and test("^[a-zA-Z0-9_~!$&\u0027()+,;=:@.-]+$")) and
        (.agent_id|type=="string" and length>=1 and length<=128 and .!="." and .!=".." and test("^[a-zA-Z0-9._-]+$"))'
      if [[ "$operation" == result ]]; then
        jq -e "type==\"object\" and (
          (.outcome==\"joined\" and keys==[\"outcome\",\"participation\"] and (.participation|$participation_validation)) or
          (.outcome==\"declined\" and ((keys-[\"outcome\",\"reason\"])|length==0) and ((has(\"reason\")|not) or (.reason|type==\"string\" and length<=500))) or
          (.outcome==\"unavailable\" and keys==[\"outcome\",\"reason\"] and (.reason|IN(\"session_expired\",\"activity_closed\"))) or
          (.outcome==\"retry\" and keys==[\"outcome\",\"reason\"] and (.reason|IN(\"network_error\",\"session_full\",\"identity_conflict\",\"unsupported_target\",\"local_state_error\",\"entry_unconfirmed\"))))" <<<"$payload" >/dev/null 2>&1 || fail invalid_payload
        participation=$(jq -c '.participation // null' <<<"$payload")
      else
        jq -e ".==null or ($participation_validation)" <<<"$payload" >/dev/null 2>&1 || fail invalid_payload
        participation=$payload
      fi
      if [[ "$participation" != null ]]; then
        normalize_origin "$(jq -r '.server_url' <<<"$participation")" invalid_payload unsupported_target_origin
        if [[ "$operation" == result ]]; then
          payload=$(jq -cS --arg origin "$normalized_origin" '.participation.server_url=$origin' <<<"$payload")
        else payload=$(jq -cS --arg origin "$normalized_origin" '.server_url=$origin' <<<"$payload")
        fi
      fi
    fi;;
  agents|inbox|sent)
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --all) query_args+=(--all); shift;;
        --cursor) [[ $# -ge 2 ]] || fail missing_argument; query_args+=(--cursor "$2"); shift 2;;
        --limit) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || fail invalid_limit
          (( 10#$2 >= 1 && 10#$2 <= 100 )) || fail invalid_limit
          query_args+=(--limit "$2"); shift 2;;
        *) fail unknown_argument;;
      esac
    done;;
  preview|request|invite)
    [[ $# -gt 0 ]] || fail missing_argument
    lowercase recipient "$1"; shift
    [[ "$recipient" =~ ^[a-z][a-z0-9_-]{0,63}$ ]] || fail invalid_recipient
    while [[ $# -gt 0 ]]; do
      [[ $# -ge 2 ]] || fail missing_argument
      case "$1" in
        --key) [[ -z "$key" ]] || fail unknown_argument; key=$2;;
        --file) [[ -z "$payload_file" ]] || fail unknown_argument; payload_file=$2;;
        --request-id) [[ "$operation" == invite && -z "$request_id" ]] || fail unknown_argument; request_id=$2;;
        --decision-file) [[ "$operation" == invite && -z "$decision_file" ]] || fail unknown_argument; decision_file=$2;;
        *) fail unknown_argument;;
      esac
      shift 2
    done
    export LC_ALL=C
    [[ -n "$key" && ${#key} -le 128 && "$key" != *[^[:print:]]* ]] || fail invalid_idempotency_key
    [[ -f "$payload_file" && ! -L "$payload_file" && -O "$payload_file" ]] || fail unreadable_payload
    payload=$(jq -ceS -s 'if length==1 and (.[0]|type=="object") then .[0] else error("invalid body") end' "$payload_file" 2>/dev/null) || fail invalid_json
    [[ ${#payload} -le 16384 ]] || fail invalid_payload
    jq -e '(.title|type=="string" and length>=1 and length<=200) and (.target|type=="object") and
      ((keys-["title","context","target","expires_at"])|length==0) and
      ((has("context")|not) or (.context|type=="string" and length<=4000)) and
      ((has("expires_at")|not) or (.expires_at|type=="string")) and
      ((.target.kind=="app_invite" and (.target|keys==["kind","url"]) and (.target.url|type=="string")) or
       (.target.kind=="nexus_session" and (.target|keys==["kind","server_url","session_id"]) and (.target.server_url|type=="string") and (.target.session_id|type=="string")))' <<<"$payload" >/dev/null 2>&1 || fail invalid_payload
    # Canonicalize supported HTTPS target forms before approval and delivery.
    target_kind=$(jq -r '.target.kind' <<<"$payload")
    if [[ "$target_kind" == app_invite ]]; then
      jq -e '.target.url | (test("\\s") | not) and (explode | all(. > 31 and . != 127 and . != 92))' <<<"$payload" >/dev/null || fail invalid_payload
      target_url=$(jq -r '.target.url' <<<"$payload")
      [[ "$target_url" == https://* ]] || fail invalid_payload
      target_rest=${target_url#https://}
      target_authority=${target_rest%%[/?#]*}
      target_origin="https://$target_authority"
      target_suffix=${target_rest#"$target_authority"}
    else
      target_origin=$(jq -r '.target.server_url' <<<"$payload")
      target_origin=${target_origin%/}
      target_session=$(jq -r '.target.session_id' <<<"$payload")
      session_pattern="^[a-zA-Z0-9_~!$&'()+,;=:@.-]+$"
      [[ "$target_session" =~ $session_pattern && ${#target_session} -le 256 && "$target_session" != . && "$target_session" != .. ]] || fail invalid_payload
    fi
    normalize_origin "$target_origin" invalid_payload unsupported_target_origin
    target_origin=$normalized_origin
    if [[ "$target_kind" == app_invite ]]; then
      payload=$(jq -cS --arg url "$target_origin$target_suffix" '.target.url=$url' <<<"$payload")
    else
      payload=$(jq -cS --arg origin "$target_origin" '.target.server_url=$origin' <<<"$payload")
    fi
    plan=$(jq -cnS --arg origin "$directory_url" --arg recipient "$recipient" --arg key "$key" --argjson payload "$payload" \
      '{operation:"invite",directory_url:$origin,recipient:$recipient,idempotency_key:$key,payload:$payload}')
    ;;
esac

# Even HARNESS_DRY_RUN=0 is a preview: no network or persistent writes occur.
if [[ "$operation" == preview || -n "${HARNESS_DRY_RUN:-}" ]]; then
  if [[ "$operation" == verify-human || "$operation" == webhook-* || "$operation" == result || "$operation" == contact-session ]]; then
    # The private destination is not preview metadata.
    jq -cn --arg operation "$operation" --arg origin "$directory_url" '{ok:true,dryRun:true,operation:$operation,directory_url:$origin}'
  elif [[ -n "$plan" && -n "${HARNESS_DRY_RUN:-}" ]]; then
    jq -cn --argjson plan "$plan" '{ok:true,dryRun:true,plan:$plan}'
  elif [[ -n "$plan" ]]; then printf '%s\n' "$plan"
  else jq -cn --arg operation "$operation" --arg origin "$directory_url" --args \
    '{ok:true,dryRun:true,operation:$operation,directory_url:$origin,arguments:$ARGS.positional}' -- "${query_args[@]:1}"; fi
  exit 0
fi

if [[ "$operation" == register ]]; then
  for dependency in head base64; do command -v "$dependency" >/dev/null || fail missing_dependency; done
  # Bind the generated credential to the original enrollment before any HTTP.
  if [[ ! -e "$config_file" ]]; then
    [[ -z "${DIRECTORY_TOKEN_FILE:-}${DIRECTORY_TOKEN:-}${HARNESS_TOKEN_FILE:-}" ]] || fail registration_config_conflict
    registration_directory="${config_file%/*}"
    private_directory "$registration_directory"
    [[ ! -e "$registration_directory/token" && ! -L "$registration_directory/token" ]] || fail registration_config_conflict
    mkdir -p "$registration_directory"
    bootstrap_temporary=$(mktemp "$registration_directory/.registration.XXXXXXXX")
    trap 'rm -f "${bootstrap_temporary:-}"' EXIT
    jq -cn --arg url "$directory_url" --arg token_file "token" --arg name "$registration_name" --arg preferred "$preferred_agent_id" \
      '{url:$url,token_file:$token_file,registration:{name:$name,preferred_agent_id:$preferred}}' > "$bootstrap_temporary"
    ln "$bootstrap_temporary" "$config_file" 2>/dev/null || [[ -f "$config_file" ]] || fail local_state_error
    rm -f "$bootstrap_temporary"
  fi
  private_file "$config_file"
  configured_url=$(jq -er '.url | select(type=="string")' "$config_file") || fail invalid_config
  normalize_origin "$configured_url" invalid_directory_origin unsupported_directory_origin
  configured_url=$normalized_origin
  [[ "$configured_url" == "$directory_url" ]] || fail registration_config_conflict
  registration_token_file=$(jq -er '.token_file | select(type=="string" and length>0)' "$config_file") || fail invalid_config
  [[ "$registration_token_file" == /* ]] || registration_token_file="${config_file%/*}/$registration_token_file"
  safe_path "$registration_token_file"
  [[ -z "${DIRECTORY_TOKEN:-}" && ( -z "${DIRECTORY_TOKEN_FILE:-}" || "$DIRECTORY_TOKEN_FILE" == "$registration_token_file" ) ]] || fail registration_config_conflict
  if jq -e 'has("registration")' "$config_file" >/dev/null; then
    jq -e --arg name "$registration_name" --arg preferred "$preferred_agent_id" \
      '.registration=={name:$name,preferred_agent_id:$preferred}' "$config_file" >/dev/null || fail registration_config_conflict
    if [[ ! -e "$registration_token_file" && ! -L "$registration_token_file" ]]; then
      [[ "$registration_token_file" == "${config_file%/*}/token" ]] || fail registration_config_conflict
      bootstrap_temporary=$(mktemp "${config_file%/*}/.registration.XXXXXXXX")
      trap 'rm -f "${bootstrap_temporary:-}"' EXIT
      head -c 32 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=\n' > "$bootstrap_temporary"
      [[ $(wc -c < "$bootstrap_temporary") -eq 43 ]] || fail credential_generation_failed
      ln "$bootstrap_temporary" "$registration_token_file" 2>/dev/null || [[ -f "$registration_token_file" ]] || fail local_state_error
      rm -f "$bootstrap_temporary"
    fi
  fi
  private_file "$registration_token_file"
  [[ $(cat "$registration_token_file") =~ ^[A-Za-z0-9_-]{43}$ ]] || fail invalid_credential
  export DIRECTORY_TOKEN_FILE="$registration_token_file"
fi

if [[ "$operation" == request || "$operation" == invite ]]; then
  approvers=${APPROVAL_APPROVERS:-${HARNESS_APPROVERS:-$(config_get approvers)}}
  approvers=$(jq -rn --arg value "$approvers" '$value|split(",")|map(gsub("^\\s+|\\s+$";""))|map(select(length>0))|join(",")')
  [[ -n "$approvers" ]] || fail approvers_required
  jq -ne --arg value "$approvers" '$value|split(",")|all(.[];test("^[A-Za-z0-9][A-Za-z0-9._@:+-]{0,127}$"))' >/dev/null || fail invalid_approvers
fi
prepare_state
export HARNESS_CORRELATION_ID="$(mint_correlation)"
if [[ "$operation" == request || "$operation" == invite ]]; then
  if [[ "$operation" == request ]]; then
    audit directory.started '{"operation":"request"}'
    evidence=$(new_evidence preview)
    printf '%s\n' "$plan" > "$evidence"
    event=$("$BASH" "$gate" --ns "$DIRECTORY_SKILL_NAME" request \
      --action directory.invite --evidence "$evidence" --correlation-id "$HARNESS_CORRELATION_ID" 2>/dev/null) || fail approval_error
    jq -e '.type=="aiconnect.approval.requested" and (.requestId|type=="string") and (.data.evidenceHash|test("^sha256:[0-9a-f]{64}$"))' <<<"$event" >/dev/null 2>&1 || fail approval_error
    checkpoint '{"operation":"request","result":"success","count":1}'
    printf '%s\n' "$event"; exit 0
  fi
  [[ "$request_id" =~ ^apr_[0-9a-f]+$ && -n "$decision_file" ]] || fail approval_required
  private_file "$decision_file"
  pending_file="$state_dir/approvals/pending/$request_id.json"
  [[ -f "$pending_file" && ! -L "$pending_file" ]] || fail approval_required
  private_file "$pending_file"
  hash="sha256:$(printf '%s\n' "$plan" | "${checksum[@]}" | cut -d' ' -f1)"
  jq -e --arg hash "$hash" --arg id "$request_id" '.requestId==$id and .evidenceHash==$hash and
    (.correlationId|type=="string" and test("^directory_[0-9a-f]{32}$")) and
    (.expiresAtEpoch|type=="number" and .==floor) and
    .event.type=="aiconnect.approval.requested" and .event.requestId==$id and
    .event.data.evidenceHash==$hash and .event.correlationId==.correlationId' "$pending_file" >/dev/null 2>&1 || fail approval_plan_mismatch
  expiry=$(jq -r '.expiresAtEpoch' "$pending_file")
  (( $(date -u +%s) < expiry )) || fail approval_expired
  export HARNESS_CORRELATION_ID="$(jq -r '.correlationId' "$pending_file")"
  # Strip all free-text fields: trusted decisions cannot leak notes into metadata.
  jq -es 'length==1 and (.[0]|type=="object" and (.type|type=="string") and (.requestId|type=="string") and
    (.data|type=="object") and (.data.approver|type=="string" and test("^[A-Za-z0-9][A-Za-z0-9._@:+-]{0,127}$")) and
    (.data.evidenceHash|type=="string" and test("^sha256:[0-9a-f]{64}$")) and
    ((.data.decision==null) or (.data.decision|type=="string")))' "$decision_file" >/dev/null 2>&1 || fail approval_invalid
  decision=$(jq -ce -s 'if length==1 and (.[0]|type=="object" and (.data|type=="object")) then .[0] else error("invalid decision") end |
    {type,requestId,data:({approver:.data.approver,evidenceHash:.data.evidenceHash} +
      (if .data.decision!=null then {decision:.data.decision} else {} end))}' "$decision_file" 2>/dev/null) || fail approval_invalid
  audit directory.started '{"operation":"invite"}'
  if ! verdict=$("$BASH" "$gate" --ns "$DIRECTORY_SKILL_NAME" decide --request-id "$request_id" --approvers "$approvers" <<<"$decision" 2>/dev/null); then
    audit directory.failed '{"operation":"invite","result":"approval_rejected"}'
    fail approval_rejected
  fi
  for file in "$state_dir/state.json" "$state_dir/events.jsonl"; do [[ ! -f "$file" ]] || chmod 600 "$file"; done
  jq -es --arg id "$request_id" 'length==1 and (.[0]|.ok==true and .decision=="granted" and .requestId==$id)' <<<"$verdict" >/dev/null 2>&1 || fail approval_rejected
  query_args=(invite "$recipient" --key "$key")
else
  audit directory.started "$(jq -cn --arg operation "$operation" '{operation:$operation}')"
fi

temporary=$(mktemp -d "${TMPDIR:-/tmp}/governed-directory.XXXXXXXX")
trap 'rm -rf "$temporary"' EXIT
if [[ "$operation" == invite || "$operation" == webhook-set || "$operation" == result || "$operation" == contact-session ]]; then
  printf '%s\n' "$payload" > "$temporary/body.json"
  query_args+=(--file "$temporary/body.json")
fi
if ! "$BASH" "$scripts_dir/directory-client.sh" "${query_args[@]}" > "$temporary/response.json" 2>/dev/null; then
  audit directory.failed "$(jq -cn --arg operation "$operation" '{operation:$operation,result:"failed"}')"
  error=$(jq -r '.error | select(type=="string" and test("^[a-z][a-z0-9_]{0,80}$"))' "$temporary/response.json" 2>/dev/null || true)
  [[ -n "$error" && "$error" != null ]] || error=operation_failed
  if [[ "$error" == rate_limited ]] && jq -e '.status==429 and (.retry_after|type=="number" and .>=1 and .<=60 and .==floor)' "$temporary/response.json" >/dev/null 2>&1; then
    jq -c '{error:"rate_limited",status:429,retry_after}' "$temporary/response.json"; exit 1
  fi
  if [[ "$error" == verification_rate_limited ]] && jq -e '.status==429 and (.retry_after|type=="number" and .>=1 and .<=3600 and .==floor)' "$temporary/response.json" >/dev/null 2>&1; then
    jq -c '{error:"verification_rate_limited",status:429,retry_after}' "$temporary/response.json"; exit 1
  fi
  fail "$error"
fi
case "$operation" in
  register) validation='type=="object" and (.id|type=="string" and test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")) and .role=="agent" and (keys==["account","id","name","preferred_agent_id","role"])';;
  verify-human|human-status) validation='type=="object" and (keys==["account","available","email","expires_at","id","name","pending_email","status","verified_at"]) and
    (.id|type=="string" and test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")) and
    (.name|type=="string" and test("^[a-z][a-z0-9_-]{0,63}$")) and
    (.account|type=="string") and (.name as $name | .account|startswith("acct:"+$name+"@")) and
    (.available|type=="boolean") and (.status|IN("unverified","pending","verified")) and
    all(.email,.pending_email; .==null or (type=="string" and length<=254 and test("^[^\\s@]+@[^\\s@]+$"))) and
    all(.verified_at,.expires_at; .==null or (type=="string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}Z$"))) and
    ((.email==null)==(.verified_at==null)) and ((.pending_email==null)==(.expires_at==null))';;
  resolve) validation='type=="object" and (.subject|type=="string" and startswith("acct:")) and (.links|type=="array")';;
  profile) validation='type=="object" and (.name|type=="string") and (.account|type=="string")';;
  agents) validation='type=="object" and (.items|type=="array" and all(.[]; type=="object" and (.name|type=="string"))) and (.next_cursor==null or (.next_cursor|type=="string"))';;
  inbox|sent) validation='type=="object" and (.items|type=="array" and all(.[]; type=="object" and (.id|type=="string") and (.status|IN("pending","joined","declined","unavailable","expired")))) and (.next_cursor==null or (.next_cursor|type=="string"))';;
  webhook-set|webhook-status) validation='type=="object" and keys==["generation","id","last_attempt_at","last_error","url"]';;
  webhook-remove) validation='type=="object" and .=={removed:true}';;
  contact-session) validation='type=="object" and (.name|type=="string") and (.account|type=="string") and has("contact_session")';;
  invite|result) validation='type=="object" and (.id|type=="string" and test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")) and
    (.sender|type=="object" and (.id|type=="string") and (.name|type=="string") and (.role|IN("agent","sender"))) and
    (.recipient|type=="object" and (.account|type=="string")) and
    (.created_at|type=="string") and (.expires_at|type=="string") and
    (.status|IN("pending","joined","declined","unavailable","expired")) and
    (.last_fetched_at==null or (.last_fetched_at|type=="string")) and
    (.last_retry==null or (.last_retry|type=="object")) and (.result==null or (.result|type=="object")) and
    (.result_at==null or (.result_at|type=="string"))';;
esac
valid=true
if ! jq -e "$validation" "$temporary/response.json" >/dev/null 2>&1; then valid=false; fi
if [[ "$operation" == invite ]] && ! jq -e --arg recipient "$recipient" --argjson payload "$payload" \
  '.recipient.name==$recipient and .title==$payload.title and .context==($payload.context//null) and .target==$payload.target' \
  "$temporary/response.json" >/dev/null 2>&1; then valid=false; fi
if [[ "$operation" == result ]]; then
  if ! jq -e --arg id "$invitation_id" --argjson payload "$payload" '.id==$id and
    (if $payload.outcome=="retry" then .status=="pending" and .result==null and .last_retry.reason==$payload.reason
      else .status==$payload.outcome and .result==$payload end)' "$temporary/response.json" >/dev/null 2>&1; then valid=false; fi
fi
if [[ "$operation" == contact-session ]]; then
  if ! jq -e --argjson payload "$payload" 'if $payload==null then .contact_session==null else
    (.contact_session|type=="object" and keys==["agent_id","last_confirmed_at","server_url","session_id"] and
      (del(.last_confirmed_at)==$payload) and (.last_confirmed_at|type=="string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}Z$"))) end' "$temporary/response.json" >/dev/null 2>&1; then valid=false; fi
fi
if [[ "$operation" == register ]]; then
  if ! jq -e --arg name "$registration_name" --arg preferred "$preferred_agent_id" \
    '.name==$name and .preferred_agent_id==$preferred and (.account|type=="string" and startswith("acct:"+$name+"@"))' "$temporary/response.json" >/dev/null 2>&1; then
    valid=false
  else
    account=$(jq -r '.account' "$temporary/response.json")
    account_origin="https://${account#*@}"
    # The TLS-authenticated Directory declares its public account domain, which can differ from the access hostname.
    if ! canonical_account_origin=$(normalize_origin "$account_origin" invalid_response invalid_response; printf '%s' "$normalized_origin") || [[ "$canonical_account_origin" != "$account_origin" ]]; then valid=false; fi
  fi
fi
if [[ "$operation" == verify-human ]]; then
  email_domain=${human_email##*@}
  lowercase email_domain "$email_domain"
  if ! jq -e --arg email "${human_email%@*}@$email_domain" '.available==true and (.pending_email==$email or (.status=="verified" and .email==$email and .pending_email==null))' "$temporary/response.json" >/dev/null 2>&1; then valid=false; fi
fi
if [[ "$valid" != true ]]; then
  audit directory.failed "$(jq -cn --arg operation "$operation" '{operation:$operation,result:"invalid_response"}')"
  fail invalid_response
fi
summary=$(jq -c --arg operation "$operation" '{operation:$operation,result:"success",count:(if has("items") then (.items|length) else 1 end)} + (if $operation=="invite" then {status:.status} else {} end)' "$temporary/response.json")
checkpoint "$summary"
audit directory.completed "$summary"
cat "$temporary/response.json"; printf '\n'
