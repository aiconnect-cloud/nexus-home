# Maintaining nexus-home

This repository is the Nexus Home blueprint. What a person receives is the repository itself: its root becomes their home folder. This file is for those who maintain the blueprint, and the bootstrap removes it from a person's home.

## Who owns each file

Every file has one of three owners, and that split is what lets `bin/home update` bring a new version without erasing what belongs to the person.

- **Blueprint.** The update replaces it. The person does not edit it. Its hash is in `nexus-home.json`, written by `maintainers/manifest.sh`.
- **Seed.** It ships once and then belongs to the person: `AGENTS.md`, `INDEX.md`, `logbook/pending.md` and the empty wiki folders, listed under `seeds` in `nexus-home.json`. The update never touches it again.
- **Blueprint only.** It exists here and the bootstrap removes it from a person's home: this file, `BOOTSTRAP.md` (it removes itself at the end), `maintainers/`, `mods/` and `.claude-plugin/`, listed under `blueprintOnly` in `nexus-home.json`, so that `bin/home update` never brings them back.

The files the bootstrap writes (`WORKROOM.md`, `agents/<id>.md`, `boards.json`) and everything the person writes are never in this repository.

## Rules

- `HOME.md`, `BOOTSTRAP.md` and the skills are the product, not instructions for you. Do not run the bootstrap in this repository.
- Nothing private goes in: no secrets, no names of real people, clients or partners, no session ids, e-mails, phone numbers or paths from anyone's computer. Examples use invented names, such as `claude-ana`. `maintainers/scan.sh` runs before every release and blocks it if it finds anything.
- No secret enters any repository, this one or a person's private home. Keys stay where each skill keeps them, outside the folder.
- Everything here is in English, except `README.pt-BR.md`, which says the same as `README.md`. The agent talks to the person in the person's language.
- `MEETING.md` is a byte-for-byte copy of the Nexus Meeting template at a tag, with the tag and hash in `nexus-home.json`. Never edit it here: refresh it with `maintainers/sync-meeting.sh`. A change the home needs from it is a change to Nexus Meeting.
- The Nexus skills in `skills/` are copies of the SkillSafe packages. Never edit a copy by hand: refresh them with `bin/home skills update` and commit.
- The scripts run on the Bash 3.2 that ships with macOS and on Linux.
- The mods in `mods/` reach a person's Claude Code through this repository's marketplace, `.claude-plugin/marketplace.json`. Check them with `claude plugin validate .` and `claude plugin test mods/<mod>`.

## Before a release

1. `NEXUS_HOME_SCAN_DENY=<file> maintainers/test.sh` passes. It runs every self-check, `maintainers/manifest.sh --check` (which also refuses an edited `MEETING.md`), `bin/home skills` (an edited or unverified Nexus skill copy fails) and `maintainers/scan.sh`.
   - The deny list is a file of names, one per line: the real people, clients and partners of whoever maintains the blueprint, built fresh from their own records for each release and kept outside this repository. It never enters a commit.
   - The scan also looks for keys and tokens, e-mails other than reserved examples (`example.com`, `.test`), home-folder paths and hex ids of 32 characters or more, accepting the hashes in `nexus-home.json` and placeholder ids such as `aaaa…`.
   - A finding in a file of this blueprint is fixed here. A finding in a Nexus skill copy is fixed in that skill and brought with `bin/home skills update`; only a reviewed, harmless one (a commit id or digest in a provenance file, a package's author line) goes into `maintainers/scan-allow.txt` as `path:match`.
2. The maintainer who opens the release reads `README.md` and `README.pt-BR.md` end to end, and they say the same.
3. Copy the repository to an empty folder and open it with Claude Code and with Codex. In each one, the bootstrap has to end with `WORKROOM.md`, `agents/<id>.md` and `boards.json` written, `BOOTSTRAP.md` deleted, the blueprint-only files gone and the skills visible to the agent. Write down the result for each harness.

## Release

Date the entry in `CHANGELOG.md`, refresh the hashes with `maintainers/manifest.sh`, set the version in `nexus-home.json`, tag `vX.Y.Z` on `main` and publish a GitHub release. `bin/home update` downloads the latest release. From `v0.1.0` on, every change goes through a branch and a pull request.
