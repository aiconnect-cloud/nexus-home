# morning-brief

A mod for Claude Code. In a Nexus Home folder, it opens the day's Morning Brief by itself as the first session after the day start begins, before you type anything. Without the mod, the home's session hook already brings the brief, after your first message; the mod only saves you that message.

It runs `bin/home day check` once per session and sends the prompt "Morning Brief" when the check hands the day to this session. It never asks about the Daily Wrap-up: the hook does that, once, after the day close. In any other folder it does nothing.

## Install

At the prompt of a Claude Code terminal session:

```
/plugin install morning-brief --marketplace aiconnect-cloud/nexus-home
```

From a shell:

```
claude plugin install morning-brief --marketplace aiconnect-cloud/nexus-home
```

Answer `y` to add the marketplace, then choose the project scope, so it runs only in your home. In the desktop app, where `/plugin` does not run: click + next to the prompt box, then Plugins, Add marketplace with `aiconnect-cloud/nexus-home`, then Add plugin.

## Develop

`claude plugin validate .` at the repository root checks the marketplace and the mod; `claude plugin test mods/morning-brief` runs its test.
