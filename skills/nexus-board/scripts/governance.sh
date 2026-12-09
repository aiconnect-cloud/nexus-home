# Sourced by nexus-board.sh. Only fixed operation names/counters leave this adapter.
harness_active=false
harness_lock=
harness_requests=0
harness_command=
harness_dir=$state_base/harness/nexus-board
harness_runtime=$root/vendor/governed-harness/harness-runtime.sh
harness() {
  XDG_CONFIG_HOME=$config_base XDG_STATE_HOME=$state_base HARNESS_ACTOR=nexus-board \
    "$BASH" "$harness_runtime" --ns nexus-board "$@"
}
# Work relative to the observed directory: another reaper may replace the path.
harness_reap() (
  cd -- "$harness_dir/lock" 2>/dev/null || return 0
  if [[ ! -e pid ]]; then
    # A PID published during this check makes rmdir fail, leaving it intact.
    [[ $1 != true ]] || rmdir -- "$harness_dir/lock" 2>/dev/null || true
    return 0
  fi
  local pid current
  pid=$(cat pid 2>/dev/null) || pid=
  if [[ $pid =~ ^[1-9][0-9]*$ ]]; then
    kill -0 "$pid" 2>/dev/null && return 0
  elif [[ $1 != true ]]; then return 0; fi
  current=$(cat pid 2>/dev/null) || current=
  [[ $current == "$pid" ]] || return 0
  if [[ $current =~ ^[1-9][0-9]*$ ]]; then kill -0 "$current" 2>/dev/null && return 0; fi
  rm -f -- pid || return 3
  # Never recursively remove the public path: a successor may already own it.
  rmdir -- "$harness_dir/lock" 2>/dev/null || true
)
# Serialize only local harness writes, never a board operation or uncertain send.
harness_acquire() {
  mkdir -p "$harness_dir" && chmod 700 "$harness_dir" || return 3
  local attempt=0 missing=0 observed= previous= owner pid
  owner=$(mktemp "$harness_dir/.lock-pid.XXXXXX") || return 3
  printf '%s\n' "$$" > "$owner" || { rm -f -- "$owner"; return 3; }
  while :; do
    if mkdir "$harness_dir/lock" 2>/dev/null; then
      # Publish a complete PID atomically; a lost empty directory is retried.
      if (cd -- "$harness_dir/lock" && ln "$owner" pid 2>/dev/null && [[ $harness_dir/lock -ef . ]]); then
        rm -f -- "$owner"
        harness_lock=$harness_dir/lock
        return 0
      fi
      rmdir -- "$harness_dir/lock" 2>/dev/null || true
    fi
    (( attempt+=1 ))
    if (( attempt >= 100 )); then rm -f -- "$owner"; return 4; fi
    observed=$(LC_ALL=C ls -di -- "$harness_dir/lock" 2>/dev/null) || observed=
    pid=$(cat "$harness_dir/lock/pid" 2>/dev/null) || pid=
    if [[ $pid =~ ^[1-9][0-9]*$ ]]; then missing=0
    elif [[ -n $observed && $observed == "$previous" ]]; then (( missing+=1 )); else missing=0; fi
    previous=$observed
    if (( missing >= 40 )); then harness_reap true; else harness_reap false; fi
    sleep 0.05
  done
}
harness_locked() (
  harness_acquire || exit $?
  trap '[[ -z $harness_lock ]] || rm -rf -- "$harness_lock"' EXIT
  local result
  result=$(harness "$@") || exit 3
  jq -e '.ok==true' <<<"$result" >/dev/null || exit 3
)
harness_begin() {
  harness_command=$command
  # Do not forward ambient correlation strings: they can contain session data.
  HARNESS_CORRELATION_ID=$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')
  [[ $HARNESS_CORRELATION_ID =~ ^[a-f0-9]{32}$ ]] || fail 3 'Cannot create audit correlation.'
  export HARNESS_CORRELATION_ID
  harness_locked audit operation.started --data "$(jq -nc --arg op "$harness_command" '{command:$op}')" \
    || fail 3 'Cannot persist audit; no operation started. Check harness storage/lock.'
  harness_active=true
}
harness_request() {
  local method=$1
  harness_locked audit request.started --data "$(jq -nc --arg method "$method" --arg op "$harness_command" '{command:$op,method:$method}')" \
    || fail 3 'Cannot persist audit; request not started.'
  (( harness_requests+=1 ))
}
harness_finish() {
  local code=$1 outcome=failed success=false evidence temp result
  [[ $harness_active == true ]] || return 0
  [[ $code != 0 ]] || { outcome=completed; success=true; }
  [[ $code != 5 ]] || outcome=uncertain
  [[ $code != 6 ]] || outcome=refused
  if [[ $code == 0 && $harness_command == send && -f ${state:-} ]] &&
      jq -e '.pending.result.ok==false' "$state" >/dev/null; then outcome=refused; success=false; fi
  harness_acquire || return $?
  mkdir -p "$harness_dir/evidence" && chmod 700 "$harness_dir/evidence" || return 3
  evidence=$harness_dir/evidence/$HARNESS_CORRELATION_ID.json
  jq -n --arg op "$harness_command" --arg outcome "$outcome" --argjson ok "$success" \
    --argjson code "$code" --argjson requests "$harness_requests" \
    '{ok:$ok,command:$op,outcome:$outcome,exitCode:$code,requests:$requests}' > "$evidence" || return 3
  result=$(harness audit operation.finished --data "$(cat "$evidence")") || return 3
  jq -e '.ok==true' <<<"$result" >/dev/null || return 3
  if [[ $success == true ]]; then
    # A successful exit and sanitized on-disk evidence are required for checkpoint.pass.
    result=$(harness checkpoint "$harness_command" --evidence "$evidence") || return 3
    jq -e '.ok==true' <<<"$result" >/dev/null || return 3
  fi
  temp=$(mktemp "$harness_dir/state.json.XXXXXX") || return 3
  jq --slurpfile last "$evidence" '.lastOperation=$last[0]' "$harness_dir/state.json" > "$temp" &&
    mv -f -- "$temp" "$harness_dir/state.json" || { rm -f -- "$temp"; return 3; }
  rm -rf -- "$harness_lock" || return 3
  harness_lock=
  # Emission is fail-open and contains no arbitrary text, identifiers or URLs.
  [[ ${offline:-false} != true ]] || return 0
  harness emit operation.finished --field "command=$harness_command" --field "outcome=$outcome" >/dev/null 2>&1 || true
}
harness_preview() {
  local body result content
  [[ -z $explicit_server ]] || normalize_url "$explicit_server" >/dev/null
  if [[ $command == send ]]; then
    [[ $authorized == true ]] || fail 2 'send requires --authorized.'
    if [[ $markdown == true ]]; then
      if [[ -n $markdown_file && $markdown_file != - ]]; then content=$(cat -- "$markdown_file"); else content=$(cat); fi
      jq -ne -L "$root" --arg c "$content" 'include "reducer"; $c|trimjs|length>0' >/dev/null || fail 6 'Markdown content is empty; nothing sent.'
      body=$(jq -nc --arg op "$markdown_op" --argjson card "$markdown_card" --arg content "$content" \
        '{text:("[markdown] "+$op+" "+($card|tostring)),json:{schema:1,op:$op,card:$card,format:"markdown",content:$content}}')
    else body=$(jq -nc --arg text "$arg" '{text:$text}'); fi
    result=$(jq -c -L "$root" 'include "reducer"; parseCommand' <<<"$body")
    jq -e '.ok==true' <<<"$result" >/dev/null || { printf '%s\n' "$result"; exit 6; }
  fi
  if [[ $command == context-pull ]]; then
    [[ $authorized == true ]] || fail 2 'context pull requires --authorized.'
    [[ $arg =~ ^[a-f0-9]{64}$ ]] || fail 2 'context pull requires a document ID.'
  fi
  if [[ -n $confirm_message || $resolve_not_sent == true ]]; then
    [[ $authorized == true ]] || fail 2 'Reconciliation requires --authorized.'
  fi
  jq -n --arg command "$command" '{schema:1,ok:true,dryRun:true,command:$command,
    validation:"syntax only",requiresFreshState:true,wouldWrite:false,wouldRequest:false}'
  exit 0
}
