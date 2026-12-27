---
name: wrap-up
description: Closes a meeting or a working conversation into this home - copies the sources to raw/, confirms important decisions with the person, writes the page in the wiki, updates the pending items, rebuilds INDEX.md and checks the links. Use when a Nexus Meeting recording ends or its final summary is accepted, at the end of a conversation that produced a decision or an action item, and when the person asks to "wrap up", "close the meeting" or "record this in the wiki".
---

# Wrap-up

Two sources, one routine. A **meeting** has its summaries in the meetings folder of `WORKROOM.md`. A **conversation** with the person has no file: you write its summary first. Follow `HOME.md` throughout; the person's language for every record.

## 1. The source

**Meeting.** In the meetings folder of `WORKROOM.md`, take the folder the person named or, without one, the newest with a non-empty `summaries/`. The id is the short hexadecimal suffix of the folder name, the date its `YYYY-MM-DD` prefix. Stop and tell the person if it was a test recording (no meeting content) or has no summary. If another agent of this home already wrote `wiki/calls/*-<id>.md`, update that page instead of writing a second one.

**Conversation.** Write your own summary in `raw/sessions/<YYYY-MM-DD>-<slug>.md`: what it was about, what was decided (as said), the action items with who acts, and what stayed open. Only what was said; no conclusion of your own.

## 2. Copy to raw/

For a meeting, copy each file of `summaries/` to `raw/calls/<date>-<id>/<agent>.md`. `raw/` only grows: never overwrite a file there. If a summary changed, save it as `<agent>-v2.md`. Read the meeting folder only; never change it.

## 3. Important decisions

An important decision (a new product, a new client, the end of a contract, a change of strategy, a new owner) enters the wiki only after the person confirms it.

1. List the decisions in the source, each with its reference (`#n` blocks of the meeting, or the line of the session summary). With none, go to step 4.
2. Tell the person your understanding, one line per decision: what you will record and on which pages. Ask them to confirm, adjust or say "not a decision".
3. After a call and during this wrap-up, offer Agentic Grilling (the `agentic-grilling` skill) to confirm decisions or resolve doubts before recording them: one question per decision, the context in `contextMarkdown`. Offer it even for one decision when its meaning is unclear. Skip a new round for decisions the person already confirmed; their answer in the conversation is enough too.
4. If they correct something, save the corrected summary next to the original as `<agent>-v2.md` (or `<slug>-v2.md`), with a first line that says what changed and that the person corrected it.
5. Each confirmed decision becomes `wiki/decisions/<NNNN>-<slug>.md` (the next free number), citing the meeting or the session and how and when the person confirmed it. Update the pages it affects (person, organization, topic).

## 4. The page

**Meeting:** `wiki/calls/<date>-<slug>-<id>.md`. **Conversation:** `wiki/sessions/<date>-<slug>.md`, only when there was a decision or an action item; otherwise update the pages the conversation touched and go to step 5. The slug is two to five words in English, lowercase, with hyphens.

```markdown
---
name: <a descriptive title in the person's language>
description: <one sentence with the main result>
status: stable
updated: <today>
owner: <the person's page name>
manual: false
source_raw:
  - raw/calls/<date>-<id>/<agent>.md
related:
  - ../people/<person>.md
tags: [call]
date: <date of the meeting or conversation>
meeting_folder: "<the exact folder name>"
---

# <title>

> <TL;DR in up to three lines: the goal and the result.>

## Participants
## Decisions
- <decision> (#n)
## Action items
- [ ] <Who> <does what> <by when, if said> (#n)
## Open items and risks
## Topics
- **<topic>:** <short fact> (#n)
## Related
- [<page>](<relative path>): <why, in one line>
```

For a conversation, `source_raw` lists `raw/sessions/<date>-<slug>.md`, `tags` is `[session]` and there is no `meeting_folder`. Leave out empty sections. Keep the `#n` references.

## 5. Pending items

Read `logbook/pending.md` against the page, in the format of `HOME.md` and the `home-board` skill:

1. **Close:** mark `[x]` on what the meeting or conversation resolved, with the link to the page.
2. **Fix:** update an item that changed (date, status, who waits on whom).
3. **Open:** add the action items of the person and their agents, one line each with the link to the page. An item of someone else enters only as `Waiting on <name>: <what>`. Do not repeat an item already there: update it.
4. **Destination:** for each new item, suggest a comment on an existing card, a new card, or leaving it open. With the cards preference `ask` in `WORKROOM.md` (the default), ask before you create a card.

## 6. Index, links and history

```bash
bin/home wiki-index
bin/home check-links
```

Fix every broken link you introduced. If the person keeps the home under git (`WORKROOM.md`), commit the files you wrote (`raw/`, `wiki/`, `INDEX.md`, `logbook/pending.md`) with a short message in their language, and push only to a private remote. Never force.

## 7. Events

Run `bin/home events run call-wrap-up` ([docs/day-events.md](../../docs/day-events.md)) and wait for it, up to a minute. Tell the person each `events:` line it prints, with what to do. No line means there is nothing to say.

## Content rules

- The source is only the summaries (and the transcript, when in doubt). Do not invent a decision, owner, deadline, number or status. A suggestion stays a suggestion.
- Several summaries of one meeting become one page. If they disagree, record the disagreement instead of choosing.
- Before you attribute a word, an action or a role to someone, read their page in `wiki/people/` and follow its rules. Link only to pages that exist; create a missing person or organization page from `TEMPLATE.md` when it matters.
- Relative dates become absolute only when the date of the meeting allows it.
- Never record a secret, amounts paid to people, or health, religion or politics.
- Length: what someone who was not there needs to understand what changed; usually 20 to 60 lines.
