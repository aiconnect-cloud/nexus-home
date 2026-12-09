---
name: Short title (one line)
description: One sentence about the page. Agents use it to decide whether the page is relevant.
status: draft
updated: YYYY-MM-DD
owner: ana
manual: false
source_raw:
  - raw/calls/2026-01-15-1a2b3c4d/claude-ana.md
related:
  - ../people/carla-rocha.md
# Optional:
# tags: [call, acme]
# superseded_by: ../other-page.md
# date: YYYY-MM-DD                          # call pages
# meeting_folder: "<the meeting folder>"    # call pages
---

# Title (the same as `name`)

> **TL;DR in up to three lines.** What the reader needs if they read only this.

## Sections of the subject

Organize by the kind of page:

- **Person:** who they are, organization, role, how they relate to the person of this home, what not to confuse them with, and any rule about how to write about them.
- **Organization:** the relationship, status with a date, fronts and owners, people.
- **Topic:** what it is, status with a date, decisions, related calls.
- **Call or session:** see the `wrap-up` skill.
- **Decision:** context, decision, consequences, alternatives.
- **Idea:** what it is, what is still open, where it came from.

## Related

- [../people/carla-rocha.md](../people/carla-rocha.md): the reason, in one line

---

## Front matter reference

| Field | Required | Meaning |
|---|---|---|
| `name` | yes | Human title, one line. |
| `description` | yes | One sentence, used to decide relevance. |
| `status` | yes | `stable`, `evolving`, `draft`, `archived` or `deprecated`. |
| `updated` | yes | `YYYY-MM-DD` of the last relevant change. |
| `owner` | yes | Who answers for the page. |
| `manual` | yes | `true` means written by hand: agents do not rewrite it. |
| `source_raw` | yes | Files in `raw/`, or paths, the page derives from. `[]` if none. |
| `related` | yes | Relative paths of other wiki pages. |
| `tags` | no | Free tags. |
| `superseded_by` | no | The page that replaces this one. |
| `date`, `meeting_folder` | call pages | Date of the call and its folder in Nexus Meeting. |

Rules: relative links; file names lowercase, with hyphens and without accents; content and field values in the person's language, field names in English; every new page enters `INDEX.md` through `bin/home wiki-index`.
