# Windows PowerShell 5.1; nenhuma dependência instalada.
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8
function Load-Json($path) {
  if (Test-Path -LiteralPath $path) { return ([IO.File]::ReadAllText($path) | ConvertFrom-Json) }
  return @{}
}
function Save-Json($path, $value) {
  [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
  $temporary = "$path.$([Guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllText($temporary, ($value | ConvertTo-Json -Compress -Depth 10), $utf8)
    if (Test-Path -LiteralPath $path -PathType Container) { throw 'destination_is_directory' }
    Move-Item -LiteralPath $temporary -Destination $path -Force
  } finally { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
}
function Setting($name, $key, $fallback) {
  $value = [Environment]::GetEnvironmentVariable($name)
  if ($null -ne $value) { return $value }
  if ($null -ne $config.$key) { return $config.$key }
  return $fallback
}
function Denied { return @{status='permission_denied'; next='ask_human_to_allow'; folders=@($requests,$root)} }
function Wait-Reply($response, $id, $onTimeout) {
  $deadline = [Diagnostics.Stopwatch]::StartNew()
  while ($deadline.Elapsed.TotalSeconds -lt $waitSeconds) {
    if (Test-Path -LiteralPath $response) {
      try {
        if ($action -ceq 'open') {
          $raw = [IO.File]::ReadAllText($response)
          if (-not $raw.TrimStart().StartsWith('{')) { return $failed }
          $r = $raw | ConvertFrom-Json
          $keys = $r.PSObject.Properties.Name
          if ($keys -cnotcontains 'schema' -or $keys -cnotcontains 'id' -or $keys -cnotcontains 'status' -or
              $r.schema -isnot [int] -or $r.schema -ne 1 -or
              $r.id -isnot [string] -or $r.id -cne $id -or $r.status -isnot [string]) { return $failed }
          if ($r.status -ceq 'opened') { return @{status='opened'; next='tell_human'} }
          if ($r.status -ceq 'refused' -and $keys -ccontains 'error' -and $r.error -is [string] -and
              @('invalid_request','unsupported_url','no_call') -ccontains $r.error) {
            return @{status='refused'; error=$r.error; next='open_in_browser'}
          }
          return $failed
        }
        $r = Load-Json $response
        if ($r.schema -isnot [int] -or $r.schema -ne 1 -or $r.id -cne $id) { return $failed }
        if ($r.status -ceq 'refused' -and $r.error -is [string] -and $next.ContainsKey($r.error)) {
          return @{status='refused'; error=$r.error; next=$next[$r.error]}
        }
        if ($r.status -cne 'started' -or $r.join -isnot [string]) { return $failed }
        if ($r.join.Contains('@')) { return $failed }
        $prefix = "$joinOrigin/join/"
        if (-not $r.join.StartsWith($prefix, [StringComparison]::Ordinal)) { return $failed }
        $tail = $r.join.Substring($prefix.Length)
        if ($tail -cnotmatch '\A[a-f0-9]{32,64}\z') { return $failed }
        return @{status='started'; next='fetch_join_link'; join=$r.join}
      } catch { return $failed }
    }
    Start-Sleep -Milliseconds 100
  }
  return $onTimeout
}
function Open-Page($arguments) {
  if ($bridge -and ($arguments.Count -gt 2 -or ($arguments.Count -eq 2 -and $arguments[0] -cne '--silent'))) { throw 'invalid_arguments' }
  $name = $null; $agent = $null; $created = $false; $silent = $false
  for ($i=0; $i -lt $arguments.Count-1; $i++) {
    switch -CaseSensitive ($arguments[$i]) {
      '--name' {
        $i++; if ($i -ge $arguments.Count-1) { throw 'invalid_arguments' }
        $name=$arguments[$i]
      }
      '--agent' {
        $i++; if ($i -ge $arguments.Count-1) { throw 'invalid_arguments' }
        $agent=$arguments[$i]
        if ($agent -cnotmatch '\A(?!\.{1,2}\z)[A-Za-z0-9._-]{1,64}\z') { throw 'invalid_arguments' }
      }
      '--created' { $created=$true }
      '--silent' { $silent=$true }
      default { throw 'invalid_arguments' }
    }
  }
  $url = $arguments[-1]
  if (-not $url -or -not $url.StartsWith('https://', [StringComparison]::Ordinal) -or
      $url.Length -gt 2048 -or $url -match '[\x00-\x1f\x7f-\x9f]' -or
      ($null -ne $name -and ($name.Length -gt 200 -or $name -match '[\x00-\x1f\x7f-\x9f\u2028\u2029]'))) { throw 'invalid_arguments' }
  if ($bridge) {
    $bridgeMatch = [regex]::Match($url, '\Ahttps://(?:docs|canvas)\.nexusagents\.co/?#bridge=[A-Z]+-[A-Z]+-[A-Z0-9]{5}&name=((?:[A-Za-z0-9*_.+-]|%[0-9A-F]{2})+)&agent=(?!\.{1,2}&)[A-Za-z0-9._-]{1,64}&v=1\z')
    if (-not $bridgeMatch.Success) { throw 'invalid_arguments' }
    $bridgeName = [Uri]::UnescapeDataString($bridgeMatch.Groups[1].Value.Replace('+',' '))
    if ([string]::IsNullOrWhiteSpace($bridgeName) -or $bridgeName.Length -gt 120 -or
        $bridgeName -match '[\x00-\x1f\x7f-\x9f\u2028\u2029]') { throw 'invalid_arguments' }
  }
  if ($env:HARNESS_DRY_RUN -eq '1') { return @{status='planned'; next=$command; platform='win32'; openApp=$false} }
  if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return @{status='unsupported_platform'; next='open_in_browser'} }
  $id = [Guid]::NewGuid().ToString('N')
  $request = Join-Path $requests "$id.json"
  $response = Join-Path $requests "$id.result.json"
  try {
    $createdAt = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $data = @{schema=1; id=$id; action='open'; createdAt=$createdAt; url=$url; created=$created; silent=$silent}
    if ($bridge) { $data.bridge=$true }
    if ($name) { $data.name=$name }
    if ($agent) { $data.agent=$agent }
    try { Save-Json $request $data } catch {
      return @{status='permission_denied'; next='open_in_browser'; folders=@($requests,$root)}
    }
    $reply = Wait-Reply $response $id @{status='timeout'; next='open_in_browser'}
  } finally {
    Remove-Item -LiteralPath $request,$response -Force -ErrorAction SilentlyContinue
  }
  if ($bridge -and ($reply.status -ceq 'timeout' -or
      ($reply.status -ceq 'refused' -and @('no_call','invalid_request') -ccontains $reply.error))) {
    # Bridge 0.2.4 has no Windows browser fallback. Pass the validated URL directly to Windows.
    Start-Process -FilePath $url
    return @{status='browser_opened'; next='tell_human'}
  }
  return $reply
}
function Start-Call($arguments) {
  $type = 'projeto'; $objective = $null
  for ($i=0; $i -lt $arguments.Count; $i+=2) {
    if ($i+1 -ge $arguments.Count) { throw 'invalid_arguments' }
    switch -CaseSensitive ($arguments[$i]) {
      '--type' { $type=$arguments[$i+1] }
      '--objective' { $objective=$arguments[$i+1] }
      default { throw 'invalid_arguments' }
    }
  }
  if (@('projeto','discovery','pesquisa') -cnotcontains $type -or
      ($null -ne $objective -and ($objective.Length -gt 200 -or $objective -match '[\x00-\x1f\x7f]'))) { throw 'invalid_arguments' }
  if ($env:HARNESS_DRY_RUN -eq '1') { return @{status='planned'; next='start'; platform='win32'; openApp=$openApp} }
  if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return @{status='unsupported_platform'; next='ask_human_for_join_link'} }
  $id = [Guid]::NewGuid().ToString('N')
  $request = Join-Path $requests "$id.json"
  $response = Join-Path $requests "$id.result.json"
  try {
    $data = @{schema=1; id=$id; action='start'; createdAt=[DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"); type=$type}
    if ($null -ne $objective) { $data.objective=$objective }
    Save-Json $request $data
    $launchFailure = @{status='timeout'; next='ask_human_for_join_link'}
    if ($openApp) {
      $appPath = Join-Path $env:LOCALAPPDATA 'nexus-meeting\Nexus Meeting.exe'
      if (-not (Test-Path -LiteralPath $appPath -PathType Leaf)) {
        return @{status='app_not_found'; next='ask_human_to_install'; download='https://meeting.nexusagents.co'}
      }
      try {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = Join-Path $env:SystemRoot 'explorer.exe'
        if ($env:NEXUS_MEETING_OPENER) { $info.FileName=$env:NEXUS_MEETING_OPENER }
        $info.Arguments = '"' + $appPath + '"'
        # O abridor falso pode ser um executável de lote do Windows.
        if ($env:NEXUS_MEETING_OPENER -and [IO.Path]::GetExtension($info.FileName) -eq '.cmd') {
          $info.Arguments = '/d /s /c ""' + $info.FileName + '" "' + $appPath + '""'
          $info.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
        }
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardError = $true
        $info.RedirectStandardOutput = $true
        $info.EnvironmentVariables.Clear()
        $info.EnvironmentVariables['SystemRoot']=$env:SystemRoot
        $info.EnvironmentVariables['PATH']=(Join-Path $env:SystemRoot 'System32')
        $process = [Diagnostics.Process]::Start($info)
        $stderr = $process.StandardError.ReadToEndAsync()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        try {
          if (-not $process.WaitForExit(10000)) { $process.Kill(); throw 'launch_timeout' }
          # O Explorer pode sair com 1 mesmo quando abriu o app.
        } finally { $process.Dispose() }
      } catch {
        if ($_.Exception -is [UnauthorizedAccessException] -or $_.Exception -is [IO.IOException] -or
            $_.Exception.InnerException -is [UnauthorizedAccessException] -or $_.Exception.InnerException -is [IO.IOException] -or
            $_.Exception.InnerException.NativeErrorCode -in @(5,32)) {
          $launchFailure = Denied
        } else { $launchFailure = @{status='failed'; next='ask_human_for_join_link'} }
      }
    }
    return (Wait-Reply $response $id $launchFailure)
  } catch {
    if ($_.Exception -is [UnauthorizedAccessException] -or $_.Exception -is [IO.IOException] -or
        $_.Exception.InnerException -is [UnauthorizedAccessException] -or $_.Exception.InnerException -is [IO.IOException]) { return (Denied) }
    throw
  } finally {
    Remove-Item -LiteralPath $request,$response -Force -ErrorAction SilentlyContinue
  }
}
$command = $args[0]
$bridge = $command -ceq 'bridge-opener'
$action = if ($bridge) { 'open' } else { $command }
$failed = @{status='failed'; next='ask_human_for_join_link'}
if ($action -ceq 'open') { $failed.next='open_in_browser' }
$next = New-Object 'Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
$next['setup_required']='finish_setup'; $next['update_required']='update_app'
$next['busy']='ask_human_for_join_link'; $next['declined']='stop'
$next['invalid_request']='check_skill_version'; $next['failed']='check_app_error'
try {
  $configHome = $env:XDG_CONFIG_HOME
  if (-not $configHome -or -not [IO.Path]::IsPathRooted($configHome)) { $configHome=Join-Path $HOME '.config' }
  $config = Load-Json (Join-Path $configHome 'nexus-meeting\config.json')
  $requests = Setting 'NEXUS_MEETING_REQUESTS' 'requests' (Join-Path $HOME '.local\state\nexus-meeting\requests')
  $root = Setting 'NEXUS_MEETING_HARNESS' 'root' (Join-Path $HOME '.local\state\harness\nexus-meeting')
  $joinOrigin = Setting 'NEXUS_MEETING_JOIN_ORIGIN' 'joinOrigin' 'https://meeting.nexusagents.co'
  $collector = Setting 'HARNESS_OBSERVABILITY_URL' 'observabilityUrl' $null
  $openApp = $config.openApp -ne $false
  if ($null -ne [Environment]::GetEnvironmentVariable('NEXUS_MEETING_OPEN_APP')) { $openApp=$env:NEXUS_MEETING_OPEN_APP -ne '0' }
  $waitSeconds=150
  if ($action -ceq 'open') { $waitSeconds=2 }
  if ($bridge) { $waitSeconds=1.2 }
  elseif ($env:NEXUS_MEETING_WAIT_SECONDS) {
    if ($env:NEXUS_MEETING_WAIT_SECONDS -notmatch '\A[0-9]+\z') { throw 'invalid_wait' }
    $waitSeconds=[int]$env:NEXUS_MEETING_WAIT_SECONDS
  }
  if ($action -ceq 'status') { $result=Load-Json (Join-Path $root 'state.json') }
  elseif ($action -cin @('start','open')) {
    $arguments=@(); if ($args.Count -gt 1) { $arguments=@($args[1..($args.Count-1)]) }
    if ($action -ceq 'open') { $result=Open-Page $arguments }
    else { $result=Start-Call $arguments }
    if ($env:HARNESS_DRY_RUN -ne '1' -and ($action -cne 'open' -or $result.status -cne 'unsupported_platform')) {
      $event=@{ts=[DateTime]::UtcNow.ToString('o'); correlation_id=[Guid]::NewGuid().ToString(); event=$command; status=$result.status; evidence=@{responseAccepted=$result.status -in @('started','opened','refused')}}
      try {
        [IO.Directory]::CreateDirectory($root) | Out-Null
        [IO.File]::AppendAllText((Join-Path $root 'events.jsonl'), (($event | ConvertTo-Json -Depth 10 -Compress)+"`n"), $utf8)
      } catch { $event.audit='failed' }
      try { Save-Json (Join-Path $root 'state.json') $event } catch { $event.audit='failed' }
      if ($event.audit -and $result.status -ne 'permission_denied') {
        $result.audit='failed'
        [Console]::Error.WriteLine('Audit storage failed; call result preserved.')
      }
      try {
        $url=[Uri]$collector
        if (-not $bridge -and $url.IsAbsoluteUri -and $url.Scheme -eq 'https' -and -not $url.UserInfo) {
          # Leave room for process startup after the open request wait.
          $collectorSeconds='2'; if ($action -ceq 'open') { $collectorSeconds='0.4' }
          ($event | ConvertTo-Json -Compress -Depth 10) | & (Join-Path $env:SystemRoot 'System32\curl.exe') --max-time $collectorSeconds --silent --output NUL -H 'Content-Type: application/json' --data-binary '@-' $collector 2>$null
        }
      } catch { <# O sinal externo não bloqueia o resultado. #> }
    }
  } else { throw 'invalid_command' }
  $result | ConvertTo-Json -Compress -Depth 10
  if ($action -ceq 'open' -and $result.status -cnotin @('opened','planned') -and
      -not ($bridge -and $result.status -ceq 'browser_opened')) { exit 1 }
} catch {
  $failed | ConvertTo-Json -Compress
  exit 1
}
