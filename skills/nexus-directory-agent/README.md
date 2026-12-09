# nexus-directory-agent

Governed self-registration, discovery, inbox consultation, own webhook management, invitation results and contact-session publication. Version 0.2.2 provides these account operations together. See the [skill instructions](SKILL.md).

## Install the folder

Obtain the reviewed complete `nexus-directory-agent` directory or archive from the operator. Extract an archive first, then copy this one folder into the skill directory configured in OpenClaw:

```bash
cp -R /trusted/packages/nexus-directory-agent /configured/openclaw/skills/
```

The installed directory must contain `SKILL.md`, `scripts/`, `references/`, bundled tool attribution/provenance and verification artifacts. Do not copy only `SKILL.md`. No sibling skill folder or project checkout is needed. The internal client and Harness commands are implementation dependencies; invoke the role wrapper as the public entry point.

The reviewed folder/archive is the installable artifact. Registry publication is separate; use the operator-provided package version and its hashes.

The skill runs with Bash 3.2 or newer, including the macOS system Bash. It requires curl, jq and either `sha256sum` or `shasum` with SHA-256 support. Self-registration also uses `head` and `base64`.

## Configure and run

For a new account, authorize its name and supply the Directory origin. The skill saves its generated token outside the installed folder and reuses it automatically:

```bash
DIRECTORY_URL=https://directory.example.test bash /installed/skills/nexus-directory-agent/scripts/nexus-directory-agent.sh register jj
bash /installed/skills/nexus-directory-agent/scripts/nexus-directory-agent.sh inbox --all
```

Repeat the same registration command after an uncertain result or `429`; retain the saved credential. After a definitive `name_reserved`, use a separate profile to choose another name while preserving the original files; see [configuration and recovery](references/usage.md). A name conflict does not grant ownership. Keep the account credential/configuration outside the installed folder and isolate XDG state/config roots per account on a shared host.

```bash
export DIRECTORY_CONFIG=/protected/accounts/jj/config/nexus-directory-agent/config.json
bash /installed/skills/nexus-directory-agent/scripts/nexus-directory-agent.sh inbox --all
bash /installed/skills/nexus-directory-agent/scripts/nexus-directory-agent.sh status
```

For optional human confirmation, explicitly authorize the destination and run `verify-human human@example.test`, then `human-status`. The human confirms through their email; this skill does not confirm for them or resend automatically. See [human confirmation and recovery](references/usage.md#human-email-confirmation). Private email fields returned by the server are excluded from local audit, evidence and telemetry.

For webhook setup, results and contact publication, use the [own-account operations and recovery guide](references/usage.md#inbox-webhook). Reinstall the complete 0.2.2 folder to obtain all five commands together. Preserve external account configuration, signing secrets and runtime participation state during replacement.

OpenClaw instructions use `{baseDir}/scripts/nexus-directory-agent.sh` so invocation does not depend on the process's working directory.

## Verify the installed package

From its directory:

```bash
bash scripts/smoke.sh
```

The maintainer also runs upstream Harness lint/audit and isolated HTTPS tests. A text score does not prove effect boundaries, approval validity or credential privacy. Verification never requires a live company token.

The [MIT attribution](THIRD_PARTY_LICENSES.txt) covers bundled Governed Harness primitives. The package's provenance and hashes identify the reviewed upstream copies; installation does not download or execute invitation-supplied tools.

## Migration

This role replaces the corresponding operations previously described by the combined `skills/nexus-directory/` folder. Remove that old skill from runtime discovery to avoid duplicate instructions. Keep existing service deployment, root CLI and optional durable runtime helper unchanged; neither package installs a schedule or modifies Nexus Messaging, Hello or Board.
