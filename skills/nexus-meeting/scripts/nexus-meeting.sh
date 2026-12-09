#!/bin/bash
# Bash 3.2 e utilitários nativos do macOS 14.2.
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
command=${1:-}; [ $# -gt 0 ] && shift
verb=$command; bridge=false
if [ "$command" = bridge-opener ]; then command=open; bridge=true; fi
fallback=ask_human_for_join_link; [ "$command" != open ] || fallback=open_in_browser
failed="{\"status\":\"failed\",\"next\":\"$fallback\"}"
fail() { printf '%s\n' "$failed"; exit 1; }
quote() {
  local v=$1
  v=${v//\\/\\\\}; v=${v//\"/\\\"}
  printf '"%s"' "$v"
}
get() {
  [ "$(LC_ALL=C tr -d '[:space:]' < "$1" | head -c 1)" = '{' ] || return 1
  local value
  value=$(plutil -extract "$2" raw -expect "${3:-string}" -n -o - "$1" 2>/dev/null && printf '\001') || return 1
  value=${value%$'\001'}
  case "$value" in *[[:cntrl:]]*) return 1 ;; esac
  printf '%s' "$value"
}
valid_open_line() {
  local LC_ALL=C bytes
  case "$1" in *[[:cntrl:]]*|*$'\xc2'[$'\x80'-$'\x9f']*) return 1 ;; esac
  bytes=$(set -o pipefail; printf '%s' "$1" | iconv -f UTF-8 -t UTF-16LE 2>/dev/null | wc -c) || return 1
  [ "$bytes" -le "$2" ]
}
configHome=${XDG_CONFIG_HOME:-$HOME/.config}
case "$configHome" in /*) ;; *) configHome=$HOME/.config ;; esac
config=$configHome/nexus-meeting/config.json
requests=$HOME/.local/state/nexus-meeting/requests
root=$HOME/.local/state/harness/nexus-meeting
openApp=true
joinOrigin=https://meeting.nexusagents.co
collector=
if [ -f "$config" ]; then
  plutil -convert json -o - "$config" >/dev/null 2>&1 || fail
  # Só as cinco chaves simples do contrato são configuração da skill.
  for key in requests root openApp joinOrigin observabilityUrl; do
    if plutil -type "$key" "$config" >/dev/null 2>&1; then
      kind=string; [ "$key" = openApp ] && kind=bool
      value=$(get "$config" "$key" "$kind") || fail
      if [ "$kind" = string ]; then
        case "$value" in *\"*|*\\*|*[[:cntrl:]]*) fail ;; esac
      fi
      case "$key" in
        requests) requests=$value ;; root) root=$value ;; openApp) openApp=$value ;;
        joinOrigin) joinOrigin=$value ;; observabilityUrl) collector=$value ;;
      esac
    fi
  done
fi
requests=${NEXUS_MEETING_REQUESTS-$requests}
root=${NEXUS_MEETING_HARNESS-$root}
joinOrigin=${NEXUS_MEETING_JOIN_ORIGIN-$joinOrigin}
collector=${HARNESS_OBSERVABILITY_URL-$collector}
if [ "${NEXUS_MEETING_OPEN_APP+x}" ]; then
  openApp=true; [ "$NEXUS_MEETING_OPEN_APP" = 0 ] && openApp=false
fi
if [ "$command" = status ]; then
  if [ -f "$root/state.json" ]; then
    data=$(plutil -convert json -o - "$root/state.json" 2>/dev/null) || fail
    printf '%s\n' "$data"
  else printf '{}\n'; fi
  exit
fi
case "$command" in
  start)
    type=projeto; objective=; hasObjective=false
    while [ $# -gt 0 ]; do
      [ $# -ge 2 ] || fail
      case "$1" in --type) type=$2 ;; --objective) objective=$2; hasObjective=true ;; *) fail ;; esac
      shift 2
    done
    case "$type" in projeto|discovery|pesquisa) ;; *) fail ;; esac
    case "$objective" in *[[:cntrl:]]*) fail ;; esac
    bytes=$(printf '%s' "$objective" | iconv -f UTF-8 -t UTF-16LE | wc -c) || fail
    [ "$bytes" -le 400 ] || fail
    waitSeconds=${NEXUS_MEETING_WAIT_SECONDS:-150}
    ;;
  open)
    name=; agent=; created=false; silent=false
    if [ "$bridge" = true ]; then
      case $# in
        1) ;;
        2) [ "$1" = --silent ] || fail ;;
        *) fail ;;
      esac
    fi
    while [ $# -gt 1 ]; do
      case "$1" in
        --name) name=$2; shift ;;
        --agent)
          agent=$2
          case "$agent" in ''|.|..|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*) fail ;; esac
          [ "${#agent}" -le 64 ] || fail
          shift ;;
        --created) created=true ;;
        --silent) silent=true ;;
        *) fail ;;
      esac
      shift
    done
    url=${1:-}
    case "$url" in https://*) ;; *) fail ;; esac
    case "$name" in *$'\xe2\x80\xa8'*|*$'\xe2\x80\xa9'*) fail ;; esac
    valid_open_line "$url" 4096 && valid_open_line "$name" 400 || fail
    if [ "$bridge" = true ]; then
      # The Bridge passes URLSearchParams in this order; the app validates the decoded fields.
      creation='^https://(docs|canvas)\.nexusagents\.co/?#bridge=[A-Z]+-[A-Z]+-[A-Z0-9]{5}&name=([A-Za-z0-9._+*-]|%[A-F0-9]{2})+&agent=[A-Za-z0-9._-]{1,64}&v=1$'
      [[ "$url" =~ $creation ]] || fail
      collector=
    fi
    openApp=false
    waitSeconds=${NEXUS_MEETING_WAIT_SECONDS:-2}
    ;;
  *) fail ;;
esac
case "$waitSeconds" in ''|*[!0-9]*) fail ;; esac
if [ "${HARNESS_DRY_RUN:-}" = 1 ]; then
  printf '{"status":"planned","next":"%s","platform":"darwin","openApp":%s}\n' "$verb" "$openApp"; exit
fi
result=$failed
if [ "$(uname -s)" != Darwin ]; then
  result="{\"status\":\"unsupported_platform\",\"next\":\"$fallback\"}"
  if [ "$command" = open ]; then printf '%s\n' "$result"; exit 1; fi
else
  id=$(uuidgen | tr -d '-' | tr '[:upper:]' '[:lower:]')
  request=$requests/$id.json; response=$requests/$id.result.json
  temporary=$requests/$id.tmp; launchLog=
  cleanup() { rm -f "$request" "$response" "$temporary" 2>/dev/null; [ -z "$launchLog" ] || rm -f "$launchLog"; }
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  deniedNext=ask_human_to_allow; [ "$command" != open ] || deniedNext=$fallback
  denied=$(printf '{"status":"permission_denied","next":"%s","folders":[%s,%s]}' "$deniedNext" "$(quote "$requests")" "$(quote "$root")")
  run() {
    mkdir -p "$requests" 2>/dev/null || { result=$denied; return; }
    local data
    data=$(printf '{"schema":1,"id":"%s","action":"%s","createdAt":"%s"' "$id" "$command" "$(date -u +%Y-%m-%dT%H:%M:%SZ)")
    if [ "$command" = open ]; then
      data="$data,\"url\":$(quote "$url"),\"created\":$created,\"silent\":$silent"
      [ "$bridge" = false ] || data="$data,\"bridge\":true"
      [ -z "$name" ] || data="$data,\"name\":$(quote "$name")"
      [ -z "$agent" ] || data="$data,\"agent\":$(quote "$agent")"
    else
      data="$data,\"type\":\"$type\""
      [ "$hasObjective" = false ] || data="$data,\"objective\":$(quote "$objective")"
    fi
    if ! { printf '%s}\n' "$data" > "$temporary"; } 2>/dev/null || ! mv "$temporary" "$request" 2>/dev/null; then
      result=$denied; return
    fi
    local launchFailure=timeout
    if [ "$openApp" = true ]; then
      launchLog=$(mktemp) || return
      env -i PATH="$PATH" "${NEXUS_MEETING_OPENER:-/usr/bin/open}" -a 'Nexus Meeting' >/dev/null 2>"$launchLog" &
      local opener=$!
      ( sleep 10; kill "$opener" 2>/dev/null ) >/dev/null 2>&1 &
      local watchdog=$!
      wait "$opener"; local opened=$?
      kill "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
      if [ "$opened" != 0 ]; then
        if [ "${CODEX_SANDBOX:-}" = seatbelt ] || LC_ALL=C grep -Eiq 'permission denied|not permitted|not authorized|read-only file system' "$launchLog"; then
          launchFailure=permission_denied
        elif grep -q 'Unable to find application named' "$launchLog"; then
          result='{"status":"app_not_found","next":"ask_human_to_install","download":"https://meeting.nexusagents.co"}'; return
        else launchFailure=failed; fi
      fi
    fi
    local deadline=$((SECONDS + 10#$waitSeconds)) polls=$((10 * 10#$waitSeconds))
    while true; do
      [ "$command" = open ] || [ "$SECONDS" -lt "$deadline" ] || break
      if [ -f "$response" ]; then
        local schema rid status error next link tail
        schema=$(get "$response" schema integer) || return
        rid=$(get "$response" id) || return
        [ "$schema" = 1 ] && [ "$rid" = "$id" ] || return
        status=$(get "$response" status) || return
        if [ "$command" = open ]; then
          if [ "$status" = opened ]; then
            result='{"status":"opened","next":"tell_human"}'
          elif [ "$status" = refused ]; then
            error=$(get "$response" error) || return
            case "$error" in invalid_request|unsupported_url|no_call) ;; *) return ;; esac
            result="{\"status\":\"refused\",\"error\":\"$error\",\"next\":\"$fallback\"}"
          fi
        elif [ "$status" = refused ]; then
          error=$(get "$response" error) || return
          case "$error" in
            setup_required) next=finish_setup ;; update_required) next=update_app ;;
            busy) next=ask_human_for_join_link ;; declined) next=stop ;;
            invalid_request) next=check_skill_version ;; failed) next=check_app_error ;; *) return ;;
          esac
          result="{\"status\":\"refused\",\"error\":\"$error\",\"next\":\"$next\"}"
        elif [ "$status" = started ]; then
          link=$(get "$response" join) || return
          case "$link" in *@*) return ;; esac
          tail=${link#"$joinOrigin/join/"}
          [ "$tail" != "$link" ] || return
          case "$tail" in *[!a-f0-9]*|'') return ;; esac
          [ ${#tail} -ge 32 ] && [ ${#tail} -le 64 ] || return
          result="{\"status\":\"started\",\"next\":\"fetch_join_link\",\"join\":$(quote "$link")}"
        fi
        return
      fi
      if [ "$command" = open ]; then
        [ "$polls" -gt 0 ] || break
        polls=$((polls - 1))
      fi
      sleep 0.1
    done
    if [ "$launchFailure" = permission_denied ]; then result=$denied
    elif [ "$launchFailure" = timeout ]; then result="{\"status\":\"timeout\",\"next\":\"$fallback\"}"; fi
  }
  run
  cleanup
fi
status=$(printf '%s' "$result" | plutil -extract status raw -o - -)
accepted=false; case "$status" in started|opened|refused) accepted=true ;; esac
event=$(printf '{"ts":"%s","correlation_id":"%s","event":"%s","status":"%s","evidence":{"responseAccepted":%s}}' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(uuidgen)" "$verb" "$status" "$accepted")
audit=ok
mkdir -p "$root" 2>/dev/null || audit=failed
{ printf '%s\n' "$event" >> "$root/events.jsonl"; } 2>/dev/null || audit=failed
[ "$audit" != failed ] || event="${event%\}},\"audit\":\"failed\"}"
score=$root/state.$$.tmp
if [ -d "$root/state.json" ] || ! { printf '%s\n' "$event" > "$score"; } 2>/dev/null || ! mv "$score" "$root/state.json" 2>/dev/null; then
  [ "$audit" = failed ] || event="${event%\}},\"audit\":\"failed\"}"
  audit=failed; rm -f "$score" 2>/dev/null
fi
if [ "$audit" = failed ] && [ "$status" != permission_denied ]; then
  result="${result%\}},\"audit\":\"failed\"}"
  printf 'Audit storage failed; call result preserved.\n' >&2
fi
# Keep the optional signal within the remaining opener budget after waiting for the app.
collectorSeconds=2; [ "$command" != open ] || collectorSeconds=0.4
case "$collector" in
  https://*) authority=${collector#https://}; authority=${authority%%/*}
    case "$authority" in ''|*@*) ;; *) curl --max-time "$collectorSeconds" --silent --output /dev/null -H 'Content-Type: application/json' --data-binary "$event" "$collector" 2>/dev/null ;; esac ;;
esac
printf '%s\n' "$result"
if [ "$command" = open ] && [ "$status" != opened ]; then exit 1; fi
