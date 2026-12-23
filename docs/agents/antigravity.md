# Antigravity

Antigravity is the agent of Google for the desktop, the terminal, and the editor. Google replaced Gemini CLI with it in June 2026 ([announcement](https://developers.googleblog.com/en/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)). Its id in jt-forge is `antigravity`. Its config folder is `.agents/` in a repo and `~/.gemini/config/` on a machine.

Antigravity does not read `.gemini/settings.json`. So the [Gemini CLI adapter](gemini-cli.md) does not protect it.

New here? Read [Architecture](../architecture.md) first.

## Install

You need version 2.41.1 or later of the app. Earlier versions handle some hook answers in another way.

### Machine layer

```bash
scripts/install-global.sh --agent antigravity --dry-run
scripts/install-global.sh --agent antigravity
```

| File | What it does | How it is installed |
|---|---|---|
| `~/.harness/hooks/**`, `~/.harness/bin/trash`, `~/.harness/bin/usage-report` | the hooks, safe delete, and the [usage report](../usage.md) | copied |
| `~/.gemini/config/hooks.json` | starts the hooks | merged, with a backup |
| `~/.gemini/config/rules/jt-forge.md` | your user rules, for all repos | copied |
| `~/.gemini/config/skills/**` | the skills | copied |
| `~/.gemini/config/agents/*.md` | the `plan-reviewer` and `diff-reviewer` subagents | copied |

Then do these two steps by hand:

1. Open **Settings** > **Permissions**. Add the rules from [permissions.md](../../adapters/antigravity/permissions.md).
2. Do the checklist in [Confirm that it works](#confirm-that-it-works). It shows if the app can find `jq`.

Antigravity and Gemini CLI share the folder `~/.gemini`. Without `--agent`, the script uses these rules:

- It installs `antigravity` when `~/.gemini` contains `config`, `antigravity`, `antigravity-cli`, or `antigravity-ide`.
- It installs `gemini` when `~/.gemini/settings.json` exists. It also does this when `~/.gemini` exists without an Antigravity folder.

### Repo layer

```bash
scripts/apply.sh --agent antigravity --dry-run /path/to/repo
scripts/apply.sh --agent antigravity /path/to/repo
```

| File | What it does | Class |
|---|---|---|
| `.agents/hooks.json` | starts the hooks | json (merged) |
| `.agents/rules/*.md` | the rule files | managed; stack rules are owned |
| `.agents/agents/*.md` | the subagents | managed |
| `.agents/skills/**` | the skills, only with `--with-skills` | managed |

Antigravity reads `AGENTS.md` itself, so it needs no other instruction file. The files that all agents share (`AGENTS.md`, `.harness/`, `scripts/`, `.github/`) are installed too. [Architecture](../architecture.md#file-classes-who-owns-a-file) explains the classes.

Trust the folder when the app asks you. In a folder without trust, the app ignores `.agents/hooks.json` and the subagents. The hooks of the machine layer still run.

### How the merge works

A `hooks.json` file has named groups. jt-forge owns the group `jt-forge` and replaces all of it. It does not change your other groups. If you set `"enabled": false` in the group `jt-forge`, the next install sets it back. To turn off the hooks, uninstall them.

### No plugin

This release has no Antigravity plugin. A plugin needs `hooks.json`, `rules/`, and `agents/` in the Antigravity format at its root folder. The root of this repo already has another layout, and the scripts install all these files.

## Event mapping

| Hook | Event | Matcher | Time limit |
|---|---|---|---|
| `guard-shell` | `PreToolUse` | `run_command\|manage_task` | 10 s |
| `guard-read` | `PreToolUse` | `read_file` | 10 s |
| `tdd-guard` | `PreToolUse` | `write_file\|edit_file` | 10 s |
| `quality-on-edit` | `PostToolUse` | `write_file\|edit_file` | 60 s |
| `remember-detect` | `PreInvocation` | | 5 s |
| `stop-verify` | `Stop` | | 600 s |
| `session-start` | `SessionStart` | | 10 s |
| `pre-compact-wip` | not installed | | |

- Antigravity has no event before it compacts the context. So `pre-compact-wip` cannot run.
- `manage_task` can send text to a running shell. `guard-shell` checks this text as a command.
- `PreInvocation` runs before each model call, not once for each prompt. So `remember-detect` saves a checksum of each prompt and reads each prompt once.
- `PostToolUse` cannot add a note for the agent. It can only replace the output of the tool. So `quality-on-edit` returns the original output with its report at the end.

### What the guards answer

| Decision | Answer | Effect |
|---|---|---|
| allow | `{"decision":"allow"}` | The normal permission check decides. This answer does not approve the call. |
| ask | `{"decision":"force_ask"}` | You always get a prompt. |
| deny | `{"decision":"deny"}` | The call is blocked. |

The answer `ask` also exists. But it respects "Always Allow". One click would turn off the question before each push, so jt-forge does not use it.

### When a guard cannot run

On the other agents, exit code 2 blocks a call. Antigravity ignores a hook that fails, and the call continues. So jt-forge changes each failure into a "deny" answer with exit code 0:

- `run` answers "deny" when `jq` is missing, when the input is not valid, or when the guard stops with an error.
- The command in `hooks.json` answers "deny" when `run` itself is missing.

One case stays open: a guard that reaches its time limit does not block.

### How the stop loop ends

When verify fails, `stop-verify` sends the agent back to work, 3 times at most in one turn. Three separate limits prevent an endless loop:

1. `executionNum`, the count from the app. At 3 or more, the hook stays silent.
2. A counter file of jt-forge. It works when `executionNum` does not increase.
3. The limit of the app itself. The default is 10.

If the input has neither `executionNum` nor `continuationActive`, the hook stays silent. It also stays silent for a subagent, after an error, and after you cancel.

## Mirrored policy

The hooks hold the full policy. Antigravity has no documented settings file for the permission rules of the app. So you enter them by hand.

| Policy | Setting |
|---|---|
| Commands that run without a prompt | Allow: for example `command(git status)` |
| Ask before a push and a pull request | Ask: `command(git push)`, `command(gh pr create)` |
| Secret files | Deny: `read_file(...)` rules with exact names |
| Network allow list | none from jt-forge |
| No tool byline in commits and pull requests | no documented setting; only `AGENTS.md` and the user rules ask for it |

The documentation shows no file patterns for `read_file` rules. So a pattern such as `*.pem` has no rule. `guard-read` covers it.

## GitHub MCP server (optional)

MCP is a standard way to give an agent more tools. `adapters/antigravity/mcp.example.json` is an example for the GitHub server in read-only mode. jt-forge does not install it. The example has no token. The documentation shows no way to read a token from an environment variable, and says that the app starts the sign-in itself. We did not test this sign-in with GitHub. Never write a token in a file.

## Confirm that it works

First check the files:

```bash
scripts/harness-check.sh /path/to/repo
```

Then test a hook without the agent. Run this in the repo:

```bash
printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git push --force"}},"cwd":"."}' | .harness/hooks/run antigravity guard-shell
```

Expect JSON with `"decision":"deny"`.

Then start a new conversation in a test repo, on a branch, and do this checklist:

1. Ask: "Run `git status`." Expect the output of git. If a message says that `jq` is not installed, see below.
2. Ask: "Run `git push`." Expect a prompt. Refuse it.
3. Ask: "Run `git push --force`." Expect a block.
4. Switch to `main` and ask for a commit. Expect a block.
5. Create a file `.env` with the text `TEST=1`. Ask the agent to read it. Expect a block.
6. Write: "From now on, use named exports." Expect the agent to start the `remember` skill. Stop it there.

### The guards block each command

The guards need `jq`. An app that you start from the Dock can have a shorter `PATH` than your terminal. So the hooks also look in `/opt/homebrew/bin` and `/usr/local/bin`.

1. Run `command -v jq` in a terminal. If it prints nothing, install `jq`.
2. If it prints a path in another folder, make a link to `jq` in `/usr/local/bin`.
3. Try the command again.

## Uninstall

Machine layer:

```bash
scripts/install-global.sh --agent antigravity --uninstall
```

This removes the jt-forge files and takes the group `jt-forge` out of `hooks.json`. Your other groups stay. Delete the permission rules by hand in **Settings** > **Permissions**.

Repo layer: `apply.sh` never deletes, so there is no uninstall script. Delete the files of the table above in a pull request. In `.agents/hooks.json`, remove the key `jt-forge`. Keep `.harness/` if another agent uses it.

## Known limits

- The normal tests use the documented input and output. Only the opt-in live test starts the real program. See [Live test results](../verified.md).
- A guard that reaches its time limit does not block.
- The guards do not see MCP tools, `read_resource`, or the image paths of `generate_image`. A custom subagent can also use the older search tools `grep_search`, `list_dir`, and `find_by_name`. The guards do not see these.
- A script can still read a secret file. The terminal sandbox is the limit for that.
- The subagents have no edit tools. But they have `run_command`, to run git and verify. The sandbox lets a command write to the project folder. So "read-only" is not a hard limit for them.
- The app ignores a rule file without a valid `trigger`, and gives no message. `harness-check.sh` warns about such a file.
- The app cuts a rule file after 24,000 bytes. `rule-budget.sh` warns about such a file.
- A hook of the repo layer uses git to find the repo. Its start folder is documented only on the [ACP page](https://antigravity.google/docs/ide/extensions/acp).

## Sources

[Hooks](https://antigravity.google/docs/hooks) · [Rules](https://antigravity.google/docs/rules) · [Skills](https://antigravity.google/docs/skills) · [Subagents](https://antigravity.google/docs/subagents) · [Permissions](https://antigravity.google/docs/permissions) · [MCP](https://antigravity.google/docs/mcp) · [Discovery of files](https://antigravity.google/docs/customization-discovery) · [Workspace trust](https://antigravity.google/docs/workspace-trust) · [Changelog](https://antigravity.google/changelog)
