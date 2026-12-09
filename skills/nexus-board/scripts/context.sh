# Managed downloads are separate from public references and from Messaging credentials.
context_paths() {
  local cache_base=${XDG_CACHE_HOME:-${HOME:+$HOME/.cache}}
  [[ $cache_base == /* ]] || cache_base=${HOME:+$HOME/.cache}
  [[ $cache_base == /* ]] || return 1
  context_cache=$cache_base/nexus-board/documents/$namespace/$session/$agent
  context_manifest=$folder/context-$agent.json
}
context_hash() {
  if command -v sha256sum >/dev/null; then sha256sum -- "$1" | cut -d ' ' -f 1
  elif command -v shasum >/dev/null; then shasum -a 256 -- "$1" | cut -d ' ' -f 1
  else return 1; fi
}
context_manifest_valid() {
  jq -e --arg namespace "$namespace" --arg session "$session" --arg agent "$agent" '
    def status_ok: .=="install_pending" or .=="downloaded" or .=="cleanup_pending" or .=="removed";
    def managed_path($id;$ext): type=="string" and startswith("/") and
      (test("[\u0000-\u001f\u007f]")|not) and
      (split("/")[1:]|all(.!="" and .!="." and .!="..")) and
      endswith("/nexus-board/documents/"+$namespace+"/"+$session+"/"+$agent+"/"+$id+"."+$ext);
    type=="object" and all(to_entries[]; . as $entry |
      (.key|test("^[a-f0-9]{64}$")) and (.value|type=="object") and
      (.value.ext|.=="txt" or .=="md" or .=="pdf") and (.value.status|status_ok) and
      ((.value|has("legacyUnresolved")|not) or (.value.legacyUnresolved|type=="boolean")) and
      ((.value|has("copies")|not) or
        ((.value.copies|type=="array") and (.value.copies|length>0) and
         (.value.copies|map(.path)|length== (unique|length)) and
         all(.value.copies[]; type=="object" and (.status|status_ok) and (.path|managed_path($entry.key;$entry.value.ext))))))
  ' "$1" >/dev/null
}
context_remove_copy() {
  local path=$1 parent=${1%/*} actual
  # The destination was canonicalized at installation. Never follow a later directory symlink.
  if [[ -d $parent ]]; then
    actual=$(cd -P -- "$parent" && pwd -P) || return 1
    [[ $actual == "$parent" ]] || return 1
  else
    [[ ! -e $path && ! -L $path ]] || return 1
  fi
  rm -f -- "$path"
}
context_cleanup() {
  context_manifest=$folder/context-$agent.json
  [[ -f $context_manifest ]] || return 0
  # Optional cache maintenance must never stop Messaging replay or replace a manifest
  # with a partial write. sync_board is called in an OR-list, so check every operation.
  context_manifest_valid "$context_manifest" || { printf '%s\n' 'Invalid managed document manifest; no files deleted.' >&2; return 1; }
  local id path status
  jq -r --slurpfile state "$state" 'to_entries[] | select(.value.status!="removed" and $state[0].board.context[.key].removed==true and
    (.value.legacyUnresolved!=true or any(.value.copies[]?; .status!="removed"))) | .key' "$context_manifest" > "$lock/context-removed" || return 1
  [[ -s $lock/context-removed ]] || return 0
  cp -- "$context_manifest" "$lock/context-manifest" || return 1
  while IFS= read -r id; do
    jq -r --arg id "$id" '.[$id].copies // [] | .[] | select(.status!="removed") | .path' "$lock/context-manifest" > "$lock/context-copies" || return 1
    while IFS= read -r path; do
      status=removed
      if ! context_remove_copy "$path"; then status=cleanup_pending; fi
      jq --arg id "$id" --arg path "$path" --arg status "$status" '.[$id].copies |= map(if .path==$path then .status=$status else . end)' "$lock/context-manifest" > "$lock/context-next" || return 1
      context_manifest_valid "$lock/context-next" || return 1
      mv -- "$lock/context-next" "$lock/context-manifest" || return 1
    done < "$lock/context-copies"
    jq --arg id "$id" '.[$id] |= (.legacyUnresolved=(.legacyUnresolved==true or (has("copies")|not)) |
      .status=if .legacyUnresolved or any(.copies[]?; .status!="removed") then "cleanup_pending" else "removed" end)' "$lock/context-manifest" > "$lock/context-next" || return 1
    context_manifest_valid "$lock/context-next" || return 1
    if jq -e --arg id "$id" '.[$id].legacyUnresolved==true' "$lock/context-next" >/dev/null; then
      printf '%s\n' 'Legacy managed document destination is unknown; cleanup remains pending. Remove the old copy manually.' >&2
    fi
    mv -- "$lock/context-next" "$lock/context-manifest" || return 1
  done < "$lock/context-removed"
  mv -f -- "$lock/context-manifest" "$context_manifest" || return 1
}
context_pull() {
  [[ $authorized == true ]] || fail 2 'context pull requires --authorized: the human must authorize reading this context.'
  [[ $arg =~ ^[a-f0-9]{64}$ ]] || fail 2 'context pull requires a document ID.'
  sync_board || fail 3 'Sync failed; no document downloaded.'
  local doc url bytes expected code ext hash
  doc=$(jq -ce --arg id "$arg" '.board.context[$id] | select(.!=null and .removed!=true)' "$state") || fail 6 'Document unavailable or removed.'
  url=$(jq -r .url <<<"$doc"); bytes=$(jq -r .bytes <<<"$doc"); expected=$(jq -r .sha256 <<<"$doc")
  ext=$(jq -r '.mime | if .=="text/plain" then "txt" elif .=="text/markdown" then "md" else "pdf" end' <<<"$doc")
  context_paths || fail 2 "Set HOME or absolute XDG_CACHE_HOME for downloads."
  mkdir -p "$context_cache" || fail 3 'Cannot create managed document cache.'
  context_cache=$(cd -P -- "$context_cache" && pwd -P) || fail 3 'Cannot resolve managed document cache.'
  chmod 700 "$context_cache"
  context_temp=$(mktemp "$context_cache/.download.XXXXXX") || fail 3 "Cannot stage managed download."
  # Bound even a chunked body on curl versions that cannot enforce max-filesize without length.
  # Session headers, user curl config, cookies, redirects and retries are never used here.
  # Bash uses either 512-byte or 1024-byte blocks (including POSIX mode).
  # Leave room in either mode; curl and the exact size/hash checks enforce 512 KiB.
  code=$(ulimit -f 1025 && curl --disable --globoff --silent --connect-timeout 10 --max-time 30 --max-filesize 524288 --output "$context_temp" --write-out '%{http_code}' "$url") || fail 3 'Document download failed; no file installed.'
  [[ $code == 200 && $(wc -c < "$context_temp") -eq $bytes ]] || fail 3 'Document response or size mismatch; no file installed.'
  hash=$(context_hash "$context_temp") || fail 2 'Install a SHA-256 utility (sha256sum or shasum).'
  [[ $hash == "$expected" ]] || fail 3 'Document hash mismatch; no file installed.'
  [[ ! -L $context_cache/$arg.$ext ]] || fail 2 'Managed destination is a symlink; refusing download.'
  local previous='{}'
  if [[ -f $context_manifest ]]; then
    context_manifest_valid "$context_manifest" || fail 2 'Invalid managed document manifest; no file installed.'
    previous=$(cat "$context_manifest") || fail 3 'Cannot read managed download manifest.'
  fi
  jq -n --argjson previous "$previous" --arg id "$arg" --arg ext "$ext" --arg sha "$hash" --arg path "$context_cache/$arg.$ext" '
    ($previous[$id] // {}) as $old |
    $previous + {($id):{ext:$ext,sha256:$sha,status:"install_pending",
      legacyUnresolved:($old.legacyUnresolved==true or (($previous|has($id)) and ($old|has("copies")|not))),
      copies:((($old.copies // []) | map(select(.path!=$path))) + [{path:$path,status:"install_pending"}])}}
  ' > "$lock/context-next" || fail 3 'Cannot stage managed download manifest.'
  context_manifest_valid "$lock/context-next" || fail 3 'Invalid managed destination; no file installed.'
  mv -f -- "$lock/context-next" "$context_manifest" || fail 3 'Cannot save managed download manifest.'
  mv -f -- "$context_temp" "$context_cache/$arg.$ext" || fail 3 "Cannot install managed download."
  context_temp=
  jq --arg id "$arg" --arg path "$context_cache/$arg.$ext" '.[$id].status="downloaded" | .[$id].copies |= map(if .path==$path then .status="downloaded" else . end)' "$context_manifest" > "$lock/context-next" || fail 3 'Cannot stage managed download confirmation.'
  mv -f -- "$lock/context-next" "$context_manifest" || fail 3 "Cannot confirm managed download."
  jq -n --argjson document "$doc" --arg path "$context_cache/$arg.$ext" '{schema:1,document:$document,path:$path,verified:true}'
}
