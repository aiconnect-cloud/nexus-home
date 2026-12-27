---
name: morning-brief
description: Opens the person's day in this home with today's 3 priorities, the next one and what was done this week, for the person to adjust. Use when the home's hook says "Morning Brief pending", when the person says "good morning", "Morning Brief" or "open the day", or asks for today's priorities.
---

# Morning Brief

The Morning Brief opens the day: what the person should focus on today, and what already got done this week. The home's hook (`bin/home day check`, in `.claude/settings.json` and `.codex/hooks.json`) tells you once a day, in the first session after the day start (`- Day start:` under `## Home` in `WORKROOM.md`, 08:00 by default), until the day's brief is saved. With the optional `morning-brief` mod, Claude Code opens it before the person types anything. Someone who worked through the night does not get it before the day start.

## Steps

1. Run `bin/home day open --agent <your id>`. If it says `MISSING for <date>`, do the [Daily Wrap-up](../daily-wrap-up/SKILL.md) of that day first and run `open` again. The board section needs the board page open, as `HOME.md` says; without it, go on with the rest.
2. Read the material: the open pending items (`logbook/pending.md`), the Home board cards (in `doing`, with a due date or votes, and the ones done this week) and the week's logbook.
3. Write the brief in the person's language, short, in this order:
   - **Today's 3.** Three items, not ten. The first is your recommendation, with one line of why: a due date, votes, a card in `doing` worth finishing before starting another. Each item names its card with what it is ("card 12 (the client proposal)"). Without due dates or votes, the order is your suggestion, and the person adjusts it.
   - **The next one.** What comes in when one of the three is done.
   - **Done this week.** A short recap from the logbook and the cards delivered, so the person can say "that was not done, this is missing".
   - **Adjust?** One line inviting corrections.
4. Show the brief. Write it to a temporary file and save it with `bin/home day open --save <file>`: it goes to `logbook/day/<date>.md`, under `## Morning Brief`. With the section saved, the hook stays quiet for the day. The save also runs the morning events ([docs/day-events.md](../../docs/day-events.md)) and can take up to a minute: wait for it. Each `events:` line it prints becomes one line at the end of the brief, with what to do; save again. No line means there is nothing to say.
5. When the person adjusts: what they say is done becomes `[x]` in `logbook/pending.md` and, for a Home board card, `Delivered:` and the `done` tag (the `home-board` skill). What they say is missing goes back as a pending item. Then save the corrected brief with the same `--save`, which replaces the section.
6. With version control on, commit `logbook/`.

## Rules

- Do not start any work because of the brief: it suggests, the person chooses.
- If the person's message is urgent, answer it first and bring the brief right after.
- In a Nexus Meeting call, the brief stays in the terminal unless the person asks for it in the call.
- A home that just started (no board, no pending items, no logbook): `open` brings the empty sections. Build the brief from what there is and, with nothing, ask the person for today's 3 priorities, save them as the brief and suggest where they live from now on (Home board cards or `logbook/pending.md`).
