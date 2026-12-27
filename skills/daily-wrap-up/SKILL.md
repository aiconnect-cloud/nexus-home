---
name: daily-wrap-up
description: Closes the person's day in this home, bringing the pending items and the Home board up to date with what was done and what is left. Use when the person says "close the day", "Daily Wrap-up" or "that's it for today", when the home's hook says it is past the day close, and when the Morning Brief finds a day without its wrap-up.
---

# Daily Wrap-up

The Daily Wrap-up closes the day. The person asks for it ("close the day", or `/daily-wrap-up` in Claude Code). After the day close (`- Day close:` under `## Home` in `WORKROOM.md`, 18:00 by default), the home's hook (`bin/home day check`) has you ask once whether to close the day; if the answer is "not yet", you do not ask again that day. It is optional: people often close the agent without closing the day. Then the next [Morning Brief](../morning-brief/SKILL.md) sees it is missing and does it first, looking at everything since the last one.

## Steps

1. Run `bin/home day close --agent <your id>` (today) or `bin/home day close --date <YYYY-MM-DD> --agent <your id>` (the day left open). The material comes from the last Daily Wrap-up on: the logbook, the meeting pages, the Nexus Meeting recordings, the Claude Code sessions in this home, the open pending items and the Home board.
2. A recording without a meeting page that is not a test: run the `wrap-up` skill on it, or leave it as a pending item when the person is not around.
3. Read the sessions the logbook does not cover, and note what was done and what is still open.
4. Update `logbook/pending.md`: `[x]` on what was done, a new line for what is left. A new item follows `HOME.md` ("Pending items"): suggest a comment on a card, a new card or leaving it open, and with the cards preference `ask` in `WORKROOM.md`, ask before you create a card.
5. Update the Home board with the `home-board` skill: a card in `doing` that stopped gets `Paused:`, and a finished one gets `Delivered:` and the `done` tag.
6. Write the wrap-up in the person's language, short: what was done today and what is left for tomorrow. Save it with `bin/home day close [--date <date>] --save <file>`, which writes the `## Daily Wrap-up` section of `logbook/day/<date>.md`. The save also runs the events of the close ([docs/day-events.md](../../docs/day-events.md)) and can take up to a minute: wait for it. Each `events:` line it prints becomes one line at the end of the wrap-up; save again.
7. With version control on, commit `logbook/` and whatever else changed.

## Rules

- Without the person around (a late wrap-up inside the Morning Brief), create no card and take no decision: mark what the sources show and bring the rest as a question in the brief.
- Routine stays out of the wrap-up. Only what changed the state of something goes in.
