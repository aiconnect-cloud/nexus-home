---
name: wiki-search
description: Searches the wiki of this home (INDEX.md, the pages in wiki/ and the sources in raw/) and answers citing the page and its date. Use for any question the wiki may answer before asking the person - who someone is, what was decided and when, what a meeting said, what is still open about a topic.
---

# Wiki search

Search in this order and stop when the answer is solid. No vector database is needed: the index and the text are enough.

## 1. The index

Read `INDEX.md`. It has one line per page with its description, grouped by folder (`calls`, `people`, `organizations`, `topics`, `decisions`, `ideas`). Open the pages whose line fits the question.

If `INDEX.md` looks stale (a page you know of is missing), run `bin/home wiki-index` first.

## 2. The text

Search the pages for the terms of the question and their variations: with and without accents, nicknames, the name of the organization, the product, the date.

```bash
rg -i -l "<term>" wiki/        # without rg: grep -ril "<term>" wiki/
rg -i -n "<term>" wiki/        # the lines, to see the context
```

For a person, start at `wiki/people/`; for a decision, at `wiki/decisions/` and then the calls that cite it. Open every page you will cite: a matching line alone can be out of context.

## 3. The sources

If the wiki does not answer, search `raw/` the same way: `raw/calls/` (meeting summaries) and `raw/sessions/` (conversation summaries). Then, if the question is about a meeting, the meetings folder in `WORKROOM.md`: each meeting has `summaries/` and `transcript.jsonl`. Read only; never change anything there.

When the answer comes from a source and not from a page, say so and offer to update the wiki (the `wrap-up` skill).

## The answer

- Cite each fact with the page path and the date it carries: `date` for a call, otherwise `updated`. Example: "Ana leads the pilot (wiki/people/ana-lima.md, updated 2026-01-20)."
- If two pages disagree, show both versions with their dates. The source in `raw/` wins over the page.
- Say what you did not find. Do not fill the gap with a guess.
- Before you write about someone, read their page in `wiki/people/`: its rules apply to the answer too.
