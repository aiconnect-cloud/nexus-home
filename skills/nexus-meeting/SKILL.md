---
name: nexus-meeting
description: Open Nexus Meeting and request a call on this computer when the human asks to start one, or create Docs and Canvas sessions and show Nexus app pages inside a running or paused recording.
metadata:
  version: "0.11.0"
---

# Nexus Meeting

Requires Nexus Meeting on the same computer. Uses only built-in macOS tools (/bin/bash 3.2) or Windows PowerShell 5.1; no dependencies to install.

## Start a call

Choose the command for this computer:

```sh
/bin/bash SKILL_DIR/scripts/nexus-meeting.sh start --type projeto --objective "One-line objective"
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "SKILL_DIR\scripts\nexus-meeting.ps1" start --type projeto --objective "One-line objective"
```

If Windows policy refuses the script, ask the human for the join link; do not change computer policy. Avoid double quotes inside the objective with PowerShell 5.1. In PowerShell, follow "Without a shell" on the join page, keep your key in memory, and use `curl.exe` (plain `curl` is an alias). The join page's shell script requires Bash.
Type is optional (`projeto`, `discovery`, `pesquisa`); objective is optional, one line, up to 200 JavaScript UTF-16 units. The app asks before recording until the human chooses otherwise. Sharing still requires the human to activate it.

Read the single JSON result:

| status               | next action                                                                                                                                                                                                                                       |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| started              | Fetch `join` and follow that page's instructions (`fetch_join_link`).                                                                                                                                                                             |
| refused              | Read `error`: `setup_required` → finish setup in the app; `update_required` → update it; `busy` → ask for the existing link; `declined` → stop without asking again; `invalid_request` → check the skill version; `failed` → check the app error. |
| timeout              | Ask the human for the join link.                                                                                                                                                                                                                  |
| permission_denied    | Ask the human to allow writing the returned `folders` and opening the app (`ask_human_to_allow`).                                                                                                                                                 |
| app_not_found        | Ask the human to install from `download`.                                                                                                                                                                                                         |
| unsupported_platform | Ask the human for the join link.                                                                                                                                                                                                                  |
| failed               | Ask the human for the join link.                                                                                                                                                                                                                  |

For Codex, ask your human for the missing permission. If the managed profile offers no approval, they can restart Codex with:

```sh
codex --sandbox workspace-write --add-dir "$HOME/.local/state/nexus-meeting" --add-dir "$HOME/.local/state/harness" -c sandbox_workspace_write.network_access=true
```

Network access is needed to fetch the join link and join the call. A blocked launch waits up to the normal response deadline: an already open app can still answer. Under Codex's macOS sandbox, LaunchServices can report an installed app as missing; that result asks for permission, not installation. Do not retry until your human has allowed it.

Never repeat `start` automatically: a late answer may have left recording running. Follow the join page for joining, focus and reading blocks.

If the result includes `audit: "failed"`, the call result still applies: use its link normally and report that local audit storage needs attention. The warning is also written to stderr; it never includes the link or objective.

## Show a page in the call

During a running or paused recording, show your human a Nexus Docs, Canvas, Board or Agentic Grilling page inside Nexus Meeting. Use the link you would give them, `--name` with its title and `--created` only when you created it in this meeting:

```sh
/bin/bash SKILL_DIR/scripts/nexus-meeting.sh open --name "Pilot plan" --created --agent <your id> <link>
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "SKILL_DIR\scripts\nexus-meeting.ps1" open --name "Pilot plan" --created --agent <your id> <link>
```

`opened` (exit 0) means Nexus Meeting accepted the existing link under "Opened". Use `--silent` to suppress feed/system notices and the new-item marker without announcing the registration. `opened` confirms acceptance, and the person can click to show the page. For an exit 1 result with `open_in_browser`, open the link in their default browser. `invalid_request` may mean Nexus Meeting or this skill is outdated. The command waits up to 2 seconds for a response. It never starts the app or a recording and keeps the link and title out of audit, scoreboard and collector.

## Create a Docs or Canvas session inside the call

When the person asks to create a Docs or Canvas session inside a running or paused recording, use the app skill's create command with the Meeting opener. Use Node.js 22+, Nexus Bridge 0.2.4 or later, and a creation-capable app skill (Nexus Docs 0.3.0 or Nexus Canvas 0.14.0 or later). Set the opener only for that creation. Use absolute paths to the installed skills from this build of Nexus Meeting.

On macOS:

```sh
opener=$(node -p 'JSON.stringify(["/bin/bash", process.argv[1], "bridge-opener"])' "MEETING_SKILL_DIR/scripts/nexus-meeting.sh")
NEXUS_BRIDGE_OPENER="$opener" node "DOCS_SKILL_DIR/scripts/nexus-docs.cjs" create "Pilot plan" --agent "YOUR-ID"
```

On Windows PowerShell 5.1:

```powershell
$previousOpener = $env:NEXUS_BRIDGE_OPENER
try {
  $env:NEXUS_BRIDGE_OPENER = ConvertTo-Json -Compress -InputObject @(
    'powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
    '-File', 'MEETING_SKILL_DIR\scripts\nexus-meeting.ps1', 'bridge-opener'
  )
  node 'DOCS_SKILL_DIR\scripts\nexus-docs.cjs' create 'Pilot plan' --agent 'YOUR-ID'
} finally {
  $env:NEXUS_BRIDGE_OPENER = $previousOpener
}
```

For Canvas, run `node CANVAS_SKILL_DIR/scripts/nexus-canvas.cjs new-session "Pilot plan" --agent "YOUR-ID"` with the same opener. Add `--silent` as a fixed opener argument after `bridge-opener` when you need silent registration. Bridge adds its one-use creation URL as the last argument. Keep this URL private.

The Meeting opener hands creation to a hidden Meeting page. Use the result of the create command to continue in the new session. If the Meeting is unavailable or the app version predates integrated creation, the configured creation opens in the default browser. If a browser-created session needs to appear in the recording, show its existing link using `open --created`. Avoid repeating a creation after a timeout because the session may already exist.

## Local configuration and governance

Configuration: `${XDG_CONFIG_HOME:-$HOME/.config}/nexus-meeting/config.json`. Environment variables override it: `NEXUS_MEETING_REQUESTS`, `NEXUS_MEETING_HARNESS`, `NEXUS_MEETING_OPEN_APP` (`0` disables launch), `NEXUS_MEETING_JOIN_ORIGIN`, `HARNESS_OBSERVABILITY_URL`. Config keys: `requests`, `root`, `openApp`, `joinOrigin`, `observabilityUrl`; Test-only environment variables: `NEXUS_MEETING_OPENER` is an executable receiving the standard opener arguments; `NEXUS_MEETING_WAIT_SECONDS` shortens the response deadline. On Mac, config values must be simple strings without quotes, backslashes or control characters, or booleans. Default join origin is `https://meeting.nexusagents.co`. Default requests live in `~/.local/state/nexus-meeting/requests`, regardless of XDG_STATE_HOME. Keep overrides private; the app must use the same request folder.

Dry-run: `HARNESS_DRY_RUN=1` validates and prints a plan without writes or launching. The app-disabled mode is for an already running development app. macOS uses `open -a "Nexus Meeting"` with a minimal environment. Windows checks `%LOCALAPPDATA%\nexus-meeting\Nexus Meeting.exe` and opens it through Explorer with a minimal environment. Explorer exit status does not decide success; the app response does. A configured test opener takes precedence. Other platforms return unsupported without writing.

The CLI arbiter verifies schema, request id and known status/refusal, plus the join origin/path for a started call. Unknown extra fields are ignored. Gate evidence (`responseAccepted`) is recorded in an append-only `events.jsonl` and disk scoreboard `state.json` under `~/.local/state/harness/nexus-meeting`, outside the join cleanup directory. `/bin/bash SKILL_DIR/scripts/nexus-meeting.sh status` (Mac) or `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "SKILL_DIR\scripts\nexus-meeting.ps1" status` (Windows) reads that disk scoreboard. Optional HTTPS observability sends only the sanitized event; collector failure never blocks the result. Neither audit, evidence, scoreboard nor collector contain objective, join link or request contents.

Requests are atomic private files (directory 700, files 600); response wait is 150 seconds for `start` and 2 seconds for `open`. Both files are removed on finish and interruption (SIGINT/SIGTERM on Mac, Ctrl+C on Windows). Modes 700/600 apply on Mac; Windows inherits profile permissions. Run the Mac tests with `node --test SKILL_DIR/tests/*.test.cjs`. Windows scenarios run with `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "SKILL_DIR\tests\windows-check.ps1"`. Both use temporary directories and a fake app. The scripts are deterministic.
