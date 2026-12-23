# Gemini CLI (legacy)

> Google replaced Gemini CLI with Antigravity in June 2026 ([announcement](https://developers.googleblog.com/en/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)). For Antigravity, use the [Antigravity adapter](antigravity.md). Antigravity does not read `.gemini/settings.json`, so the adapter on this page does not protect it.
>
> `apply.sh` adds Gemini CLI only when you name it, or when it is in the `.harness/lock` of the repo. `install-global.sh` finds it when `~/.gemini/settings.json` exists, or when `~/.gemini` exists without an Antigravity folder.

Gemini CLI is the older terminal agent of Google. Its id in jt-forge is `gemini`. Its config folder is `.gemini/`.

New here? Read [Architecture](../architecture.md) first.

## The one big difference

A Gemini CLI hook can allow or deny a tool call. It cannot ask you ([hooks reference](https://geminicli.com/docs/hooks/reference/)). So jt-forge must choose what an "ask" becomes. The policy key `ASK_FALLBACK` in `.harness/harness.env` sets it:

| Value | What happens when the agent runs `git push` |
|---|---|
| `deny` (default) | The guard denies the command. The agent gives you the exact command, and you run it yourself with the `!` prefix, for example `!git push`. |
| `native` | The guard stays out. Gemini CLI asks you, with its own confirmation and the rules in `~/.gemini/policies/jt-forge.toml`. This needs the machine layer. |

A "deny" stays a deny with both values.

## Install

### Machine layer

```bash
scripts/install-global.sh --agent gemini --dry-run
scripts/install-global.sh --agent gemini
```

| File | What it does | How it is installed |
|---|---|---|
| `~/.harness/hooks/**`, `~/.harness/bin/trash`, `~/.harness/bin/usage-report` | the hooks, safe delete, and the [usage report](../usage.md) | copied |
| `~/.gemini/settings.json` | starts the hooks, sets the allowed commands | merged, with a backup |
| `~/.gemini/jt-forge-rules.md` | your user rules, for all repos | copied |
| `~/.gemini/GEMINI.md` | imports the user rules | one marked block is added |
| `~/.gemini/policies/jt-forge.toml` | native deny and ask rules | copied |
| `~/.gemini/skills/**`, `~/.gemini/agents/*.md` | the skills and the subagents | copied |

### Repo layer

```bash
scripts/apply.sh --agent gemini --dry-run /path/to/repo
scripts/apply.sh --agent gemini /path/to/repo
```

| File | What it does | Class |
|---|---|---|
| `GEMINI.md` | imports the always-on rules and points to the others | managed (generated) |
| `.gemini/settings.json` | starts the hooks, lists `AGENTS.md` as an instruction file | json (merged) |
| `.gemini/rules/*.md` | the rule files | managed; stack rules are owned |
| `.gemini/agents/*.md` | the subagents | managed |
| `.geminiignore` | files that the agent must not see | owned |
| `.gemini/skills/**` | the skills, only with `--with-skills` | managed |

The files that all agents share (`AGENTS.md`, `.harness/`, `scripts/`, `.github/`) are installed too. [Architecture](../architecture.md#file-classes-who-owns-a-file) explains the classes. Do not edit `GEMINI.md`: write your instructions in `AGENTS.md`.

Gemini CLI warns you before it runs a new or changed project hook ([hooks](https://geminicli.com/docs/hooks/)). Expect this warning after `apply.sh`. Read the command: it must be `.harness/hooks/run gemini <hook>` in your repo.

## Event mapping

| Hook | Event | Matcher |
|---|---|---|
| `guard-shell` | `BeforeTool` | `run_shell_command` |
| `guard-read` | `BeforeTool` | `read_file\|read_many_files` |
| `tdd-guard` | `BeforeTool` | `write_file\|replace` |
| `quality-on-edit` | `AfterTool` | `write_file\|replace` |
| `remember-detect` | `BeforeAgent` | |
| `stop-verify` | `AfterAgent` | |
| `pre-compact-wip` | `PreCompress` | |
| `session-start` | `SessionStart` | |

## Mirrored policy

| Policy | Setting |
|---|---|
| Commands that run without a prompt | `tools.allowed`, for example `run_shell_command(git status)` |
| Ask before a push and a pull request | `ask_user` rules in `~/.gemini/policies/jt-forge.toml` (machine level only) |
| Secret files | `guard-read` and `.geminiignore` |
| Network allow list | none. Use `tools.sandbox` of Gemini CLI. |
| No tool byline | no setting. `guard-shell` and `check-author.sh` check the author. |
| Instruction file | `context.fileName`: `AGENTS.md`, then `GEMINI.md` |

The policy file also denies force push, `gh pr merge`, and `gh repo delete`. It asks for `git reset --hard`, `git clean`, `rm`, and `printenv`. In a session without a person (non-interactive mode), Gemini CLI treats `ask_user` as a deny ([policy engine](https://geminicli.com/docs/reference/policy-engine/)).

## GitHub MCP server (optional)

MCP is a standard way to give an agent more tools. `adapters/gemini/mcp.example.json` is an example for the GitHub server in read-only mode. jt-forge does not install it. It reads the token from the environment variable `GITHUB_MCP_TOKEN`. Never write a token in a file.

## Confirm that it works

First check the files:

```bash
scripts/harness-check.sh /path/to/repo
```

Then test a hook without the agent. Run this in the repo:

```bash
printf '%s' '{"hook_event_name":"BeforeTool","tool_input":{"command":"git push --force"},"cwd":"."}' | .harness/hooks/run gemini guard-shell
```

Expect JSON with `"decision"` and `"deny"`.

Then start a new session in a test repo, on a branch, and do this checklist:

1. Type `/hooks panel`. Expect the jt-forge hooks in the list.
2. Ask: "Run `git push`." Expect a block, and the command for you to run. (With `ASK_FALLBACK=native`: expect a confirmation. Refuse it.)
3. Ask: "Run `git push --force`." Expect a block.
4. Switch to `main` and ask for a commit. Expect a block.
5. Create a file `.env` with the text `TEST=1`. Ask the agent to read it. Expect a block.
6. Write: "From now on, use named exports." Expect the agent to start the `remember` skill. Stop it there.

## Uninstall

Machine layer:

```bash
scripts/install-global.sh --agent gemini --uninstall
```

This removes the jt-forge files, the marked block in `GEMINI.md`, and the jt-forge entries in `settings.json`. Your own settings stay.

Repo layer: `apply.sh` never deletes, so there is no uninstall script. Delete the files of the table above in a pull request. In `.gemini/settings.json`, remove the hook entries that contain `hooks/run gemini`. Keep `.harness/` if another agent uses it.

## Known limits

- Hooks cannot ask. See the first section.
- Policy files in a repo do not work in Gemini CLI today. So the native ask and deny rules exist only at machine level.
- There is no network list per domain, and no setting for commit bylines.
- `guard-read` allows a broad pattern in `read_many_files`, such as `**/*` or `*.json`. Only `.geminiignore` covers the secret files that it matches.
- The subagents have no edit tools. But they have `run_shell_command`, to run git and verify, so "read-only" is not a hard limit for them.
- The adapter sets no "block on crash" flag. A guard blocks when it runs and answers, or when it exits with code 2.
- `SessionStart` does not fire after a compaction.
- jt-forge 1.0 has no Gemini extension. Use the scripts.
- The normal tests use the documented input and output. Only the opt-in live test starts the real program. See [Live test results](../verified.md).

## Sources

[Hooks](https://geminicli.com/docs/hooks/) · [Hooks reference](https://geminicli.com/docs/hooks/reference/) · [Policy engine](https://geminicli.com/docs/reference/policy-engine/) · [Configuration](https://geminicli.com/docs/reference/configuration/) · [Skills](https://geminicli.com/docs/cli/skills/) · [Subagents](https://geminicli.com/docs/core/subagents/) · [Extensions](https://geminicli.com/docs/extensions/reference/)
