---
name: logbook
description: Keeps the logbook of this home (logbook/YYYY-MM-DD.md), one timed line per valuable action done with the person, and shows a day. Use right after creating a card, recording a decision, writing a document, sending an instruction to another agent or creating a command, and when the person asks what was done.
---

# Logbook

`bin/home log "<what was done>"` adds the entry with the time; with no argument it shows today; `-d YYYY-MM-DD` shows another day. The log is on by default. If the person wants it off, write `- Logbook: off` under `## Home` in `WORKROOM.md`; `log.sh` then writes nothing, and removing the line turns it on again.

- One entry per valuable action outside routine (a plan, a research, a document, a review, a recorded decision, a new routine or command), right after it is confirmed (the `✓`, the commit, the link). A pending action does not enter.
- One short line in the person's language: what was done, where (board, card, document, session) and the result. No technical detail the link already shows.
- Routine stays out: wrap-ups, rebuilding the index, joining a meeting, fixing transcript terms, reading a board. What becomes routine stops entering.
- A secret never enters. Neither do amounts paid to people nor health, religion or politics.
- With git, the logbook goes into the next commit of the home.
