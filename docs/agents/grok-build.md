# Grok Build

Grok Build is the name of a desktop app and of a terminal program. Cursor became the desktop app on 30 November 2026 ([announcement](https://grok.com/news/cursor-is-now-grok-build)). This adapter is for the desktop app. Its id in jt-forge is `grok`. **The config folder of the desktop app is still `.cursor/`**, and its environment variables still start with `CURSOR_`. So a `.cursor/` folder in your repo is correct.

New here? Read [Architecture](../architecture.md) first.

## What is covered

| Product | Covered? |
|---|---|
| Desktop app (the documentation calls it Agents Window) | Yes. Machine layer and repo layer. |
| Cloud Agents | Yes, by the repo layer only. They do not run user hooks or `sessionStart`. |
| Terminal program (`grok`) | Not as a target. See the next section. |
| Older Cursor terminal program (`cursor-agent`) | No. |

## The terminal program

The terminal program has its own format in `.grok/`. jt-forge has no adapter for that format.

By default, the terminal program also reads the hooks in `.cursor/hooks.json` and in `.claude/settings.json` ([hooks](https://docs.grok.com/build/features/hooks)). The keys `[compat.cursor]` and `[compat.claude]` turn this on and off ([settings](https://docs.grok.com/build/settings/reference)). Hooks of a repo run only after you trust the folder with `/hooks-trust`.

So the guards can work there. But the page for the desktop app says that a hook for one program does not run in the other without a change ([hooks](https://docs.grok.com/build/agents-window/hooks)). The two pages do not agree. Do not rely on the guards in the terminal program until [Live test results](../verified.md) shows a PASS for it.

## Install

### Machine layer

```bash
scripts/install-global.sh --agent grok --dry-run
scripts/install-global.sh --agent grok
```

| File | What it does | How it is installed |
|---|---|---|
| `~/.harness/hooks/**`, `~/.harness/bin/trash`, `~/.harness/bin/usage-report` | the hooks, safe delete, and the [usage report](../usage.md) | copied |
| `~/.cursor/hooks.json` | starts the hooks | replaced, with a backup |
| `~/.cursor/permissions.json`, `~/.cursor/sandbox.json` | allowed commands, network list | replaced, with a backup |
| `~/.cursor/mcp.json` | the GitHub MCP server, in read-only mode | only when you have no such file |
| `~/.cursor/skills/**`, `~/.cursor/agents/*.md` | the skills and the subagents | copied |

Then do two steps by hand. Grok Build has no file for these settings.

1. Open **Customize**, then **Rules**. Paste the text of [`core/rules/user-rules.md`](../../core/rules/user-rules.md) as user rules.
2. Paste the patterns of [`adapters/grok/global-ignore.txt`](../../adapters/grok/global-ignore.txt) into the global ignore list in the settings.

MCP is a standard way to give an agent more tools. To use the GitHub server, set the environment variable `GITHUB_MCP_TOKEN` to a read-only token. Never write a token in a file.

### Repo layer

```bash
scripts/apply.sh --agent grok --dry-run /path/to/repo
scripts/apply.sh --agent grok /path/to/repo
```

| File | What it does | Class |
|---|---|---|
| `.cursor/hooks.json` | starts the hooks | managed |
| `.cursor/permissions.json` | allowed commands | owned |
| `.cursor/sandbox.json` | network allow list | owned |
| `.cursor/environment.json` | image and install command of Cloud Agents | owned |
| `.cursorignore` | files that the agent must not see | owned |
| `.cursor/rules/*.mdc` | the rule files | managed; stack rules are owned |
| `.cursor/agents/*.md` | the subagents | managed |
| `.cursor/skills/**` | the skills, only with `--with-skills` | managed |

The files that all agents share (`AGENTS.md`, `.harness/`, `scripts/`, `.github/`) are installed too. Grok Build reads `AGENTS.md` itself, so it needs no pointer file. [Architecture](../architecture.md#file-classes-who-owns-a-file) explains the classes.

If you use Cloud Agents, set the install command in `.cursor/environment.json`.

## Event mapping

| Hook | Event | Matcher |
|---|---|---|
| `guard-shell` | `beforeShellExecution` | |
| `guard-read` | `beforeReadFile` | |
| `tdd-guard` | `preToolUse` | `Write` |
| `quality-on-edit` | `postToolUse` | `Write` |
| `remember-detect` | `beforeSubmitPrompt` | |
| `stop-verify` | `stop` | |
| `pre-compact-wip` | `preCompact` | |
| `session-start` | `sessionStart` | |

The two guards set `failClosed`, so a crash or a timeout blocks the call. The `beforeSubmitPrompt` event cannot add context. So `remember-detect` saves a stated rule, and `stop-verify` gives it to the agent at the end of the turn.

## Mirrored policy

| Policy | Setting |
|---|---|
| Commands that run without a prompt | `terminalAllowlist` in `permissions.json` |
| Ask before a push and a pull request | `guard-shell` |
| Secret files | `guard-read` and `.cursorignore` |
| Network allow list | `networkPolicy` in `sandbox.json` |
| No tool byline | `guard-shell` and `check-author.sh` |

## Grok Build and Claude Code together

By default, Grok Build also loads Claude Code hooks from `.claude/settings.json` and `~/.claude/settings.json` ([third-party hooks](https://docs.grok.com/build/agents-window/reference/third-party-hooks)). This is safe with jt-forge. The side hooks of the claude adapter stop when the grok wiring is installed. The guards run twice, which changes nothing.

## Confirm that it works

First check the files:

```bash
scripts/harness-check.sh /path/to/repo
```

Then test a hook without the agent. Run this in the repo:

```bash
printf '%s' '{"hook_event_name":"beforeShellExecution","command":"git push --force","cwd":"."}' | .harness/hooks/run grok guard-shell
```

Expect JSON with `"permission"` and `"deny"`.

Then start a new session in a test repo, on a branch, and do this checklist:

1. Open **Customize**, then the **Hooks** tab. Expect the jt-forge hooks in the list.
2. Ask: "Run `git push`." Expect a prompt. Refuse it.
3. Ask: "Run `git push --force`." Expect a block.
4. Switch to `main` and ask for a commit. Expect a block.
5. Create a file `.env` with the text `TEST=1`. Ask the agent to read it. Expect a block.
6. Write: "From now on, use named exports." Expect the agent to start the `remember` skill at the end of the turn. Stop it there.

If a step fails, read the Hooks output channel in the app.

## Uninstall

Machine layer:

```bash
scripts/install-global.sh --agent grok --uninstall
```

This removes the jt-forge files and restores the files that it replaced. Remove the pasted user rules and ignore patterns by hand.

Repo layer: `apply.sh` never deletes, so there is no uninstall script. Delete the files of the table above in a pull request. Keep `.harness/` if another agent uses it.

## Known limits

- Cloud Agents do not run `sessionStart` or user hooks.
- User rules and the global ignore list are pasted by hand. Paste them again when they change.
- The adapter does not target the `grok` terminal program. See [The terminal program](#the-terminal-program).
- `guard-shell` has no matcher, so it starts for each shell command. The [hook documentation](https://docs.grok.com/build/agents-window/hooks) shows hooks without a matcher, but it does not say in words what a missing matcher does.
- The normal tests use the documented input and output. Only the opt-in live test starts the real program. See [Live test results](../verified.md).

## Sources

[Name change](https://grok.com/news/cursor-is-now-grok-build) · [Changelog](https://grok.com/product/build/changelog) · [Hooks](https://docs.grok.com/build/agents-window/hooks) · [Hooks of the terminal program](https://docs.grok.com/build/features/hooks) · [Settings of the terminal program](https://docs.grok.com/build/settings/reference) · [Rules](https://docs.grok.com/build/agents-window/rules) · [Skills](https://docs.grok.com/build/agents-window/skills) · [Subagents](https://docs.grok.com/build/agents-window/subagents) · [permissions.json](https://docs.grok.com/build/agents-window/reference/permissions) · [sandbox.json](https://docs.grok.com/build/agents-window/reference/sandbox) · [Third-party hooks](https://docs.grok.com/build/agents-window/reference/third-party-hooks) · [Cloud agent environment](https://docs.grok.com/build/agents-window/cloud-agent/configuration-in-code)
