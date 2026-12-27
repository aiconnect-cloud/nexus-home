# Changelog

Versions of the Nexus Home blueprint, newest first. Entries are added under `[Unreleased]` and move to the new version at a release. Maintainer instructions: [CONTRIBUTING.md](https://github.com/aiconnect-cloud/nexus-home/blob/main/CONTRIBUTING.md). Your agent never writes here: your own history lives in your home.

## [Unreleased]

### Changed

- Day events: `HOME.md` and `docs/day-events.md` now say that the person approves an event once, when it is created or changed, and that it then runs every time without another question.

## [0.2.0] - 2026-12-27

### Added

- Day events: a program in `events/morning-brief/`, `events/call-wrap-up/` or `events/daily-wrap-up/` runs when that moment is saved, and only a failure or a first run gets a line. New command `bin/home events`, new page `docs/day-events.md`, and `bin/home update` never touches `events/`.
- Response destinations in `HOME.md` and both READMEs: simple answers in the terminal or Nexus Meeting, longer answers published on Nexus Scratchpad, ideation and documentation in Nexus Docs, and final material wherever the person chooses.

## [0.1.0] - 2026-12-10

### Changed

- The release data scan (`maintainers/scan.sh`) also reads the commit messages since the last tag, which go public with the history.
- The default Nexus Directory is now the public one, https://directory.nexusagents.social, open to any e-mail domain (`BOOTSTRAP.md`, `HOME.md` and both READMEs). A company Directory is still set with `- Directory:` in `WORKROOM.md`.
- Activation updates the published Nexus skills before running doctor. Bundled Meeting, Bridge and Board are now 0.11.0, 0.2.4 and 0.10.0.
- Bundled `nexus-directory-agent` is now 0.2.2: registration saves the credential path relative to its configuration folder, so a moved or copied home keeps its Directory account.
- Claude sandbox permissions cover the named Nexus state folders, the bootstrap's exact `git remote remove origin` and the Bridge `request` command. Bootstrap explains the Codex equivalent and remaining approvals.
- Inbox accepts exact agent ids without hyphens; the Claude mod also finds a custom id marked `Inbox: mod`, refusing ambiguous selection.
- Doctor checks the active Node version and names the four skills requiring Node 22+, without searching version managers or requiring Node for the rest of the home.
- After-call and wrap-up guidance offers Grilling for decision confirmation; the wrap-up self-check uses isolated fixtures even in an existing home. The maintainer link above survives bootstrap cleanup.

### Added

- The day: `bin/home day` (with its self-check), the skills `morning-brief` and `daily-wrap-up`, the session hooks in `.claude/settings.json` and `.codex/hooks.json`, and the optional `morning-brief` mod. The Morning Brief comes once a day in the first session after the day start, the agent offers the Daily Wrap-up once after the day close, and the hours live under `## Home` in `WORKROOM.md`. `README.md` and `README.pt-BR.md` explain it in "Your day".
- Repository skeleton: `README.md` and `README.pt-BR.md`, `LICENSE` (MIT), this changelog, `CONTRIBUTING.md`, `.gitignore`, the `.claude/skills` and `.agents/skills` links to `skills/`, and the first `nexus-home.json` manifest.
- Rules and wiki skeleton: `AGENTS.md` (a pointer, with empty house rules), `CLAUDE.md`, `HOME.md` (the rules of the home), `MEETING.md` copied byte for byte from Nexus Meeting v0.10.0 with `maintainers/sync-meeting.sh` and its origin in `nexus-home.json`, `TEMPLATE.md`, `INDEX.md`, the wiki folders, `raw/`, `logbook/pending.md` and `backups/boards/`.
- Command line: `bin/home` (Bash 3.2 and Linux, no `readlink -f`), `commands/README.md`, and the commands `doctor`, `log`, `wiki-index`, `check-links` and `skills` (`skills update` replaces outdated Nexus skills and installs a missing one), each with a self-check in `test.sh`.
- Skills: the seven Nexus app skills from SkillSafe (`nexus-meeting` 0.10.0, `nexus-bridge` 0.2.3, `nexus-board` 0.9.1, `nexus-docs` 0.3.0, `nexus-canvas` 0.14.0, `agentic-grilling` 0.5.2, `nexus-directory-agent` 0.2.1), listed in `nexus-home.json`, plus the home's own `logbook` and `home-cli`.
- Home board: the `board-backup` command (`state.json` and `cards.md` in `backups/boards/<board>/<date>/`, with no key and `k=` redacted; `--session` and `--name` for a board outside `boards.json`) and the `home-board` skill (card cycle, pending items, a board of its own, backup, and the restore on a new board with `restore.sh plan` and `restore.sh pending`), each with a self-check. In `HOME.md`, a card is a priority for the company, and the operational steps of a card are its pending items, not cards.
- Wiki skills: `wiki-search` (the index, the text with `rg` or `grep`, then the sources in `raw/`; answers cite the page and its date; no vector database) and `wrap-up` (a meeting from the meetings folder into `raw/calls/` and `wiki/calls/`, or a conversation summarized first in `raw/sessions/` and written to `wiki/sessions/` only with a decision or an action item; important decisions confirmed with the person, three or more offered through Agentic Grilling; pending items, `wiki-index`, `check-links`, and a commit only with git), with a self-check of the page format, the index, the links and the plain-text search. New folders `raw/calls/`, `raw/sessions/` and `wiki/sessions/`; `doctor` requires the two skills.
- Bootstrap: `BOOTSTRAP.md`, twelve steps in the person's language, one question at a time with a one-word default: the machine check (execute bits, skill links, `doctor`), the person, the agent, version control, the Home board through Nexus Bridge or a pasted invite, the Directory account, the human confirmation and the inbox check (these three can wait), the cards preference, the first priorities, and the finish. It resumes from its "Progress" list and the files each step writes, and `boards.json` holds the Home board before it is requested, so an interrupted run never creates a second one. It writes no key, token or e-mail in the folder, removes an `origin` that points to the blueprint, and pushes only to a remote confirmed private. At the end it keeps a first board backup and removes the blueprint-only files, itself included (`BOOTSTRAP.md` joins `blueprintOnly`; `maintainers/test-bootstrap.sh` checks that line). `HOME.md` gains "Directory account", so the steps left for later can be finished, with one Directory profile per account outside the folder. `doctor` warns while `BOOTSTRAP.md` exists and wants the Home board with a session.
- Directory inbox: the `inbox` command reads the account from `agents/<id>.md` and its profile outside the folder, and shows each new invitation once (`--agent claude` stands for the only `claude-*` agent with an account); `--notify` gives a scheduled task a desktop notice and leaves the invitation for the agent, and `--json` answers the mod. The `directory-inbox` mod for Claude Code in `mods/`, with no fixed profile, installed from this repository's marketplace (`.claude-plugin/marketplace.json`). `HOME.md` and step 9 of the bootstrap say how to turn the check on in each harness. Self-checks for the command and a test for the mod.
- Updates: `bin/home update` brings the latest release (or `main` while there is none) with `curl` and `tar`, checks every file against the downloaded manifest, replaces untouched blueprint files, saves `<file>.new` next to an edited one, removes an untouched file the blueprint dropped and never touches the person's files, the seeds, the blueprint-only files or the Nexus skills; `--dry-run` changes nothing. `maintainers/manifest.sh` records the hash of every blueprint file and the version of each Nexus skill in `nexus-home.json`, which now lists the `seeds`; `--check` fails when it is out of date or `MEETING.md` was edited. `bin/home skills` takes the skills and their links from `nexus-home.json`, and `bin/home doctor` points at a `.new` file waiting.
- Release gate: `maintainers/test.sh` runs every self-check, the manifest check, the Nexus skill copies against SkillSafe and `maintainers/scan.sh`, which looks for keys, e-mails, home-folder paths, long hex ids and the names of a deny list kept outside the repository; reviewed findings in skill copies go in `maintainers/scan-allow.txt`.
- Logbook: on by default; `- Logbook: off` under `## Home` in `WORKROOM.md` turns it off, and `log.sh` then writes nothing.
