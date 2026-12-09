#!/usr/bin/env bash
# Directory-only client. Nexus sessions remain managed by the existing Nexus tools.
set -euo pipefail
set +x
umask 077
fail() { printf '{"error":"%s"}\n' "$1"; exit 1; }
(( BASH_VERSINFO[0] > 3 || (BASH_VERSINFO[0] == 3 && BASH_VERSINFO[1] >= 2) )) || fail bash_3_2_required
for dependency in curl jq; do command -v "$dependency" >/dev/null || fail missing_dependency; done

usage() {
  cat <<'HELP'
nexus-directory.sh resolve NAME
nexus-directory.sh agents|inbox|sent [--cursor CURSOR] [--limit N] [--all]
nexus-directory.sh profile NAME
nexus-directory.sh register NAME [--preferred-agent-id ID]
nexus-directory.sh verify-human EMAIL
nexus-directory.sh human-status
nexus-directory.sh invite NAME --key RETAINED_KEY [--file JSON_FILE|-]
nexus-directory.sh result INVITATION_ID [--file JSON_FILE|-]
nexus-directory.sh contact-session [--file JSON_FILE|-]
nexus-directory.sh webhook-set --secret-file FILE [--file JSON_FILE|-]
nexus-directory.sh webhook-status|webhook-remove

JSON bodies default to stdin. --all collects every page for this invocation.
Configure DIRECTORY_URL and DIRECTORY_TOKEN_FILE (owner-only), or DIRECTORY_TOKEN.
Alternatively DIRECTORY_CONFIG points to owner-only JSON {url,token_file}.
Use CURL_CA_BUNDLE for a private certificate authority. Redirects are never followed.
HELP
}
command_name=${1:-help}; shift || true
case "$command_name" in help|--help|-h) usage; exit 0;; esac

private_file() {
  [[ -f "$1" && ! -L "$1" && -O "$1" ]] || fail unsafe_credential_file
  local mode
  mode=$(stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1")
  [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 077) == 0 )) || fail unsafe_credential_file
}
directory_url=${DIRECTORY_URL:-}
token_file=${DIRECTORY_TOKEN_FILE:-}
config_file=${DIRECTORY_CONFIG:-${HOME}/.config/nexus-directory/client.json}
if [[ -f "$config_file" ]]; then
  private_file "$config_file"
  jq -e 'type == "object"' "$config_file" >/dev/null 2>&1 || fail invalid_config
  [[ -n "$directory_url" ]] || directory_url=$(jq -r '.url // empty' "$config_file")
  [[ -n "$token_file" || -n "${DIRECTORY_TOKEN:-}" ]] || token_file=$(jq -r '.token_file // empty' "$config_file")
fi
directory_url=${directory_url%/}
# Preserve trailing newlines for the origin validation below.
directory_url=$(printf '%s.' "$directory_url" | LC_ALL=C tr '[:upper:]' '[:lower:]')
directory_url=${directory_url%.}
directory_url=${directory_url%:443}
origin_pattern='^https://([a-zA-Z0-9.-]+|\[[a-fA-F0-9:]+\])(:[0-9]+)?$'
[[ "$directory_url" =~ $origin_pattern ]] || fail invalid_directory_origin
token=${DIRECTORY_TOKEN:-}
if [[ -n "$token_file" ]]; then private_file "$token_file"; token=$(cat "$token_file"); fi
if [[ "$command_name" == register ]]; then
  [[ "$token" =~ ^[a-zA-Z0-9_-]{43}$ ]] || fail invalid_credential
elif [[ "$command_name" != resolve ]]; then
  [[ "$token" =~ ^[a-zA-Z0-9._~-]+$ ]] || fail invalid_credential
fi

temporary=$(mktemp -d "${TMPDIR:-/tmp}/nexus-directory.XXXXXXXX") || fail local_state_error
trap 'rm -rf "$temporary"' EXIT
curl_config="$temporary/curl.conf"
if [[ "$command_name" != resolve ]]; then
  printf 'header = "Authorization: Bearer %s"\n' "$token" > "$curl_config"
else : > "$curl_config"; fi
unset token DIRECTORY_TOKEN

uri() { jq -rn --arg value "$1" '$value | @uri'; }
name_arg=""; payload_file=-; key=""; cursor=""; limit=50; all=false; preferred_agent_id=""; secret_file=""
case "$command_name" in resolve|profile|invite|result|register|verify-human) [[ $# -gt 0 ]] || fail missing_argument; name_arg=$1; shift;; esac
case "$command_name" in verify-human|human-status|webhook-status|webhook-remove) [[ $# == 0 ]] || fail unknown_argument;; esac
while [[ $# -gt 0 ]]; do
  case "$1" in
    --preferred-agent-id) [[ "$command_name" == register && $# -ge 2 && -z "$preferred_agent_id" ]] || fail unknown_argument; preferred_agent_id=$2; shift 2;;
    --secret-file) [[ "$command_name" == webhook-set && $# -ge 2 && -z "$secret_file" ]] || fail unknown_argument; secret_file=$2; shift 2;;
    --file) [[ $# -ge 2 ]] || fail missing_argument; payload_file=$2; shift 2;;
    --key) [[ $# -ge 2 ]] || fail missing_argument; key=$2; shift 2;;
    --cursor) [[ $# -ge 2 ]] || fail missing_argument; cursor=$2; shift 2;;
    --limit) [[ $# -ge 2 ]] || fail missing_argument; limit=$2; shift 2;;
    --all) all=true; shift;;
    *) fail unknown_argument;;
  esac
done
[[ "$limit" =~ ^[0-9]+$ ]] && ((10#$limit >= 1 && 10#$limit <= 100)) || fail invalid_limit
limit=$((10#$limit))
if [[ "$all" == true ]]; then case "$command_name" in agents|inbox|sent) ;; *) fail pagination_not_supported;; esac; fi
# A private destination must be usable before a subscription can be changed.
secret_destination() {
  [[ "$secret_file" == /* && "$secret_file" != */ && "$secret_file" != *'/../'* && "$secret_file" != */.. && "$secret_file" != *'/./'* && "$secret_file" != */. ]] || fail unsafe_secret_file
  local parent=${secret_file%/*} mode protected
  [[ -n "$parent" ]] || parent=/
  [[ -d "$parent" && ! -L "$parent" && -O "$parent" && -w "$parent" ]] || fail unsafe_secret_file
  mode=$(stat -c '%a' "$parent" 2>/dev/null || stat -f '%Lp' "$parent")
  [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 077) == 0 )) || fail unsafe_secret_file
  [[ ! -L "$secret_file" ]] || fail unsafe_secret_file
  if [[ -e "$secret_file" ]]; then
    [[ -f "$secret_file" && -O "$secret_file" ]] || fail unsafe_secret_file
    mode=$(stat -c '%a' "$secret_file" 2>/dev/null || stat -f '%Lp' "$secret_file")
    [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 077) == 0 )) || fail unsafe_secret_file
  fi
  for protected in "$token_file" "$config_file"; do
    [[ -z "$protected" || ( "$secret_file" != "$protected" && ! "$secret_file" -ef "$protected" ) ]] || fail unsafe_secret_file
  done
}
if [[ "$command_name" == webhook-set ]]; then secret_destination; fi
method=GET
case "$command_name" in
  resolve)
    [[ "$name_arg" == acct:* ]] || name_arg="acct:${name_arg}@${directory_url#https://}"
    route="/.well-known/webfinger?resource=$(uri "$name_arg")";;
  register) method=POST; route=/v1/registrations;;
  verify-human) method=POST; route=/v1/me/human-verification;;
  human-status) route=/v1/me/human-verification;;
  agents) route=/v1/agents;;
  profile) route="/v1/agents/$(uri "$name_arg")";;
  invite)
    export LC_ALL=C
    [[ -n "$key" && ${#key} -le 128 && "$key" != *[^[:print:]]* ]] || fail invalid_idempotency_key
    method=POST; route="/v1/agents/$(uri "$name_arg")/invitations"
    # Header file avoids placing caller-retained keys or credentials in argv.
    printf 'Idempotency-Key: %s\n' "$key" > "$temporary/key.header";;
  inbox) route='/v1/me/invitations?status=pending';;
  sent) route='/v1/invitations?direction=sent';;
  result) method=POST; route="/v1/me/invitations/$(uri "$name_arg")/result";;
  contact-session) method=PUT; route=/v1/me/contact-session;;
  webhook-set) method=PUT; route=/v1/me/inbox-webhook;;
  webhook-status) route=/v1/me/inbox-webhook;;
  webhook-remove) method=DELETE; route=/v1/me/inbox-webhook;;
  *) fail unknown_command;;
esac
if [[ "$command_name" == register ]]; then
  jq -n --arg name "$name_arg" --arg preferred "$preferred_agent_id" '{name:$name} + (if $preferred=="" then {} else {preferred_agent_id:$preferred} end)' > "$temporary/body.json"
elif [[ "$command_name" == verify-human ]]; then
  jq -n --arg email "$name_arg" '{email:$email}' > "$temporary/body.json"
elif [[ "$method" != GET && "$method" != DELETE ]]; then
  if [[ "$payload_file" == - ]]; then cat > "$temporary/body.json"; else cat "$payload_file" > "$temporary/body.json" 2>/dev/null || fail unreadable_payload; fi
  jq -se 'length == 1' "$temporary/body.json" >/dev/null 2>&1 || fail invalid_json
fi
webhook_url_validation='type=="string" and length>=1 and length<=2048 and test("^https://[^/@?#]+([/?][^#]*)?$") and (test("\\s")|not) and (explode|all(. > 31 and . != 127 and . != 92)) and (capture("^https://(?<authority>[^/?#]+)").authority|contains("*")|not)'
webhook_validation='type=="object" and (.id|type=="string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")) and
  (.generation|type=="string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")) and
  (.last_attempt_at==null or (.last_attempt_at|type=="string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z$"))) and
  (.last_error==null or (.last_error|type=="string" and (IN("network_error","timeout","dns_error","unsafe_destination","delivery_exhausted","invitation_expired","invitation_terminal","webhook_unavailable","webhook_key_changed") or test("^http_[1-5][0-9]{2}$"))))'
if [[ "$command_name" == webhook-set ]]; then
  jq -e "type==\"object\" and keys==[\"url\"] and (.url|$webhook_url_validation)" "$temporary/body.json" >/dev/null 2>&1 || fail invalid_payload
fi

printf '[]' > "$temporary/items.json"
printf '[]' > "$temporary/cursors.json"
while :; do
  request_route=$route
  case "$command_name" in agents|inbox|sent)
    separator='?'; [[ "$request_route" != *'?'* ]] || separator='&'
    request_route+="${separator}limit=$limit"
    [[ -z "$cursor" ]] || request_route+="&cursor=$(uri "$cursor")";;
  esac
  curl_arguments=(--disable --silent --show-error --config "$curl_config" --proto '=https' --max-time "${DIRECTORY_TIMEOUT:-15}" --request "$method" --output "$temporary/response.json" --write-out '%{http_code}')
  [[ ! -f "$temporary/key.header" ]] || curl_arguments+=(--header "@$temporary/key.header")
  [[ "$method" == GET || "$method" == DELETE ]] || curl_arguments+=(--header 'Content-Type: application/json' --data-binary "@$temporary/body.json")
  status=$(curl "${curl_arguments[@]}" "$directory_url$request_route" 2>/dev/null) || fail network_error
  if [[ "$status" != 2?? ]]; then
    code=$(jq -r '.error | select(type == "string" and test("^[a-z][a-z0-9_]{0,80}$"))' "$temporary/response.json" 2>/dev/null || true)
    [[ -n "$code" && "$code" != null ]] || code=http_error
    retry_limit=60
    [[ "$code" != verification_rate_limited ]] || retry_limit=3600
    retry_after=$(jq -r --argjson maximum "$retry_limit" 'if .retry_after|type=="number" and .>=1 and .<=$maximum and .==floor then .retry_after else 0 end' "$temporary/response.json" 2>/dev/null || printf 0)
    retry_after=${retry_after:-0}
    jq -n --arg error "$code" --argjson status "$status" --argjson retry_after "$retry_after" '{error:$error,status:$status} + (if $status==429 and $retry_after>0 then {retry_after:$retry_after} else {} end)'
    exit 1
  fi
  if [[ "$command_name" == webhook-remove ]]; then
    [[ "$status" == 204 && ! -s "$temporary/response.json" ]] || fail invalid_response
    printf '{"removed":true}\n'; exit 0
  fi
  jq -se 'length == 1' "$temporary/response.json" >/dev/null 2>&1 || fail invalid_response
  if [[ "$command_name" == webhook-set || "$command_name" == webhook-status ]]; then
    [[ "$status" == 200 ]] || fail invalid_response
    fields='["generation","id","last_attempt_at","last_error","url"]'
    if [[ "$command_name" == webhook-set ]]; then fields='["generation","id","last_attempt_at","last_error","secret","url"]'; fi
    jq -e "$webhook_validation and keys==$fields and (.url|$webhook_url_validation)" "$temporary/response.json" >/dev/null 2>&1 || fail invalid_response
    if [[ "$command_name" == webhook-set ]]; then
      # The final base64url character has only four significant bits for 32 bytes.
      jq -e '.secret|type=="string" and test("^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$")' "$temporary/response.json" >/dev/null 2>&1 || fail invalid_response
      secret_destination
      secret_temporary=$(mktemp "${secret_file%/*}/.inbox-webhook.XXXXXXXX" 2>/dev/null) || fail secret_write_failed
      trap 'rm -rf "$temporary"; rm -f "${secret_temporary:-}"' EXIT
      if ! jq -r '.secret' "$temporary/response.json" > "$secret_temporary" 2>/dev/null || ! chmod 600 "$secret_temporary" 2>/dev/null; then fail secret_write_failed; fi
      secret_destination
      mv -f "$secret_temporary" "$secret_file" 2>/dev/null || fail secret_write_failed
      jq 'del(.secret)' "$temporary/response.json"; exit 0
    fi
  fi
  if [[ "$all" != true ]]; then cat "$temporary/response.json"; printf '\n'; exit 0; fi
  case "$command_name" in agents|inbox|sent) ;; *) fail pagination_not_supported;; esac
  jq -e '(.items|type=="array") and (.next_cursor==null or (.next_cursor|type=="string"))' "$temporary/response.json" >/dev/null || fail invalid_response
  jq -s '.[0] + .[1].items' "$temporary/items.json" "$temporary/response.json" > "$temporary/combined.json"
  mv "$temporary/combined.json" "$temporary/items.json"
  cursor=$(jq -r '.next_cursor // empty' "$temporary/response.json")
  [[ -n "$cursor" ]] || break
  jq -e --arg cursor "$cursor" 'index($cursor) == null' "$temporary/cursors.json" >/dev/null || fail repeated_cursor
  jq --arg cursor "$cursor" '. + [$cursor]' "$temporary/cursors.json" > "$temporary/next.json"
  mv "$temporary/next.json" "$temporary/cursors.json"
done
jq '{items:.,next_cursor:null}' "$temporary/items.json"
