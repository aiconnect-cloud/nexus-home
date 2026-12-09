---
name: home-board
description: The routine of the person's Home board on Nexus Board - the card cycle with one tag per card, pending items linked to cards, when to suggest a board of its own, the weekly backup and the restore on a new board. Use when you start or end a session in this home, open, pause or close a card, write logbook/pending.md, or when the board expired or has to be recreated.
---

# The Home board

The rules are in `HOME.md` ("The board" and "Pending items"). This skill is the how. To read or write the board, use the `nexus-board` skill with your own id, and keep the board page open in the person's browser while you write: the open page processes the messages.

## The card cycle

1. Write on a card only what the person asked, in their language. The labels stay in English.
2. Starting or resuming: comment `Started: <your id>, <what you are doing>` and tag `doing`.
3. Session ends before the card is done: comment `Paused: <where it stopped>` and keep `doing`. If the card waits for someone, add `Waiting on <name>: <question>`.
4. Done: comment `Delivered: <what was delivered>`, untag `doing` and tag `done`.
5. One tag per card at any time: no tag is backlog, then `doing`, then `done`. Remove the old tag in the same step that adds the new one.

## Pending items and cards

- `logbook/pending.md` has one line per open item. An item with a card links to it: `- [ ] [#12](<board app>/#s=<session>&card=12) Short title`. The detail lives on the card.
- When an item is done, mark `[x]` and comment on the card. Done items leave at the end of the session.
- At the end of a session, for each new item, suggest a comment on an existing card, a new card, or leaving it open. With the cards preference `ask` in `WORKROOM.md` (the default), ask before you create a card.

## A board of its own

When one topic has more than five open cards on the Home board, suggest a board for it. The person decides. A new board is created through the `nexus-bridge` skill, gets a key in `boards.json` (`name`, `app`, `board` with the session id, `"type": 0`) and a card on the Home board that points to it.

## Backup

The board disappears after 30 days without activity. At the start of a session, if the newest folder in `backups/boards/` is older than 7 days (`bin/home doctor` says so), run:

```bash
bin/home board-backup --agent <your id>
```

It reads every board of `boards.json` and writes `backups/boards/<board>/<YYYY-MM-DD>/state.json` (the `state` of the `nexus-board` skill) and `cards.md` (number, title, tag, description and comments). A backup of another board on the same day, as after a restore, goes beside it in `<YYYY-MM-DD>-<first 8 characters of the session>`, so the source of the restore stays. It never keeps a key: key fields are dropped and a `k=` in a link is redacted. For one board outside `boards.json`: `--session <session> --name <folder>`.

## Restore on a new board

When a board expired, or the person asks to move it:

1. Ask the person to create the new board (through `nexus-bridge` or in the app), join it with your own id and update `board` in `boards.json`. Keep the page open.
2. Take the newest backup of that board and run `bash skills/home-board/restore.sh plan backups/boards/<board>/<date>`. It lists the open cards (not `done`, not removed) in number order and writes each description in `restore/<n>.md`, next to the backup. It writes nothing on the board.
3. Show the plan to the person and wait for their ok. Then, one card at a time and in that order: `add` the title, read the new number with `state`, `describe` it from the file with `--markdown`, `tag` it as before, and comment `Restored from backups/boards/<board>/<date>, card #<old>.`
4. After each card, record the old and new numbers in `id-map.json` next to the backup: `{"12": 3, "15": 4}`. If a send is uncertain, stop and follow the `nexus-board` recovery; never resend.
5. Run `bash skills/home-board/restore.sh pending backups/boards/<board>/<date> <new session>`. It rewrites the card links of `logbook/pending.md` to the new board and numbers; a link to a card that was not recreated keeps the old one.
6. Run `bin/home board-backup --agent <your id>` to keep a first backup of the new board, and tell the person what was recreated.
