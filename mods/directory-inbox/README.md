# directory-inbox

A mod for Claude Code. In a Nexus Home folder, it checks the Claude agent's Nexus Directory inbox every 5 minutes, without the model. When a new invitation arrives, it shows a toast, keeps the count on the status line and hands the invitation to the agent, which shows it to you and waits for your request. `/directory-inbox` checks now.

It runs `bin/home inbox --agent claude --json`, so it needs exactly one eligible agent with a `- Directory account:` line, registered on this computer as "Directory account" in `HOME.md` says. Eligible files are `agents/claude-<name>.md` or a custom id such as `agents/helperbot.md` with `- Inbox: mod`. Multiple eligible accounts are refused instead of choosing one. In any other folder it does nothing.

## Install

At the prompt of a Claude Code terminal session:

```
/plugin install directory-inbox --marketplace aiconnect-cloud/nexus-home
```

From a shell:

```
claude plugin install directory-inbox --marketplace aiconnect-cloud/nexus-home
```

Answer `y` to add the marketplace, then choose the user scope. In the desktop app, where `/plugin` does not run: click + next to the prompt box, then Plugins, Add marketplace with `aiconnect-cloud/nexus-home`, then Add plugin.

## Develop

`claude plugin validate .` at the repository root checks the marketplace and the mod; `claude plugin test mods/directory-inbox` runs its test.
