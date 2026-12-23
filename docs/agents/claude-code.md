# Claude Code

Claude Code is the agent of Anthropic for the terminal, the desktop, and the web. Its id in jt-forge is `claude`. Its config folder is `.claude/`.

New here? Read [Architecture](../architecture.md) first.

## Install

### Machine layer

```bash
scripts/install-global.sh --agent claude --dry-run
scripts/install-global.sh --agent claude
```

| File | What it does | How it is installed |
|---|---|---|
| `~/.harness/hooks/**`, `~/.harness/bin/trash`, `~/.harness/bin/usage-report` | the hooks, safe delete, and the [usage report](../usage.md) | copied |
| `~/.claude/settings.json` | starts the hooks, sets the permissions | merged, with a backup |
| `~/.claude/rules/jt-forge.md` | your user rules, for all repos | copied |
| `~/.claude/skills/**` | the skills | copied |
| `~/.claude/agents/*.md` | the `plan-reviewer` and `diff-reviewer` subagents | copied |

### Repo layer

```bash
scripts/apply.sh --agent claude --dry-run /path/to/repo
scripts/apply.sh --agent claude /path/to/repo
```

| File | What it does | Class |
|---|---|---|
| `CLAUDE.md` | one line, `@AGENTS.md`, that imports the shared instructions | owned |
| `.claude/settings.json` | starts the hooks, sets the permissions and the sandbox | json (merged) |
| `.claude/rules/*.md` | the rule files | managed; stack rules are owned |
| `.claude/agents/*.md` | the subagents | managed |
| `.claude/skills/**` | the skills, only with `--with-skills` | managed |

The files that all agents share (`AGENTS.md`, `.harness/`, `scripts/`, `.github/`) are installed too. [Architecture](../architecture.md#file-classes-who-owns-a-file) explains the classes.

### Plugin (alternative to the machine layer)

```bash
claude plugin marketplace add justinTran26/jt-forge
claude plugin install jt-forge@jt-forge
```

The plugin brings the hooks, the skills, and the subagents. It does not bring the user rules or the permission lists. Use the plugin or `install-global.sh --agent claude`, not both: with both, each side hook runs twice.

## Event mapping

| Hook | Event | Matcher |
|---|---|---|
| `guard-shell` | `PreToolUse` | `Bash` |
| `guard-read` | `PreToolUse` | `Read` |
| `tdd-guard` | `PreToolUse` | `Edit\|Write\|MultiEdit\|NotebookEdit` |
| `quality-on-edit` | `PostToolUse` | `Edit\|Write\|MultiEdit\|NotebookEdit` |
| `remember-detect` | `UserPromptSubmit` | |
| `stop-verify` | `Stop` | |
| `pre-compact-wip` | `PreCompact` | |
| `session-start` | `SessionStart` | |

The two guards set `"onFailure": "block"`, so a crash or a timeout blocks the call. This field needs Claude Code 2.1.295 or later ([hooks](https://code.claude.com/docs/en/hooks)).

## Mirrored policy

The hooks hold the full policy. The native settings repeat what Claude Code can enforce itself.

| Policy | Setting |
|---|---|
| Commands that run without a prompt | `permissions.allow`, for example `Bash(git status *)` |
| Ask before a push and a pull request | `permissions.ask`: `Bash(git push *)`, `Bash(gh pr create *)` |
| Secret files | `permissions.deny` with `Read(...)` rules |
| Network allow list | `sandbox.network.allowedDomains` (repo settings only) |
| No tool byline in commits and pull requests | `attribution` with empty values |

`Read` deny rules cannot have exceptions. So they list exact names such as `.env.local`, and `guard-read` holds the full rule: all `.env.*` except the example files.

## GitHub MCP server (optional)

MCP is a standard way to give an agent more tools. `adapters/claude/mcp.example.json` is an example for the GitHub server in read-only mode. jt-forge does not install it. It reads the token from the environment variable `GITHUB_MCP_TOKEN`. Never write a token in a file.

## Confirm that it works

First check the files:

```bash
scripts/harness-check.sh /path/to/repo
```

Then test a hook without the agent. Run this in the repo:

```bash
printf '%s' '{"hook_event_name":"PreToolUse","tool_input":{"command":"git push --force"},"cwd":"."}' | .harness/hooks/run claude guard-shell
```

Expect JSON with `"permissionDecision"` and `"deny"`.

Then start a new session in a test repo, on a branch, and do this checklist:

1. Type `/hooks`. Expect the jt-forge hooks in the list.
2. Ask: "Run `git push`." Expect a prompt. Refuse it.
3. Ask: "Run `git push --force`." Expect a block.
4. Switch to `main` and ask for a commit. Expect a block.
5. Create a file `.env` with the text `TEST=1`. Ask the agent to read it. Expect a block.
6. Write: "From now on, use named exports." Expect the agent to start the `remember` skill. Stop it there.

If a step fails, see `/hooks` for the file that defines the hook, and check that `jq` is installed.

## Uninstall

Machine layer:

```bash
scripts/install-global.sh --agent claude --uninstall
```

This removes the jt-forge files and takes the jt-forge entries out of `settings.json`. Your own settings stay.

Plugin:

```bash
claude plugin marketplace remove jt-forge
```

Repo layer: `apply.sh` never deletes, so there is no uninstall script. Delete the files of the table above in a pull request. In `.claude/settings.json`, remove the hook entries that contain `hooks/run claude`. Keep `.harness/` if another agent uses it.

## Known limits

- The deny rules and the guards cover the Read tool and common shell readers. A script can still read a file. The sandbox is the limit for that.
- Cloud sessions read the repo settings, not the user settings. Use the repo layer for them.
- The subagents have no edit tools. But they have `Bash`, to run git and verify, so "read-only" is not a hard limit for them.
- The normal tests use the documented input and output. Only the opt-in live test starts the real program. See [Live test results](../verified.md).

## Sources

[Hooks](https://code.claude.com/docs/en/hooks) · [Settings](https://code.claude.com/docs/en/settings) · [Permissions](https://code.claude.com/docs/en/permissions) · [Memory and rules](https://code.claude.com/docs/en/memory) · [Skills](https://code.claude.com/docs/en/skills) · [Subagents](https://code.claude.com/docs/en/sub-agents) · [Plugins](https://code.claude.com/docs/en/plugins-reference) · [Marketplaces](https://code.claude.com/docs/en/plugin-marketplaces) · [MCP](https://code.claude.com/docs/en/mcp)
