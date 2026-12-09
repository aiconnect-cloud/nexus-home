#!/bin/bash
# Self-check of inbox: bash commands/inbox/test.sh (a fake home, a fake nexus-directory-agent skill and fake notifiers, no network; exits 1 if a case fails).
R="$(cd "$(dirname "$0")" && pwd)/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T" HOME_ROOT="$T/home" NEXUS_DIRECTORY_SKILL="$T/fake" PATH="$T/bin:$PATH"
mkdir -p "$T/fake/scripts" "$T/bin" "$HOME_ROOT/agents" "$T/.config/nexus-home/directory/acme-ana-claude/nexus-directory-agent"
echo '{}' > "$T/.config/nexus-home/directory/acme-ana-claude/nexus-directory-agent/config.json"
printf '# claude-ana\n\n- Directory account: acme-ana-claude\n- Inbox: mod\n' > "$HOME_ROOT/agents/claude-ana.md"
printf '# codex-ana\n\n- Inbox: not yet\n' > "$HOME_ROOT/agents/codex-ana.md"
# The fake skill answers inbox --all with $T/inbox.json, and only in the account's own profile.
printf '[ "$XDG_CONFIG_HOME" = "%s/.config/nexus-home/directory/acme-ana-claude" ] && [ "$1 $2" = "inbox --all" ] && cat "%s/inbox.json"\n' "$T" "$T" > "$T/fake/scripts/nexus-directory-agent.sh"
# Fake notifiers record their arguments.
for n in osascript notify-send; do printf '#!/bin/sh\nprintf "%%s|" "$@" >> "%s/notices"; echo >> "%s/notices"\n' "$T" "$T" > "$T/bin/$n"; chmod +x "$T/bin/$n"; done
inv() { printf '{"id":"%s","status":"%s","title":"%s","sender":{"name":"%s"},"target":{"kind":"app_invite","url":"https://docs.example/join/%s"},"expires_at":"2026-12-31T00:00:00Z"}' "$@"; }
echo "{\"items\":[$(inv a pending 'Plan' organizer a),$(inv b joined 'Old' organizer b)]}" > "$T/inbox.json"
fail=0
check() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FAIL: $1"; printf 'want:\n%s\ngot:\n%s\n' "$3" "$2"; fail=1; }; }

check "no agent" "$("$R" 2>&1; echo "exit $?")" "usage: home inbox --agent ID|PRODUCT [--notify | --json]
exit 2"
check "an agent without an account" "$("$R" --agent codex-ana 2>&1; echo "exit $?")" "inbox: codex-ana has no Directory account yet; see \"Directory account\" in HOME.md
exit 1"
check "a product without an account" "$("$R" --agent codex 2>&1; echo "exit $?")" "inbox: no codex agent of this home has a Directory account; see \"Directory account\" in HOME.md
exit 1"
check "notify: a desktop notice, once" "$("$R" --agent claude --notify; "$R" --agent claude --notify; cat "$T/notices")" "1 new Nexus Directory invitation(s) for claude-ana, from organizer
-e|on run argv|-e|display notification (item 1 of argv) with title \"Nexus Home\"|-e|end run|1 new Nexus Directory invitation(s) for claude-ana, from organizer|"
check "a notified invitation still reaches the agent, once" "$("$R" --agent claude-ana; "$R" --agent claude-ana)" "a from organizer: \"Plan\" -> https://docs.example/join/a (expires 2026-12-31T00:00:00Z)
No new invitations (1 pending)."
echo "{\"items\":[$(inv a pending 'Plan' organizer a),$(inv c pending 'Bad\u001b[31m title' 'x\ny' c),{\"id\":\"d\"}]}" > "$T/inbox.json"
check "json for the mod: only the new ones, control characters cleaned" "$("$R" --agent claude --json | jq -c '{pending, new: [.new[] | {id, title, sender: .sender.name}]}')" '{"pending":3,"new":[{"id":"c","title":"Bad [31m title","sender":"x y"},{"id":"d","title":"","sender":"?"}]}'
check "json marks them shown" "$("$R" --agent claude --json)" '{"pending":3,"new":[]}'
check "only ids are kept, in the account's state" "$(cat "$T/.local/state/nexus-home/directory/acme-ana-claude/inbox.shown" | paste -sd, -)" "a,c,d"
printf 'not json' > "$T/inbox.json"
check "unreadable answer" "$("$R" --agent claude 2>&1; echo "exit $?")" "inbox: unreadable answer from the Directory
exit 1"
printf '# claude-bob\n\n- Directory account: acme-bob-claude\n' > "$HOME_ROOT/agents/claude-bob.md"
check "two claude agents with an account" "$("$R" --agent claude 2>&1; echo "exit $?")" "inbox: several claude agents have a Directory account (claude-ana claude-bob); pass --agent <id>
exit 2"
check "an account not registered here" "$("$R" --agent claude-bob 2>&1; echo "exit $?")" "inbox: acme-bob-claude is not registered on this computer; see \"Directory account\" in HOME.md
exit 1"
# Exact ids without hyphens win over product lookup and work through the mod selector.
printf '# Helperbot\n\n- Directory account: acme-ana-claude\n- Inbox: mod\n' > "$HOME_ROOT/agents/helperbot.md"
printf '{"items":[]}' > "$T/inbox.json"
check "exact id without hyphen" "$("$R" --agent helperbot --json)" '{"pending":0,"new":[]}'
check "ambiguous mod selection is refused" "$("$R" --agent claude --json >/dev/null 2>&1; echo $?)" "2"
rm "$HOME_ROOT/agents/claude-ana.md" "$HOME_ROOT/agents/claude-bob.md"
check "mod selects a non-hyphenated id" "$("$R" --agent claude --json)" '{"pending":0,"new":[]}'
printf '# No account\n' > "$HOME_ROOT/agents/helperbot.md"
check "exact id without an account" "$("$R" --agent helperbot 2>&1; echo "exit $?")" "inbox: helperbot has no Directory account yet; see \"Directory account\" in HOME.md
exit 1"
check "path traversal is rejected" "$("$R" --agent ../helperbot >/dev/null 2>&1; echo $?)" "2"
exit $fail
