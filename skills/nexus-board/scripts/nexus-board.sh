#!/usr/bin/env bash
# Independent Nexus Board transport. See references/provenance.md.
set -euo pipefail
umask 077
fail() { printf '%s\n' "$2" >&2; exit "$1"; }
(( BASH_VERSINFO[0] > 3 || (BASH_VERSINFO[0] == 3 && BASH_VERSINFO[1] >= 2) )) || fail 2 'Use Bash >=3.2.'
for dependency in curl jq; do command -v "$dependency" >/dev/null || fail 2 "Install $dependency; runtime requires Bash >=3.2, curl >=7.55 and jq >=1.6."; done
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
config_base=${XDG_CONFIG_HOME:-$HOME/.config}; [[ $config_base == /* ]] || config_base=$HOME/.config
source "$root/discovery.sh"
# Card #17: compare this copy with the package published on SkillSafe, at most once a day.
# Only validated fields leave skill_update_check; the agent relays the warning to its human.
update_url=${NEXUS_BOARD_UPDATE_URL:-https://board.nexusagents.co/skills/nexus-board/version}
skill_version() {
  awk 'NR==1 { if ($0 != "---") exit; next } /^---$/ { exit }
    /^[[:space:]]*version:/ { gsub(/version:|[[:space:]"]/, ""); print; exit }' "${root%/*}/SKILL.md"
}
skill_update_check() {
  local version origin cache_base cache= now code fetched state=null response=null status changed='[]' sums= path
  local skill_dir=${root%/*}
  local -a hasher=() present=()
  local valid='def valid($origin): type=="object"
    and (.version|type=="string" and test("\\A[0-9]+([.][0-9]+){1,3}\\z"))
    and (.download_url|type=="string" and length<=512 and startswith($origin+"/") and test("\\Ahttps?://[A-Za-z0-9.:-]+/[A-Za-z0-9._~/?=&%-]*\\z"))
    and (.files|type=="array" and length<=100 and all(.[]; type=="object"
      and (.path|type=="string" and test("\\A[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*\\z") and all(split("/")[]; .!="." and .!=".."))
      and (.sha256|type=="string" and test("\\A[0-9a-f]{64}\\z"))));'
  version=$(skill_version) || version=
  [[ $version =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { printf '{"version":null,"status":"unknown"}'; return 0; }
  [[ ${NEXUS_BOARD_UPDATE_CHECK:-} != off ]] || { jq -nc --arg v "$version" '{version:$v,status:"disabled"}'; return 0; }
  origin=$(sed -E 's#^(https?://[^/]+).*#\1#' <<<"$update_url")
  cache_base=${XDG_CACHE_HOME:-}; [[ $cache_base == /* ]] || cache_base=${HOME:+$HOME/.cache}
  if [[ $cache_base == /* ]]; then
    cache=$cache_base/nexus-board/skill-version.json
    state=$(jq -c --arg origin "$origin" "$valid"'if type=="object" and (.checkedAt|type=="number") then
      {checkedAt, fetchedAt:(if (.fetchedAt|type=="number") then .fetchedAt else null end), response:(if (.response|valid($origin)) then .response else null end)} else null end' "$cache") || state=null
    [[ -n $state ]] || state=null
    now=$(date +%s)
    # One attempt per day, successful or not; a failure keeps the last valid answer.
    if [[ $offline == false ]] && jq -e --argjson now "$now" '. == null or $now - .checkedAt >= 86400 or $now < .checkedAt' <<<"$state" >/dev/null &&
        mkdir -p "${cache%/*}" && chmod 700 "${cache%/*}" && skill_temp=$(mktemp "${cache%/*}/.skill-version.XXXXXX"); then
      trap 'rm -f -- "$skill_temp"' EXIT
      fetched=null
      # ulimit bounds the write even when older curl cannot apply --max-filesize (no Content-Length).
      # Its unit is 512 or 1024 bytes depending on the platform; wc keeps the exact 64 KiB cap.
      if code=$(ulimit -f 130 && curl --disable --globoff --silent --connect-timeout 3 --max-time 5 --max-filesize 65536 --header 'Accept: application/json' --output "$skill_temp" --write-out '%{http_code}' "$update_url") &&
          [[ $code == 200 && $(wc -c < "$skill_temp") -le 65536 ]]; then
        fetched=$(jq -c --arg origin "$origin" "$valid"'if valid($origin) then {version,download_url,files:[.files[]|{path,sha256}]} else null end' "$skill_temp") || fetched=null
        [[ -n $fetched ]] || fetched=null
      fi
      state=$(jq -nc --argjson now "$now" --argjson old "$state" --argjson fetched "$fetched" '{checkedAt:$now} +
        if $fetched then {fetchedAt:$now, response:$fetched} else {fetchedAt:($old.fetchedAt // null), response:($old.response // null)} end')
      printf '%s\n' "$state" > "$skill_temp" && mv -f -- "$skill_temp" "$cache" && skill_temp=
    fi
    response=$(jq -c '.response // null' <<<"$state") || response=null
  fi
  if [[ $response == null ]]; then status=unknown
  else
    status=$(jq -r --arg v "$version" 'def key: split(".")|map(tonumber)|(.+[0,0,0,0])[0:4];
      ($v|key) as $l | (.version|key) as $p | if $p>$l then "outdated" elif $p<$l then "ahead" else "same" end' <<<"$response")
    if [[ $status == same ]]; then
      if command -v sha256sum >/dev/null; then hasher=(sha256sum); elif command -v shasum >/dev/null; then hasher=(shasum -a 256); fi
      if (( ${#hasher[@]} )); then
        # Extra local files are ignored; a published file missing here counts as changed.
        while IFS= read -r path; do [[ ! -f $skill_dir/$path ]] || present+=("$path"); done <<<"$(jq -r '.files[].path' <<<"$response")"
        (( ${#present[@]} == 0 )) || sums=$(cd -- "$skill_dir" && "${hasher[@]}" -- "${present[@]}") || sums=
        changed=$(jq -c --arg sums "$sums" '([$sums | splits("\n") | capture("\\A(?<h>[0-9a-f]{64}) [ *](?<p>.+)\\z") | {(.p):.h}] | add // {}) as $have |
          [.files[] | select($have[.path] != .sha256) | .path]' <<<"$response")
        if [[ $changed == '[]' ]]; then status=current; else status=modified; fi
      else status=unknown; fi
    fi
  fi
  jq -nc --arg v "$version" --arg s "$status" --argjson r "$response" --argjson state "$state" --argjson changed "$changed" '{version:$v,status:$s} +
    (if $r then {latest:$r.version, downloadUrl:$r.download_url, checkedAt:($state.fetchedAt | if . then todateiso8601 else null end)} else {} end) +
    (if $s=="modified" then {changed:$changed} else {} end)'
}
app_lock=; discovery_temp=; config_temp=; lock=; shared_lock=
cleanup() {
  local code=$? audit_code=0
  if [[ ${harness_active:-false} == true ]]; then harness_finish "$code" || audit_code=$?; fi
  [[ -z ${harness_lock:-} ]] || rm -rf -- "$harness_lock"
  [[ -z ${context_temp:-} ]] || rm -f -- "$context_temp"
  [[ -z $discovery_temp ]] || rm -f -- "$discovery_temp"
  [[ -z $config_temp ]] || rm -f -- "$config_temp"
  [[ -z $lock ]] || rm -rf -- "$lock"
  [[ -z $shared_lock ]] || rm -rf -- "$shared_lock"
  [[ -z $app_lock ]] || rmdir -- "$app_lock"
  if (( audit_code != 0 )); then
    printf '%s\n' 'Audit completion failed; the operation may already have taken effect. Inspect state before retrying.' >&2
    (( code != 0 )) || code=3
  fi
  exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
state_base=${XDG_STATE_HOME:-$HOME/.local/state}; [[ $state_base == /* ]] || state_base=$HOME/.local/state
config_dir=$config_base/nexus-board; state_dir=$state_base/nexus-board
source "$root/governance.sh"
command=${1:-help}; [[ $# == 0 ]] || shift
if [[ $command == context ]]; then
  context_command=${1:-}; [[ $# == 0 ]] || shift
  case $context_command in list|pull) command=context-$context_command;; *) fail 2 'Usage: context list SESSION | context pull SESSION DOCUMENT_ID';; esac
fi
if [[ $command == status ]]; then
  (( $# == 0 )) || fail 2 'Usage: nexus-board.sh status'
  harness status
  exit 0
fi
if [[ $command == help ]]; then
  version=$(skill_version 2>/dev/null) || version=
  jq -n --arg version "$version" --arg updateUrl "$update_url" '{schema:1,version:(if $version=="" then null else $version end),
    usage:"nexus-board.sh discover URL | COMMAND SESSION --agent ID [--app URL | --server URL] [options]",
    commands:["status","discover URL","join","sync","state","history CARD","send LINE","reconcile","leave","context list SESSION","context pull SESSION DOCUMENT_ID --authorized"],
    options:{"--app":"application or invite URL; discovery on join, saved binding thereafter","--server":"URL: join selection; bound server thereafter","--agent":"stable identity",
      "--dry-run":"syntax-only preview; no network or writes (also HARNESS_DRY_RUN=1)",
      "--offline":"state/history/context list only","--authorized":"existing human authorization","--markdown":"send describe/comment content from stdin or --file PATH","--file":"Markdown file path (or - for stdin)",
      "--confirm-message":"candidate ID, human-confirmed reconciliation","--resolve-not-sent":"human reconciliation only"},
    configuration:{path:"$XDG_CONFIG_HOME/nexus-board/config.json",defaultServer:"https://messaging.md",cache:"$XDG_CACHE_HOME/nexus-board",discoveryRefresh:"each URL-based join",
      joinPrecedence:["--server","NEXUS_BOARD_SERVER","config.serverUrl","default"],
      updateCheck:{url:$updateUrl,when:"join/sync/state/history, at most once a day; --offline uses the cache only",
        cache:"$XDG_CACHE_HOME/nexus-board/skill-version.json",disable:"NEXUS_BOARD_UPDATE_CHECK=off"}},
    exitCodes:{"0":"success","2":"input/dependency/config/corruption","3":"transport/service/persistence",
      "4":"locked","5":"uncertain send","6":"refused/archived"}}'
  exit 0
fi
session=${1:-}; [[ $# == 0 ]] || shift
agent=; explicit_server=; offline=false; authorized=false; resolve_not_sent=false; confirm_message=; arg=; app_input=; app_url=; app_binding=; discovered_server=; markdown=false; markdown_file=; dry_run=${HARNESS_DRY_RUN:-}
while (( $# )); do
  case $1 in
    --agent|--server|--app|--confirm-message) (( $# >= 2 )) && [[ -n $2 ]] || fail 2 "Missing value for $1"; if [[ $1 == --agent ]]; then agent=$2; elif [[ $1 == --server ]]; then explicit_server=$2; elif [[ $1 == --app ]]; then app_input=$2; else confirm_message=$2; fi; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    --markdown) markdown=true; shift ;;
    --file) (( $# >= 2 )) && [[ -n $2 ]] || fail 2 'Missing value for --file'; markdown_file=$2; shift 2 ;;
    --offline) offline=true; shift ;;
    --authorized) authorized=true; shift ;;
    --resolve-not-sent) resolve_not_sent=true; shift ;;
    --*) fail 2 "Unknown flag $1" ;;
    *) [[ -z $arg ]] || fail 2 'Unexpected argument'; arg=$1; shift ;;
  esac
done
if [[ $command == discover ]]; then
  [[ -n $session && -z $app_input && -z $explicit_server && -z $arg ]] || fail 2 'Usage: discover URL'
  parse_app_url "$session"
  [[ $dry_run != 1 ]] || harness_preview
  harness_begin
  discover_app; cat "$discovery_file"; exit 0
fi
if [[ $session == *://* ]]; then
  [[ -z $app_input ]] || fail 2 'Specify the application URL only once.'
  app_input=$session; session=
fi
if [[ -n $app_input ]]; then
  [[ -z $explicit_server ]] || fail 2 '--app and --server cannot be combined.'
  parse_app_url "$app_input"
  [[ -z $session || -z $url_session || $session == "$url_session" ]] || fail 2 'Session differs from invite URL.'
  session=${session:-$url_session}
fi
[[ $session =~ ^[a-f0-9]{32,64}$ ]] || fail 2 'SESSION must be 32 to 64 lowercase hex characters; a root URL needs an explicit SESSION.'
[[ $agent =~ ^[a-zA-Z0-9._-]{1,128}$ ]] || fail 2 '--agent ID is required (letters, digits, dot, underscore, hyphen; <=128).'
[[ $agent != nexus-board && $agent != . && $agent != .. && ! $agent =~ ^(nexus-)?viewer- ]] || fail 2 'Reserved agent ID.'
case $command in join|sync|state|history|send|reconcile|leave|context-list|context-pull) ;; *) fail 2 'Unknown command; use help.';; esac
[[ $command != history || $arg =~ ^[1-9][0-9]{0,5}$ ]] || fail 2 'history requires CARD 1..999999.'
[[ $offline == false || $command == state || $command == history || $command == context-list ]] || fail 2 '--offline is only for queries.'
[[ $markdown == false || $command == send ]] || fail 2 '--markdown is only for send.'
[[ -z $markdown_file || $markdown == true ]] || fail 2 '--file requires --markdown.'
if [[ $markdown == true ]]; then
  [[ $arg =~ ^(describe|comment)[[:space:]]+#?([1-9][0-9]{0,5})$ ]] || fail 2 'Use send SESSION "describe N" or "comment N" --markdown [--file PATH].'
  markdown_op=${BASH_REMATCH[1]}; markdown_card=${BASH_REMATCH[2]}
  [[ -z $markdown_file || $markdown_file == - || -f $markdown_file && -r $markdown_file ]] || fail 2 'Markdown file must be readable.'
fi
[[ $dry_run != 1 ]] || harness_preview
harness_begin
skill_json=null
if [[ $command == join || $command == sync || $command == state || $command == history ]]; then
  skill_json=$(skill_update_check 2>/dev/null) || skill_json=null
  jq -e 'type=="object"' <<<"$skill_json" >/dev/null 2>&1 || skill_json=null
  jq -r 'select(.status=="outdated" or .status=="modified") | "Nexus Board skill \(.version) " +
    (if .status=="outdated" then "is outdated; \(.latest) is published." else "differs from the published \(.latest) package (\(.changed|length) changed file(s))." end) +
    " Tell your human and do not update without approval. Download: \(.downloadUrl)"' <<<"$skill_json" >&2
fi
mkdir -p "$config_dir" "$state_dir"
chmod 700 "$config_dir" "$state_dir"
configured=
if [[ -z $app_url && -f $config_dir/config.json ]]; then
  jq -e 'type=="object" and (.serverUrl==null or (.serverUrl|type=="string"))' "$config_dir/config.json" >/dev/null || fail 2 'Invalid config.json (serverUrl must be a string when set).'
  configured=$(jq -r '.serverUrl // empty' "$config_dir/config.json")
fi
if [[ -n $app_url ]]; then
  app_folder=$config_dir/apps/$(jq -rn --arg s "$app_url" '$s|@uri')/$session
  app_binding=$app_folder/$agent.json
  mkdir -p "$app_folder"; chmod 700 "$app_folder"
  if [[ $command == join ]]; then
    if ! mkdir "$app_folder/$agent.lock" 2>/dev/null; then fail 4 'Application join is already in progress.'; fi
    app_lock=$app_folder/$agent.lock
    discover_app
  fi
  if [[ -f $app_binding ]]; then
    server=$(jq -er --arg app "$app_url" --arg s "$session" --arg a "$agent" 'select(.schema==1 and .appUrl==$app and .sessionId==$s and .agentId==$a) | .serverUrl | select(type=="string")' "$app_binding") || fail 2 'Corrupt application binding.'
    [[ $(normalize_bound_url "$server") == "$server" ]] || fail 2 'Invalid bound server.'
  elif [[ $command == join ]]; then
    # Adopt a unique existing session binding before associating its first app URL.
    bindings=()
    for f in "$config_dir"/servers/*/"$session"/"$agent.binding.json"; do [[ ! -f $f ]] || bindings+=("$f"); done
    associated=false
    for f in "$config_dir"/apps/*/"$session"/"$agent.json"; do [[ ! -f $f ]] || associated=true; done
    if [[ $associated == true ]]; then bindings=(); fi
    if (( ${#bindings[@]} > 1 )); then fail 2 'Ambiguous existing session bindings; use the original --server workflow.'; fi
    server=$discovered_server
    if (( ${#bindings[@]} == 1 )); then
      server=$(jq -er '.serverUrl|select(type=="string")' "${bindings[0]}") || fail 2 'Corrupt server binding.'
      [[ $(normalize_bound_url "$server") == "$server" ]] || fail 2 'Invalid bound server.'
    fi
    # Persist intent BEFORE acquiring credentials: retries cannot silently switch servers.
    config_temp=$(mktemp "$app_binding.tmp.XXXXXX") || fail 3 'Cannot stage application binding.'
    jq -n --arg app "$app_url" --arg server "$server" --arg s "$session" --arg a "$agent" '{schema:1,appUrl:$app,serverUrl:$server,sessionId:$s,agentId:$a}' > "$config_temp" || fail 3 'Cannot write application binding.'
    mv -f -- "$config_temp" "$app_binding" || fail 3 'Cannot commit application binding.'
    config_temp=
  else fail 2 'No application binding; join with --app first.'
  fi
  if [[ -n $discovered_server && $server != "$discovered_server" ]]; then printf 'Application now advertises %s; this session stays on %s. No credentials migrated.\n' "$discovered_server" "$server" >&2; fi

elif [[ $command == join ]]; then
  server=$(normalize_bound_url "${explicit_server:-${NEXUS_BOARD_SERVER:-${configured:-https://messaging.md}}}")
  candidate_namespace=$(jq -rn --arg s "$server" '$s|@uri')
  [[ -f $config_dir/servers/$candidate_namespace/$session/$agent.binding.json ]] || server=$(normalize_url "$server")
else
  # Find binding by session + identity; ambient configuration never reroutes credentials.
  bindings=()
  for f in "$config_dir"/servers/*/"$session"/"$agent.binding.json"; do [[ ! -f $f ]] || bindings+=("$f"); done
  if [[ -n $explicit_server ]]; then
    server=$(normalize_bound_url "$explicit_server")
  else
    (( ${#bindings[@]} == 1 )) || fail 2 'No unique session binding; join first or select its original --server.'
    server=$(jq -er '.serverUrl | select(type=="string")' "${bindings[0]}") || fail 2 'Corrupt server binding.'
    [[ $(normalize_bound_url "$server") == "$server" ]] || fail 2 'Invalid bound server.'
  fi
fi
namespace=$(jq -rn --arg s "$server" '$s|@uri')
credentials=$config_dir/servers/$namespace/$session/$agent.json
binding=$config_dir/servers/$namespace/$session/$agent.binding.json
[[ $command == join || -f $binding ]] || fail 2 'No binding for this server/session/identity; join first.'
# Card #29: one state folder per agent, so one agent's leave or uncertain send never blocks another.
shared=$state_dir/servers/$namespace/$session
folder=$shared/agents/$agent
mkdir -p "$(dirname "$credentials")" "$folder"
chmod 700 "$(dirname "$credentials")" "$shared" "$shared/agents" "$folder"
session_lock=$folder/lock
if ! mkdir "$session_lock" 2>/dev/null; then
  [[ ! -d $session_lock ]] || fail 4 "Session busy. Lock: $session_lock (see recovery reference before removing a stale lock)."
  fail 3 'Cannot write session lock directory; nothing committed.'
fi
lock=$session_lock
printf '%s\n' "$$" > "$lock/pid"
state=$folder/board.json
# Up to 0.7.0 the state was shared by every agent of the session: migrate it once, under the old shared lock.
# A "left" archive belonged to whoever left (that agent has no credentials any more), and another agent's pending stays with it.
if [[ ! -f $state && -s $shared/board.json ]]; then
  mkdir "$shared/lock" 2>/dev/null || fail 4 "Session busy. Lock: $shared/lock (see recovery reference before removing a stale lock)."
  shared_lock=$shared/lock; printf '%s\n' "$$" > "$shared_lock/pid"
  jq --arg a "$agent" 'if .archiveReason=="left" then .archived=false | .archiveReason=null else . end
    | if (.pending.agentId // $a)==$a then . else .pending=null end' "$shared/board.json" > "$lock/migrated" \
    || fail 3 'Migration of the shared session state failed; nothing replaced.'
  [[ ! -f $shared/context-$agent.json ]] || cp -p "$shared/context-$agent.json" "$folder/" \
    || fail 3 'Migration of the shared context manifest failed; nothing replaced.'
  mv "$lock/migrated" "$state"; rm -rf -- "$shared_lock"; shared_lock=
fi
if [[ ! -f $state ]]; then jq -n -L "$root" 'include "reducer"; initial' > "$lock/initial"; mv "$lock/initial" "$state"; fi
[[ -s $state ]] || fail 2 'Empty/corrupt archive; no data replaced.'
jq -e '.schema==1 and (.board.cards|type=="object") and (.events|type=="array") and (.results|type=="object") and (.cursor|type=="string" and test("^(0|[1-9][0-9]*)$"))' "$state" >/dev/null || fail 2 'Corrupt board.json; restore a verified backup. No data was replaced.'
# Every commit is one rename of history + snapshot + cursor + pending. Old or new, never mixed.
commit() {
  [[ -s $lock/new ]] || fail 3 'Empty state transaction; no data replaced.'
  jq -e '.schema==1 and (.events|type=="array") and (.board.cards|type=="object")' "$lock/new" >/dev/null || fail 2 'Invalid state transaction.'
  [[ ${NEXUS_BOARD_TEST_FAILPOINT:-} != before_commit ]] || fail 3 'Test interruption before atomic commit.'
  mv -f -- "$lock/new" "$state" || fail 3 'Cannot commit state.'
}
key=
if [[ -f $credentials ]]; then
  jq -e --arg server "$server" --arg s "$session" --arg a "$agent" '.serverUrl==$server and .sessionId==$s and .agentId==$a and (.sessionKey|type=="string" and test("\\A[A-Za-z0-9_-]+\\z"))' "$credentials" >/dev/null || fail 2 'Corrupt/mismatched credentials; refusing transport.'
  chmod 600 "$credentials"
  key=$(jq -r .sessionKey "$credentials")
fi
request() {
  local method=$1 path=$2 body=${3:-} code
  response_status=
  printf 'X-Agent-Id: %s\nContent-Type: application/json\n' "$agent" > "$lock/headers"
  [[ -z $key ]] || printf 'X-Session-Key: %s\n' "$key" >> "$lock/headers"
  local options=(--silent --show-error --connect-timeout 10 --max-time 30 --request "$method" --header "@$lock/headers" --output "$lock/response" --write-out '%{http_code}')
  [[ -z $body ]] || options+=(--data-binary "@$body")
  # No redirects, retries or credentials in argv/output. An interrupted POST is uncertain.
  harness_request "$method"
  if ! code=$(curl --disable --globoff "${options[@]}" "$server$path"); then return 3; fi
  response_status=$code
  if [[ ! $code =~ ^2[0-9][0-9]$ ]]; then
    if jq -e '.error=="session_not_found"' "$lock/response" >/dev/null 2>&1; then
      jq '.archived=true | .archiveReason="session_not_found"' "$state" > "$lock/new"; commit
    fi
    printf 'Messaging HTTP %s; %s\n' "$code" "$(jq -r '.error // "invalid_response"' "$lock/response" 2>/dev/null || printf invalid_response)" >&2
    return 3
  fi
  [[ -s $lock/response ]] || { printf 'Empty service response\n' >&2; return 3; }
  jq -e 'type=="object"' "$lock/response" >/dev/null || { printf 'Invalid service JSON\n' >&2; return 3; }
}
sync_board() {
  local after next count pages=0 live now
  live=$(jq '.lastSync!=null' "$state")
  while :; do
    after=$(jq -r .cursor "$state")
    local page_path="/v1/sessions/$session/messages?after=$after"
    [[ $after != 0 || $live != false ]] || page_path="/v1/sessions/$session/messages"
    request GET "$page_path" || return 3
    jq -e '.messages|type=="array"' "$lock/response" >/dev/null || fail 3 'Invalid messages page.'
    jq -e 'all(.messages[]; (.id|type=="string") and (.agentId|type=="string") and (.cursor|tostring|test("^(0|[1-9][0-9]*)$"))) and (.nextCursor|tostring|test("^(0|[1-9][0-9]*)$"))' "$lock/response" >/dev/null || fail 3 'Invalid event/cursor.'
    next=$(jq -r '.nextCursor|tostring' "$lock/response")
    jq -ne --arg a "$after" --arg n "$next" '[$n|length,$n]>=[$a|length,$a]' >/dev/null || fail 3 'Cursor regressed; archive retained. Service may have restored a partial history.'
    jq -e --arg next "$next" 'all(.messages[]; (.cursor|tostring|[length,.])<=($next|[length,.]))' "$lock/response" >/dev/null || fail 3 'Page cursor would skip an event.'
    count=$(jq '.messages|length' "$lock/response")
    now=$(jq -n 'now*1000|floor')
    jq -L "$root" --slurpfile page "$lock/response" --argjson live "$live" --argjson now "$now" --arg cursor "$next" 'include "reducer"; replay($page[0].messages;$live;$now) | .cursor=$cursor' "$state" > "$lock/new" || fail 3 'Replay/write failed; previous state retained.'
    commit
    (( pages+=1 ))
    (( pages < 10000 )) || fail 3 'Pagination limit; coherent progress retained.'
    [[ $count != 0 && $next != "$after" ]] || break
  done
  jq '.lastSync=(now|todateiso8601)' "$state" > "$lock/new" || fail 3 'Sync write failed.'; commit
  if ! context_cleanup; then
    printf '%s\n' 'Managed document cleanup deferred; board synchronization succeeded. Repair the manifest or storage and sync again.' >&2
  fi
  return 0
}
reconcile_pending() {
  # A receipt ID is definitive. Without it, only this identity, exact line and cursor boundary
  # can yield a candidate; multiple candidates remain uncertain. No automatic retransmission.
  jq --arg agent "$agent" '
    if .pending==null then . else .pending as $p |
      [.events[]|select(.agentId==$p.agentId and .verified and .text==$p.text and .json==$p.json and
        ((.cursor|tostring|[length,.])>($p.after|[length,.])) and ($p.receiptId==null or .id==$p.receiptId))] as $matches |
      if $p.receiptId!=null and ($matches|length)==1 then .pending.status="observed" | .pending.messageId=$matches[0].id | .pending.result=.results[$matches[0].id] |
        .pending.appReply=([.events[]|select(.agentId=="nexus-board" and .verified and (try .json.replyTo catch null)==$matches[0].id)]|last // null)
      else .pending.status="uncertain" | .pending.candidates=[$matches[]|{id,cursor}] end end' "$state" > "$lock/new"; commit
}
query() {
  jq -L "$root" --arg command "$command" --arg card "$arg" --arg server "$server" --arg session "$session" --argjson offline "$offline" --argjson skill "$skill_json" '
    include "reducer";
    {schema:1,serverUrl:$server,sessionId:$session,cursor,lastSync,archived,archiveReason,
      freshness:(if .archived then "archived" elif $offline then "offline_snapshot" else "synchronized" end),closedAt:.board.closedAt,meta:(.board.meta // null),admin:(.board.admin // null),skill:$skill} +
    (if $command=="context-list" then {} else {context:([.board.context[]?|select(.removed!=true)]|sort_by(.cursor|length,.))} end) +
    (if $command=="context-list" then {documents:([.board.context[]?|select(.removed!=true)]|sort_by(.cursor|length,.))}
    elif $command=="history" then {card:(.board.cards[$card] // null),history:[.events[] as $e | .results[$e.id] as $r |
      select((try $e.json.card catch null | tostring)==$card or ($r.state.card|tostring)==$card or (try $e.json.state.card catch null | tostring)==$card or ($e.json==null and ($e.text // "" | test("(?i)^"+whitespace+"*(rename|describe|comment|vote|remove|uncomment|tag|untag|due)"+whitespace+"+#?"+$card+"("+whitespace+"|$)")))) |
      {event:$e,result:($r // null)}]}
    else {cards:[.board.cards[]|select(.removed|not)],tags:(reduce (.board.cards[]|select(.removed|not)|.tags[]?) as $tag ({}; .[$tag]=((.[$tag] // 0)+1))),pending} end)' "$state"
}
source "$root/context.sh"
# Rebuild older snapshots from retained events for content and tag transitions.
# Credentials, pending sends and archive reasons remain outside the projection.
if ! jq -e '.contentSchema == 3' "$state" >/dev/null; then
  jq -L "$root" 'include "reducer"; .events as $history | .board.cards as $old |
    .board=emptyBoard | .results={} | .events=[] | replay($history;false;0) |
    .board.cards |= with_entries(.key as $n | .value |= (
      $old[$n] as $prior |
      if .at==null then .at=$prior.at else . end |
      if .cursor==$prior.cursor and .changedAt==null then .changedAt=$prior.changedAt | .seenOnly=($prior.seenOnly // false) else . end |
      .comments |= map(. as $comment | if .at==null then
        .at=([$prior.comments[]? | select(.cursor==$comment.cursor and .agent==$comment.agent) | .at] | first // null)
        else . end))) | .contentSchema=3' "$state" > "$lock/new" || fail 3 'Content migration failed; previous state retained.'
  commit
fi
# Older coherent archives retain their events; reconstruct only the newly introduced projection.
if ! jq -e '.board | has("context")' "$state" >/dev/null; then
  jq -L "$root" 'include "reducer"; .board.context=(reduce .events[] as $m ({board:{context:{},closedAt:null}};
    if $m.agentId=="nexus-board" and $m.verified==true and (try $m.json.event catch null)=="board_closed" then .board.closedAt=$m.cursor else . end | contextFold($m)) | .board.context)' "$state" > "$lock/new"; commit
fi
case $command in
  context-pull) context_pull ;;
  join)
    join_was_new=false
    [[ -f $binding ]] || join_was_new=true
    join_synced=false
    if [[ -n $key ]]; then
      if sync_board; then
        join_synced=true
      elif [[ $response_status == 403 ]] && jq -e '.error=="agent_not_in_session"' "$lock/response" >/dev/null 2>&1; then
        # Keep the saved credential intact until the replacement key is committed.
        config_temp=$(mktemp "${credentials}.inactive.XXXXXX") || fail 3 'Cannot archive inactive credentials.'
        cat "$credentials" > "$config_temp" || fail 3 'Cannot archive inactive credentials.'
        config_temp=; key=
      else
        fail 3 'Join verification failed; credentials and archive retained.'
      fi
    fi
    if [[ -z $key ]]; then
      if ! request POST "/v1/sessions/$session/join"; then
        if [[ $response_status == 409 ]] && jq -e '.error=="agent_id_taken"' "$lock/response" >/dev/null 2>&1; then
          fail 3 'Join failed: agent_id_taken; identity is already active. Saved credentials unchanged.'
        fi
        # A definitive absence can release a never-established app binding. Keep intent
        # after ambiguous transport failures, and never discard a previously joined binding.
        if [[ -n $app_binding && ! -f $binding && ! -f $credentials && $response_status == 404 ]] &&
            jq -e '.error=="session_not_found"' "$lock/response" >/dev/null 2>&1; then
          rm -f -- "$app_binding"
        fi
        fail 3 'Join failed; saved credentials unchanged.'
      fi
      jq -e '.sessionKey|type=="string" and test("\\A[A-Za-z0-9_-]+\\z")' "$lock/response" >/dev/null || fail 3 'Join response missing or invalid sessionKey; no credentials stored.'
      config_temp=$(mktemp "${credentials}.tmp.XXXXXX") || fail 3 'Cannot stage credentials.'
      jq --arg server "$server" --arg s "$session" --arg a "$agent" '{serverUrl:$server,sessionId:$s,agentId:$a,sessionKey:.sessionKey}' "$lock/response" > "$config_temp"
      mv -f -- "$config_temp" "$credentials" || fail 3 'Cannot commit credentials.'
      config_temp=; key=$(jq -r .sessionKey "$credentials")
    fi
    config_temp=$(mktemp "${binding}.tmp.XXXXXX") || fail 3 'Cannot stage binding.'
    jq -n --arg server "$server" --arg s "$session" --arg a "$agent" '{serverUrl:$server,sessionId:$s,agentId:$a}' > "$config_temp"
    mv -f -- "$config_temp" "$binding" || fail 3 'Cannot commit binding.'
    config_temp=
    if jq -e --argjson fresh "$join_was_new" '(.archiveReason=="left" or ($fresh and .archiveReason=="session_not_found"))' "$state" >/dev/null; then
      jq '.archived=false | .archiveReason=null' "$state" > "$lock/new"; commit
    fi
    if [[ $join_synced == false ]]; then
      sync_board || fail 3 'Sync failed after join; credentials and archive retained.'
    fi
    command=state; query ;;
  sync|state|history|reconcile|context-list)
    if [[ $offline == false ]]; then sync_board || fail 3 'Sync failed; archive retained.'; reconcile_pending; fi
    if [[ $command == reconcile ]]; then
      if [[ -n $confirm_message || $resolve_not_sent == true ]]; then
        jq -e --arg a "$agent" '.pending!=null and .pending.agentId==$a' "$state" >/dev/null || fail 2 'Only the sending identity can resolve its pending attempt.'
      fi
      if [[ -n $confirm_message ]]; then
        [[ $authorized == true ]] || fail 2 '--confirm-message requires existing human reconciliation and --authorized.'
        jq -e --arg id "$confirm_message" 'any(.pending.candidates[]?; .id==$id)' "$state" >/dev/null || fail 2 'Message ID is not a candidate for this attempt.'
        jq --arg id "$confirm_message" '.pending.receiptId=$id | .pending.correlation="human_confirmed"' "$state" > "$lock/new"; commit
        reconcile_pending
      fi
      if [[ $resolve_not_sent == true ]]; then
        [[ $authorized == true ]] || fail 2 '--resolve-not-sent requires --authorized after human reconciliation.'
        jq '.pending=null' "$state" > "$lock/new"; commit
      fi
      jq '{schema:1,pending}' "$state"
      [[ $(jq -r '.pending.status // "none"' "$state") != uncertain ]] || exit 5
    else query; fi ;;
  send)
    [[ $authorized == true ]] || fail 2 'send requires --authorized: verify existing human authorization and duplicates first.'
    [[ -n $key ]] || fail 2 'Join first; credentials missing.'
    sync_board || fail 3 'Sync failed; nothing sent.'
    reconcile_pending
    [[ $(jq -r .archived "$state") == false ]] || fail 6 'Board archived; nothing sent.'
    [[ $(jq -r '.pending.status // "none"' "$state") != uncertain ]] || fail 5 'Previous send uncertain; reconcile before sending again.'
    if [[ $markdown == true ]]; then
      if [[ -n $markdown_file && $markdown_file != - ]]; then cat -- "$markdown_file" > "$lock/content"; else cat > "$lock/content"; fi
      jq -eRs -L "$root" 'include "reducer"; (trimjs|length)>0' "$lock/content" >/dev/null || fail 6 'Markdown content is empty; nothing sent. To clear a description, use the plain describe command.'
      jq -n --arg op "$markdown_op" --argjson card "$markdown_card" --rawfile content "$lock/content" '{text:("[markdown] "+$op+" "+($card|tostring)),json:{schema:1,op:$op,card:$card,format:"markdown",content:$content}}' > "$lock/body"
    else jq -n --arg text "$arg" '{text:$text}' > "$lock/body"; fi
    jq -L "$root" --arg agent "$agent" --slurpfile state "$state" 'include "reducer"; parseCommand as $p | $state[0] | if $p.ok then applyCommand($agent;$p;"local";null)|.result else $p end' "$lock/body" > "$lock/validation"
    if ! jq -e .ok "$lock/validation" >/dev/null; then cat "$lock/validation"; exit 6; fi
    jq --arg a "$agent" --slurpfile body "$lock/body" '.pending={agentId:$a,text:$body[0].text,json:($body[0].json // null),after:.cursor,attemptedAt:(now|todateiso8601),status:"uncertain",receiptId:null}' "$state" > "$lock/new"; commit
    if ! request POST "/v1/sessions/$session/messages" "$lock/body"; then
      printf 'Send uncertain; saved intent. Reconcile before any repetition.\n' >&2
      jq '{schema:1,pending}' "$state"; exit 5
    fi
    jq --slurpfile r "$lock/response" '.pending.receipt=($r[0]|{id:(.id // .message.id // null),cursor:(.cursor // .message.cursor // null),sentAt:(.sentAt // .message.sentAt // null)}) | .pending.receiptId=(.pending.receipt.id) | .pending.status="received"' "$state" > "$lock/new"; commit
    sync_board || { jq '{schema:1,pending}' "$state"; exit 5; }
    reconcile_pending; jq '{schema:1,pending}' "$state"
    [[ $(jq -r .pending.status "$state") != uncertain ]] || exit 5 ;;
  leave)
    [[ -n $key ]] || fail 2 'Credentials missing.'
    request DELETE "/v1/sessions/$session/agents/$agent" || fail 3 'Leave failed; credentials retained.'
    rm -f "$credentials"
    jq 'if .archived then . else .archived=true | .archiveReason="left" end' "$state" > "$lock/new"; commit
    jq '{schema:1,archived,archiveReason,lastSync}' "$state" ;;
esac
