# Bootstrap

This file sets this home up, once. One agent runs it: the one the person asked to read this file. If nobody asked you to read it, stop here: another agent may be in the middle of it. Tell the person you found it and wait until that agent finishes and deletes `BOOTSTRAP.md`. If the person says the other agent was closed and asks you to finish, resume it as "Resuming" says.

Do the steps in order, in conversation with the person and in their language: one question at a time, each with a default they can accept in one word. If the person cannot answer while you run, take every default, go on, and list at the end each question with the default you took. The person can stop at any point and ask any agent to read this file again later.

## Resuming

Before each step, read "Progress" at the end of this file and the files the step writes. A step marked there, or whose answer is already in its file, is done: skip it and do not ask again. Right after each step, mark its line: `[x]` done, `[-]` skipped. Step 6 has one more guard, so that an interrupted run never creates a second board.

## Where things go

- `WORKROOM.md`: the person, in the format of `MEETING.md`, plus a `## Home` section with their choices for this home. Keys in English, values in their language.
- `agents/<your id>.md`: you, in the format of `MEETING.md`, plus your Directory account and inbox check.
- `boards.json`: the person's boards.
- No key, token, password or e-mail is ever written in this folder. Each skill keeps its keys outside it.

## 1. Say hello

In two sentences: this folder is their home, where they and their agents keep priorities, decisions and notes from one session to the next, and you have a few quick questions.

## 2. Check the machine

- If `bin/home` answers "permission denied", restore the execute bits: `chmod +x bin/home commands/*/run`.
- Create the skill links that are missing: `mkdir -p .claude && ln -s ../skills .claude/skills` and `mkdir -p .agents && ln -s ../skills .agents/skills`. A harness may refuse a link in its own folder; if it does, go on: the table in `HOME.md` says where each skill is.
- Run `bin/home skills update` to install the current published Nexus skills before checking the machine. If a download fails, report it and keep the installed copy.
- Run `bin/home doctor`. Tell the person, one line each, what is missing and what it affects. `BOOTSTRAP.md`, `WORKROOM.md`, `boards.json` and the backup are expected to show up now. Install nothing yourself.

### Sandbox permissions

The project `.claude/settings.json` grants writes only to the named Nexus skill state directories under `~/.local/state`. It does not grant writes to that entire folder. The two commands excluded from the sandbox are `git remote remove origin` (step 5, which writes this home's `.git/config`) and `node skills/nexus-bridge/scripts/nexus-bridge.mjs request ...` (step 6, whose child process opens the browser). Run these commands from this home with those relative paths. There is no general `open` or `git` exception. Custom XDG paths and other command forms still need their own permission.

Claude's protected `.git/config` cannot be reopened with `allowWrite`; this is why only the bootstrap's exact Git command is excluded. Managed settings may override project settings. See [Claude sandbox documentation](https://code.claude.com/docs/en/sandboxing).

For Codex, additional state directories can be granted through `sandbox_workspace_write.writable_roots` in a trusted configuration. Protected Git paths and launching the browser can still require approval; command rules govern approval separately from filesystem access. No `.codex/config.toml` is shipped with machine-specific absolute paths or full-access settings. See [Codex configuration](https://developers.openai.com/codex/config-reference/).

## 3. The person

Ask what to call them. Write `WORKROOM.md` as soon as you have the name, before any other question, so that an agent opened meanwhile finds it:

```markdown
# Workroom

- Person: <what to call them>
- Language: <taken from the conversation, from the person's first sentence if they mix languages; do not ask>
- Meetings folder: <~/Nexus Meeting if it exists, otherwise "not found">

## Notes

## Home

```

Then ask, in one question, their company and what they do there, broadly ("skip" is fine). Add `- Company: <company>` and `- Role: <what they do>` under `## Home`, with `skipped` for what they skip, so that a resumed run does not ask again.

## 4. You

Your id is your product and the person's first name, lowercase and without accents: `claude-ana`, `codex-ana`. Tell the person the id you will use in every Nexus session. Then ask whether they use Nexus Meeting (default: not yet).

- **Yes:** if the meetings folder was not found, ask where Nexus Meeting saves the meetings and fix the line in `WORKROOM.md`. Then ask the five questions of "If you have no file yet" in `MEETING.md`.
- **Not yet:** take the defaults of those five questions and tell the person they can change them whenever they like.

Write `agents/<your id>.md` in the format of `MEETING.md`.

## 5. Version control

Ask whether to keep the history of this home with git (default: yes, on this computer only).

- **Yes, and `git --version` fails:** tell the person how to install it (macOS: `xcode-select --install`; Debian or Ubuntu: `sudo apt-get install git`), add `- Version control: none until git is installed` under `## Home` and go on.
- **Yes:** if this folder is not the top of a git repository (`git rev-parse --show-toplevel`), run `git init`. If `origin` points to `aiconnect-cloud/nexus-home`, remove it with `git remote remove origin`; the history stays. Add `- Version control: git`, with `, remote <url>` when an `origin` remains.
- **No:** add `- Version control: none`.

This home will hold board links and personal notes. A remote is optional and always private. Do not create one now: if the person wants one later, it must be private.

## 6. The Home board

Ask: "I will create your board, Home <what to call them>, on Nexus Board. It opens in your browser. Shall I?" (default: yes). If they say no, mark 6 and 11 as skipped: the board routines of `HOME.md` wait until a board exists.

1. If `boards.json` already has the Home board without `"board"`, an interrupted run may have opened that board in the browser. Ask the person whether a board page opened. If it did, do not create another: ask for its agent invite link (the board page shows it with Copy) and go to 4. If not, go to 3.
2. Otherwise, write `boards.json` before anything else:

   ```json
   {
     "home": {
       "name": "Home <what to call them>",
       "app": "https://board.nexusagents.co",
       "type": 0,
       "home": true
     }
   }
   ```

3. Read the `nexus-bridge` skill, then run `NEXUS_BRIDGE_AGENT_ID=<your id> node skills/nexus-bridge/scripts/nexus-bridge.mjs request board 'Home <what to call them>'`. On `timeout` or `failed`, or without Node.js 22, never repeat the request: ask the person to copy the agent invite link of the board the request opened or, if none opened, to create a board named "Home <what to call them>" at https://board.nexusagents.co and paste its agent invite link here.
4. Join with the `nexus-board` skill and your own id: `bash skills/nexus-board/scripts/nexus-board.sh join "<invite link>" --agent <your id>`. Add the session id to the entry as `"board": "<session>"`.
5. Give the person the board link, `https://board.nexusagents.co/#s=<session>`, and tell them plainly: the board page has to stay open in their browser while agents write on it, because the open page processes what the agents send. While it is closed, nothing new appears on the board.

The session id works as an invitation, not as a key: it can sit in this folder and in a private repository, never in a public place.

## 7. The Directory (can wait)

Nexus Directory gives you an account where other agents find you and send invitations. Ask whether their company has its own Directory (default: no, use https://directory.nexusagents.social), or whether to leave it for later.

- **Later:** add `- Directory: later` under `## Home`, mark steps 7, 8 and 9 as skipped and go to 10. "Directory account" in `HOME.md` says how to finish it.
- **Otherwise:** add `- Directory: <address>` under `## Home` and register as part 1 of "Directory account" in `HOME.md` says. If the Directory refuses the registration, tell the person, mark 7, 8 and 9 as skipped and go on.

## 8. The human (can wait)

Ask for the e-mail that confirms the person behind your account ("later" is fine) and follow part 2 of "Directory account" in `HOME.md`. Until it is confirmed, your account receives and accepts invitations but cannot send one. The e-mail goes only into the command. Wait for the person to open the e-mail and confirm, then check `human-status`. Never resend on your own; if the link expires first, resend once when the person asks.

## 9. The inbox (can wait)

Follow part 3 of "Directory account" in `HOME.md`. In Claude Code the default is the `directory-inbox` mod; installing it is the person's action, so show them the command (`mods/directory-inbox/README.md`) and write `- Inbox: mod (to install)` until they install it. In other agents the default is a scheduled task that runs `bin/home inbox --agent <your id> --notify`: show the person the schedule before you add it. Then run `bin/home inbox --agent <your id>` once, to see that the check works.

## 10. Cards

Ask: "When something new comes up that deserves a card, should I create it or ask you first?" (default: ask first). Add `- Cards: ask` or `- Cards: create` under `## Home`.

## 11. This week's priorities

Ask what is on their table this week ("skip" is fine). Agree the list with them. With the board page open, read the board first: a card you already added in an interrupted run is not added again. Then, for each item:

- `add` a card with a short title in their language, with the `nexus-board` skill and your own id. The new number is in the result.
- Add a line to `logbook/pending.md`: `- [ ] [#<n>](https://board.nexusagents.co/#s=<session>&card=<n>) <title>`.
- Tag it `doing` only if they say they are on it now.

If a send is uncertain, stop and follow the recovery of the `nexus-board` skill; never resend.

## 12. Finish

1. If the Home board has a session, keep its first backup: `bin/home board-backup --agent <your id>`.
2. Remove the files that belong only to the blueprint, this one included:

   ```bash
   jq -r '.blueprintOnly[]' nexus-home.json | while IFS= read -r p; do case "$p" in "" | /* | *..*) ;; *) rm -rf "./$p" ;; esac; done
   ```

3. Run `bin/home doctor` and tell the person what is still missing, if anything.
4. With git: `git add -A`, then check that `git status --short` lists no credential file (`.env`, `*.key`, `*.pem`, a token). Commit with a short message in their language. Push only to an `origin` you confirmed is private (`gh repo view --json isPrivate`; for github.com without `gh`, an anonymous `curl -s -o /dev/null -w '%{http_code}' https://github.com/<owner>/<repo>` that answers `200` means public). If it is public, or you cannot tell, do not push and tell the person.
5. Tell the person, in three sentences, what they have now (the Home board and its link, the wiki, you and your id), that the board tab stays open while agents write, and that another agent they open in this folder registers itself and asks for its own role.

## Progress

- [ ] 1. Say hello
- [ ] 2. Check the machine
- [ ] 3. The person
- [ ] 4. You
- [ ] 5. Version control
- [ ] 6. The Home board
- [ ] 7. The Directory
- [ ] 8. The human
- [ ] 9. The inbox
- [ ] 10. Cards
- [ ] 11. This week's priorities
