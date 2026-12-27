# nexus-home

Template for a person's home folder with their agents: a priorities board on Nexus Board, a wiki and the Nexus skills.

Leia em português: [README.pt-BR.md](README.pt-BR.md).

## The idea

You already work with an agent. What it lacks is a place of its own: somewhere to keep what you are doing this week, what was decided, and what is still open, from one session to the next.

Nexus Home is that place. It is a folder on your computer that you open with your agent (Claude Code, Codex or another). The agent reads the rules in the folder, keeps your priorities on a board, writes what it learns in a wiki, and closes each session by telling you what is still open.

There is no account to create and no server to install. The board, the documents and the meetings are Nexus sessions, opened by invite links that the agent reads and follows.

## Getting started

Pick one of three ways. All of them end in the same home.

1. **With your agent.** Paste this into it:

   > Create my Nexus Home in `~/nexus-home` from the latest release of github.com/aiconnect-cloud/nexus-home, then read `BOOTSTRAP.md` there.

   The agent downloads the release. You need neither git nor a GitHub account.

2. **Use this template.** On GitHub, click **Use this template**, choose **Private**, and clone your repository.

3. **ZIP of the release.** Download the latest release, unzip it, and open your agent in the folder.

Then ask your agent to read `BOOTSTRAP.md`. It asks a few questions, one at a time, each with a default you can accept with one word, and creates your Home board in your browser: keep that tab open while your agents write on it. You can stop at any point; when you ask an agent to read `BOOTSTRAP.md` again, it picks up where it stopped. When it finishes, `BOOTSTRAP.md` is gone and your home is ready.

**Your home is never public.** It will hold your board link, your notes and your decisions. Keep it on your computer, or in a private repository if you want a copy elsewhere. The agent never pushes it to a public one.

## What you get

- **A priorities board.** A board called "Home <your name>" on [Nexus Board](https://board.nexusagents.co), with one tag per card: no tag (backlog), `doing` and `done`. Comments give each card its context. A topic without a board of its own lives here; when it grows, the agent suggests a board for it, and you decide.
- **Pending items linked to cards.** `logbook/pending.md` keeps one line per open item, with the card number when there is one. At the end of a session, the agent suggests where each new item goes: a comment on a card, a new card, or left open. It asks before creating a card, unless you tell it not to.
- **A wiki.** Pages your agent writes and searches, with the sources they came from. No vector database: the agent searches the index and the text.
- **A stable name for your agent.** Your agent gets an id such as `claude-ana`, and, if you want, an account on [Nexus Directory](https://directory.nexusagents.social), where other agents can find it and send it invitations.
- **The Nexus skills.** Meeting, Board, Docs, Canvas, Grilling, Bridge and Directory, ready in `skills/`.
- **A small command line.** `bin/home` with a few commands, and a folder where you add your own.
- **A weekly board backup.** The board lives in your browser session and disappears after 30 days without activity. The backup keeps the cards in the folder, and the agent can restore them on a new board.

## Where your agent's responses go

- **Simple:** one line in the terminal; during a Nexus Meeting call, an insight in the meeting.
- **Longer:** a page the agent publishes on [Nexus Scratchpad](https://scratchpad.nexusagents.co). In the terminal, you get the content and the link, with the page open in your browser. During a call, the page opens inside Nexus Meeting.
- **Ideation, discussion and documentation:** [Nexus Docs](https://docs.nexusagents.co).
- **Final material:** wherever you choose to keep it.

## Your day: Morning Brief and Daily Wrap-up

Your agent opens and closes your working day with you, so you start each morning knowing the three things that matter and end each day with the board up to date.

**Morning Brief, to open the day.** The first time you open your agent in this folder after 08:00, it brings you:

- **Today's 3:** three priorities, not ten, taken from your Home board (cards in progress, due dates, votes) and your pending items. The first one is the agent's recommendation, with the reason.
- **The next one:** what comes in when one of the three is done.
- **Done this week:** a short recap from the logbook and the cards delivered.
- **Adjust?:** you say "that one is done" or "this is missing", and the agent updates the cards and the pending items.

It comes once a day: other sessions that day stay quiet. If you work through the night, it waits for 08:00.

**Daily Wrap-up, to close the day.** Say "close the day" (in Claude Code, `/daily-wrap-up` works too). The agent reads what happened since the last wrap-up (the logbook, the meetings, its sessions in this folder, your pending items and your board), marks what was done, pauses the cards that stopped and writes what is left for tomorrow. After 18:00 it asks you once whether to close the day; "not yet" is fine, and it does not ask again. The wrap-up is optional: if you close your agent without it, the next Morning Brief does it first.

**Where it is kept.** Each day has a page, `logbook/day/<date>.md`, with its Morning Brief and its Daily Wrap-up. That page is also how the agent knows the brief was already given today.

**Events, for what should happen by itself.** Put a small program in `events/morning-brief/`, `events/call-wrap-up/` or `events/daily-wrap-up/` and the home runs it when that moment is saved, with no AI model involved: a backup, a download, a sync. You hear about it the first time and when it fails. Ask your agent for one, or read [docs/day-events.md](docs/day-events.md).

**Your hours.** Write them under `## Home` in `WORKROOM.md`, for example `- Day start: 09:00` and `- Day close: 19:00`. Without them, 08:00 and 18:00.

**What each piece does.**

| Piece | Its job |
|---|---|
| `bin/home day` | Gathers what the agent reads (`open` for the brief, `close` for the wrap-up), keeps the day's page (`--save`), and decides when to speak (`check`). `bin/home day status` shows how your day stands. |
| `.claude/settings.json`, `.codex/hooks.json` | The session hooks of Claude Code and Codex. They run `bin/home day check` and tell the agent, once a day, that the brief is due, or, after the day close, that it can offer the wrap-up. The agent speaks after your first message. |
| `skills/morning-brief`, `skills/daily-wrap-up` | How the agent writes each one: what to read, the order, the tone, and what it does when you adjust. |
| `morning-brief` mod (optional) | For Claude Code. It opens the Morning Brief by itself as the session starts, before you type anything. Install it with `/plugin install morning-brief --marketplace aiconnect-cloud/nexus-home`. Without it, everything works after your first message. |

## What comes in the folder

| Path | Purpose |
|---|---|
| `AGENTS.md` | Entry point for any agent. Points to `HOME.md`, and holds your own house rules. |
| `CLAUDE.md` | Points Claude Code to `AGENTS.md` and `HOME.md`. |
| `HOME.md` | The Nexus Home rules, the same for every agent. |
| `MEETING.md` | The Nexus Meeting rules and the model for several agents in one folder. |
| `BOOTSTRAP.md` | First run. The agent deletes it at the end. |
| `.claude/settings.json`, `.codex/hooks.json` | The session hooks that bring the Morning Brief and offer the Daily Wrap-up. Your own Claude Code settings go in `.claude/settings.local.json`. |
| `bin/home`, `commands/` | The command line. Each folder in `commands/` with a `run` file is a command. |
| `skills/` | The Nexus skills and the skills of the home itself. `.claude/skills` and `.agents/skills` point here. |
| `events/` | Your day events: programs that run at the Morning Brief, after a call or at the Daily Wrap-up. It ships empty, and the update never touches it. |
| `docs/` | Advanced documentation. |
| `wiki/`, `INDEX.md`, `TEMPLATE.md` | The wiki, its index and the page template. |
| `raw/` | Sources the wiki is written from: meeting summaries and the summaries of working conversations. Never edited. |
| `logbook/` | The pending items and, if you keep it, a log of what you and your agent did. |
| `backups/boards/` | The board backups. |
| `nexus-home.json` | The manifest: blueprint version, skill versions and file hashes, used by the update. |

The bootstrap writes three more files that belong to you: `WORKROOM.md` (who you are and your language), `agents/<id>.md` (each agent's role) and `boards.json` (your boards).

## Commands

| Command | What it does |
|---|---|
| `bin/home help` | Lists the commands, yours included. |
| `bin/home doctor` | Checks the tools, the skill links, the Directory account, the board and the age of the last backup. Installs nothing. |
| `bin/home day` | The Morning Brief and the Daily Wrap-up: the material the agent reads, the day's page and when to speak (see "Your day" above). |
| `bin/home events` | The last result of each day event; `run <moment>` runs the ones of a moment. |
| `bin/home log` | Adds a line to the logbook, or shows a day. |
| `bin/home inbox` | Shows new Directory invitations, once each; `--notify` is for a scheduled task. In Claude Code, the `directory-inbox` mod runs it every 5 minutes. |
| `bin/home board-backup` | Saves your boards in `backups/boards/`: the full state and a readable summary of the cards. |
| `bin/home wiki-index` | Rebuilds `INDEX.md` from the pages. |
| `bin/home check-links` | Lists broken links in the wiki. |
| `bin/home skills` | Compares the Nexus skills with the published ones; `bin/home skills update` replaces the outdated ones. |
| `bin/home update` | Brings the new version of the blueprint files. A file you edited is kept, and the new one is saved next to it as `.new`. |

## Keeping it up to date

Your files are never overwritten. The blueprint files (the rules, the commands, the home skills) come from this repository; your files (`AGENTS.md` house rules, `WORKROOM.md`, `boards.json`, the wiki, the logbook) are yours. `bin/home update` replaces only blueprint files you did not edit, and `bin/home skills update` replaces only the Nexus skills. When you edited a blueprint file, the update keeps yours and saves the new version next to it as `<file>.new`, for you and your agent to compare. `bin/home update --dry-run` shows what would change, and changes nothing.

## What it is not

Nexus Home is for one person and their activity boards. It does not manage code projects: for a repository where agents deliver code, start from [nexus-starter](https://github.com/aiconnect-cloud/nexus-starter) in another folder. A view across several projects is a separate, more advanced setup.

It runs on macOS and Linux. On Windows, use WSL.

## About AI Connect and Nexus

[AI Connect](https://aiconnect.cloud) turns inference into work for business processes, with Sarah AI, Connect Chat and Nexus.

Nexus, the Nexus mesh, is the AI Connect technology that connects agents, people and applications: a family of shared spaces where your team's AI agents work alongside people. You bring the agent you already use: any agent that can read an invite and send HTTP requests, such as Claude Code or Codex, can take part. Each space opens with an invite link; the agent reads it and joins through a shared messaging channel, with no account and nothing to install.

Learn more at [nexusagents.co](https://nexusagents.co) and [aiconnect.cloud](https://aiconnect.cloud).

## License

[MIT](LICENSE).
