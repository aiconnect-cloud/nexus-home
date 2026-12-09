# Sourced by nexus-board.sh; uses only Bash/curl/jq. No network at load time.
normalize_url() {
  local value=$1 mode=${2:-new} scheme authority tail host port
  while [[ $value == */ ]]; do value=${value%/}; done
  [[ $value =~ ^[hH][tT][tT][pP][sS]?://[^/?#@[:space:]]+(/[^?#[:space:]]*)?$ && $value != *\\* && $value != *\"* && $value != *\'* && $value != *\`* && $value != *\<* && $value != *\>* ]] || fail 2 'URL must be absolute http(s), without credentials/query/fragment or unsafe characters.'
  scheme=${value%%://*}; tail=${value#*://}; authority=${tail%%/*}; tail=${tail#"$authority"}
  # Avoid clients disagreeing about dot/encoded traversal and authority syntax.
  [[ $mode == bound || ! $tail =~ (^|/)(\.|%2[eE]|\.%2[eE]|%2[eE]\.|%2[eE]%2[eE]|\.\.)(/|$) ]] || fail 2 'Dot segments are not supported in URLs.'
  [[ $authority =~ ^(\[[0-9a-fA-F:.]+\]|[a-zA-Z0-9._-]+)(:([0-9]*))?$ ]] || fail 2 'Invalid URL authority.'
  host=${BASH_REMATCH[1]}; port=${BASH_REMATCH[3]}
  [[ $mode == bound || $authority != *: ]] || fail 2 'Empty URL port is only supported for existing bindings.'
  if [[ -n $port ]]; then
    [[ ${#port} -le 5 ]] && (( 10#$port > 0 && 10#$port <= 65535 )) || fail 2 'Invalid URL port.'
    # Preserve the port spelling: existing credential namespaces used it verbatim.
  fi
  printf '%s://%s%s%s' "$(printf '%s' "$scheme" | LC_ALL=C tr 'A-Z' 'a-z')" "$(printf '%s' "$host" | LC_ALL=C tr 'A-Z' 'a-z')" "${authority#"$host"}" "$tail"
}
parse_app_url() {
  local value=$1 base fragment= fragment_session= path_session= param
  local -a params=()
  if [[ $value == *'#'* ]]; then fragment=${value#*#}; value=${value%%#*}; fi
  # Queries do not identify an installation. Credentials are never accepted.
  value=${value%%\?*}
  base=$(normalize_url "$value") || return $?
  if [[ $base =~ ^(.+)/join/([a-f0-9]{32,64})(/agent\.md)?$ ]]; then
    base=${BASH_REMATCH[1]}; path_session=${BASH_REMATCH[2]}
    base=$(normalize_url "$base") || return $?
  fi
  if [[ -n $fragment ]]; then
    IFS='&' read -r -a params <<< "$fragment"
    # Bash 3.2 treats an empty array as unset under nounset.
    for param in ${params[@]+"${params[@]}"}; do
      case $param in
        s=*)
          [[ ${param#s=} =~ ^[a-f0-9]{32,64}$ ]] || fail 2 'Invalid session in board fragment.'
          [[ -z $fragment_session || $fragment_session == "${param#s=}" ]] || fail 2 'Conflicting sessions in fragment.'
          fragment_session=${param#s=}
          ;;
        card=*) [[ ${param#card=} =~ ^[1-9][0-9]*$ ]] || fail 2 'Invalid card in board fragment.' ;;
        *) fail 2 'Unsupported board fragment.' ;;
      esac
    done
    [[ -n $fragment_session ]] || fail 2 'Board fragment must include a session.'
  fi
  [[ -z $path_session || -z $fragment_session || $path_session == "$fragment_session" ]] || fail 2 'Conflicting sessions in URL.'
  app_url=$base; url_session=${path_session:-$fragment_session}
}
discover_app() {
  local tmp code received now
  local cache_base=${XDG_CACHE_HOME:-${HOME:?HOME or XDG_CACHE_HOME is required}/.cache}
  [[ $cache_base == /* ]] || cache_base=${HOME:?HOME is required for relative XDG_CACHE_HOME}/.cache
  local cache_dir=$cache_base/nexus-board
  mkdir -p "$cache_dir"; chmod 700 "$cache_dir"
  tmp=$(mktemp "$cache_dir/.discovery.XXXXXX") || fail 3 'Cannot stage discovery.'
  discovery_temp=$tmp
  if ! code=$(curl --disable --globoff --silent --show-error --connect-timeout 10 --max-time 30 --max-filesize 65536 --header 'Accept: application/json' --output "$tmp" --write-out '%{http_code}' "$app_url/nexus-board.json"); then
    fail 3 'Discovery transport failed; saved discovery retained for inspection only (no fallback).'
  fi
  [[ $code == 200 ]] || fail 3 "Discovery HTTP $code; redirects are not followed; saved discovery retained for inspection only (no fallback)."
  [[ $(wc -c < "$tmp") -le 65536 ]] || fail 3 'Discovery response exceeds 64 KiB.'
  jq -e 'type=="object" and .schema==1 and (.messagingUrl|type=="string")' "$tmp" >/dev/null || fail 3 'Invalid discovery response or unsupported schema.'
  received=$(jq -r .messagingUrl "$tmp")
  discovered_server=$(normalize_url "$received") || fail 3 'Invalid discovered messaging URL.'
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  jq -n --arg app "$app_url" --arg server "$discovered_server" --arg at "$now" '{schema:1,appUrl:$app,messagingUrl:$server,discoveredAt:$at}' > "$tmp"
  discovery_file=$cache_dir/$(jq -rn --arg s "$app_url" '$s|@uri').json
  mv -f -- "$tmp" "$discovery_file" || fail 3 'Cannot persist discovery.'
  discovery_temp=
}

# Bound URLs keep their original spelling and therefore their credential namespace.
# Only legacy-compatible empty ports and dot paths are tolerated; never userinfo,
# query/fragment, backslashes or shell-unsafe characters that could change authority.
normalize_bound_url() { normalize_url "$1" bound; }
