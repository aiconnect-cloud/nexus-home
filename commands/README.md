# Commands

`bin/home` is the single command line of this home. It has no fixed list: on every call it reads this folder, and each subfolder with an executable `run` file is a command.

```
bin/home help            lists the commands
bin/home log "<text>"    runs commands/log/run with the arguments
```

## Create a command

1. Create the folder `commands/<name>/`. The name is in English, lowercase, with hyphens.
2. Inside it, create the file `run` in any language, with the shebang on the first line (`#!/usr/bin/env bash`, `#!/usr/bin/env python3`, `#!/usr/bin/env node`).
3. On the second line, write a comment with the description: it is what `bin/home help` shows.
4. Make the file executable: `chmod +x commands/<name>/run`.

There is nothing to build or register: the command shows up in `bin/home help` at once. Other files of the command (scripts, data, a `test.sh`) live in the same folder.

`run` receives the arguments as they came and the variable `HOME_ROOT`, with the path of the home's root. Use `HOME_ROOT` instead of an absolute path, so the command works in anyone's home.

A command with logic keeps a self-check in `commands/<name>/test.sh` that runs with the Bash 3.2 that ships with macOS.

## Example

`commands/log/run`, which calls the logbook of the `logbook` skill:

```bash
#!/usr/bin/env bash
# Logbook: home log "<short line>" adds an entry now; home log shows today; home log -d YYYY-MM-DD shows a day.
exec "$HOME_ROOT/skills/logbook/log.sh" "$@"
```

The interface of the commands (description, help, messages) is in English; what they record follows the person's language.
