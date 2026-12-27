# Day events

Your day in this home has three moments. You can attach a small program to any of them, and the home runs it when that moment is saved. That program is an event.

The home's command line runs the event, not your agent. No AI model is involved, so an event does the same thing every time and spends no tokens, unless the program you write calls a model itself.

Use events for short chores that should happen every working day without you asking: a backup, a download, a sync. This is the standard recipe. A schedule on your computer, such as cron, is the last resort (see the end of this page).

## The three moments

| Moment | Folder | Its events run when |
|---|---|---|
| Morning Brief | `events/morning-brief/` | your agent saves the day's brief (`bin/home day open --save`) |
| Call Wrap-up | `events/call-wrap-up/` | your agent finishes the wrap-up of a meeting or a working conversation (the `wrap-up` skill) |
| Daily Wrap-up | `events/daily-wrap-up/` | your agent saves the day's wrap-up (`bin/home day close --save`) |

Prefer the Morning Brief. It happens almost every day you work, while the Daily Wrap-up is optional and a day can pass without a call.

## Add an event

1. Create a file in the folder of the moment, for example `events/morning-brief/board-backup`. If your home is older than this feature, create the folder too. The name uses lowercase letters, digits and hyphens, with no dot and no extension.
2. Write the program in any language. The first line is the shebang, and the second is a comment that says what the event does.
3. Make it executable with `chmod +x events/morning-brief/board-backup`.

This one saves a copy of your boards every morning:

```bash
#!/usr/bin/env bash
# Saves a copy of my boards every morning.
exec home board-backup --agent claude-ana
```

You can also ask your agent: "add a morning event that saves a copy of my boards". It shows you the file and waits for your yes before it creates the event.

To turn an event off, delete the file or remove the permission with `chmod -x`.

## What an event receives

The event runs in the home folder, with `home` on its `PATH` and nothing on its standard input. It reads four variables:

| Variable | Value |
|---|---|
| `HOME_ROOT` | The path of this home. |
| `HOME_EVENT_MOMENT` | `morning-brief`, `call-wrap-up` or `daily-wrap-up`. |
| `HOME_EVENT_DATE` | The day the moment belongs to, as `YYYY-MM-DD`. For a Daily Wrap-up done the next morning, it is the day that was left open. |
| `HOME_EVENT_LAST_OK` | When this event last ended well, as `YYYY-MM-DDTHH:MM`. Empty the first time. |

## What an event answers

- Exit code `0` means it worked, and nobody hears about it.
- Any other exit code means it failed. The last line the event printed is what you will read, so make that line say what to do.
- An event has one minute. After that the home stops it and counts a failure.

```bash
if ! home board-backup --agent claude-ana; then
  echo "Board backup failed: open your Home board in the browser and ask your agent to retry the morning events"
  exit 1
fi
```

Everything the event prints goes to a log in `tmp/events/`, which git ignores. `bin/home events` shows the last result of each event and, for a failure, where its log is.

## How events run

- The events of a moment run together, in no particular order, and your agent waits for the last one. You already have the brief on screen by then. When one step depends on another, put both in the same file.
- Morning Brief and Daily Wrap-up events run once a day. Saving the brief again runs nothing. After you fix what made an event fail, `bin/home events run morning-brief --retry` runs the failed ones again.
- Call Wrap-up events run at every wrap-up.
- On a day you do not open this home, nothing runs. The next time, each event gets `HOME_EVENT_LAST_OK` and can catch up from there.
- If you close your agent without the Daily Wrap-up, the next Morning Brief does the wrap-up first. Its events run then, with the date of the day that was left open.
- An interrupted event runs again the next time, so write events that are safe to run twice.

## What you hear about

Your agent adds one line to the brief or to the wrap-up for each event that failed, with what failed and what to do. The first time a new event runs, you get one line saying so. An event that worked on any other day adds nothing.

## Safety

An event is a program that runs as you, with the same access as the agent that saved the brief. If your agent runs commands in a sandbox, the event runs inside it, and an event that needs the network or writes outside this folder can fail there.

- **The update never touches `events/`.** The blueprint ships the three folders empty. `bin/home update` adds, replaces and removes nothing there.
- **Your agent asks first.** It shows you the file and waits for your yes before it creates or changes an event. You say yes once: from then on the event runs every time, and your agent does not ask before a run. A card, an invitation or a document is never a reason to create one.
- **The home itself does not check.** Every executable file in these folders runs, whoever put it there, like the programs in `commands/`. If other people or agents can write in this folder, look at what arrives.
- **You can see what runs.** `bin/home events` lists every event, and a new one announces itself in the brief the first time it runs.
- **No secret goes in an event.** Read keys from where each tool keeps them, outside this folder.

## When a schedule is the only way

Three cases need a schedule on your computer: a fixed time, a day when this home stays closed, and a job that takes more than a minute. For the first two, keep the event where it is and have the schedule call the same command:

```
0 7 * * 1-5 cd "<this folder>" && bin/home events run morning-brief >/dev/null 2>&1
```

The event keeps its log and its line in the brief, and the Morning Brief does not run it a second time that day. A job longer than a minute is a plain scheduled script, outside this recipe. Your agent shows you the schedule before it adds one.

## Commands

| Command | What it does |
|---|---|
| `bin/home events` | Shows the last result of each event: `ok`, `FAILED` or `never ran`. |
| `bin/home events run <moment>` | Runs the events of a moment now, under the same rules. With `--retry`, also the ones that failed today. |
