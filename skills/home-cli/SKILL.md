---
name: home-cli
description: How to use bin/home, the single command line of this home, and how to create a new command in commands/. Use when the person asks to automate a routine, asks what commands exist, or when you are about to leave a loose script in the folder.
---

# The home command line

`bin/home <command>` runs `commands/<command>/run`. `bin/home help` lists every command with its description. Use it instead of loose scripts or absolute paths, so every agent in this folder does the same routines the same way.

## The commands that come with the home

| Command | What it does |
|---|---|
| `bin/home help` | Lists the commands, the person's included. |
| `bin/home doctor` | Checks the tools, the skill links, the skills, `WORKROOM.md`, `boards.json` and the age of the last board backup. Installs nothing. |
| `bin/home day open\|close --agent <your id>` | The material of the Morning Brief or the Daily Wrap-up; `--save <file>` records it in `logbook/day/<date>.md`; `check` is the session hook; `status` shows the day. Saving also runs the events of that moment. |
| `bin/home events` | The last result of each day event, the programs in `events/`; `run <moment>` runs the ones of a moment, and `--retry` only the ones that failed ([docs/day-events.md](../../docs/day-events.md)). |
| `bin/home log "<line>"` | Adds a line to today's logbook; with no argument, shows today; `-d YYYY-MM-DD` shows a day. |
| `bin/home board-backup --agent <your id>` | Saves every board of `boards.json` in `backups/boards/<board>/<date>/`: the state and a readable `cards.md`. |
| `bin/home inbox --agent <your id>` | Shows each new Nexus Directory invitation of your account once; `--notify` gives a scheduled task a desktop notice; `--json` answers the `directory-inbox` mod. |
| `bin/home wiki-index` | Rebuilds `INDEX.md` from the `name` and `description` of each wiki page. |
| `bin/home check-links [path...]` | Lists links that point to a missing file. |
| `bin/home skills` | Compares the Nexus skills with the published ones; `bin/home skills update [name...]` replaces the outdated ones and says which version became which. |
| `bin/home update [--dry-run]` | Brings the latest release of the blueprint files: an untouched one is replaced, an edited one stays and the new version lands next to it as `<file>.new`. Never touches the person's files, the seeds or the Nexus skills. |

## Create a command

1. Create `commands/<name>/`. The name is in English, lowercase, with hyphens.
2. Write `commands/<name>/run` in any language, with the shebang on the first line and the description, in English, as a comment on the second line. It is what `bin/home help` shows.
3. `chmod +x commands/<name>/run`. Nothing to build or register.
4. Use `HOME_ROOT`, which `bin/home` sets to the root of the home, instead of an absolute path.
5. A command with logic keeps a self-check in `commands/<name>/test.sh`, which runs with `/bin/bash` (the Bash 3.2 of macOS) and exits 1 when a case fails.

The interface (description, help, messages) is in English; what a command records follows the person's language. A command never prints or stores a secret: keys stay where each skill keeps them, outside the folder.

Ask the person before creating a command, and tell them its name when it is ready. A command of the person's is theirs: `bin/home update` never touches it.
