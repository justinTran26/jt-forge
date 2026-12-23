# Worktrees and sandboxes

This page explains how to run agent sessions in parallel, and which limits the operating system can add.

## Worktrees

A git worktree is a second folder for the same repo, with its own files and its own branch. Give each session its own worktree. Then two agents do not edit the same files.

### Start a session in a worktree

| Agent | How | Location | Cleanup |
|---|---|---|---|
| Claude Code | `claude --worktree <name>`, or `-w` | `.claude/worktrees/<name>/`, on the branch `worktree-<name>` | At the end of the session, Claude Code removes a clean worktree or asks you. |
| Grok Build, `grok` CLI | `grok -w`, or `grok --worktree=<name>` | `~/.grok/worktrees/<repo>/<name>`, on no branch | `grok worktree list`, `rm`, and `gc`. An automatic cleanup removes session worktrees after seven days, but not one with changes. |
| Grok Build, IDE | `/worktree <task>` | see `git worktree list` | `/delete-worktree`. An automatic cleanup keeps the newest 25. **It does not check for uncommitted work.** |
| Antigravity app | Select **New Worktree Mode** when you start a conversation. | not documented | not documented |
| Gemini CLI (legacy) | Set `experimental.worktrees` to `true`. Then run `gemini --worktree <name>`. | `.gemini/worktrees/` | by hand, with `git worktree remove` |

You can also use git alone. This works with each agent:

```bash
git worktree add ../my-repo-login -b feat/login
cd ../my-repo-login
```

### Before you start

1. Commit the jt-forge files first. A worktree contains only committed files.
2. Add `.claude/worktrees/` and `.gemini/worktrees/` to `.gitignore`.
3. Install the dependencies in the new worktree. For Grok Build, you can put the commands in `.cursor/worktrees.json`. The keys are `setup-worktree-unix`, `setup-worktree-windows`, and `setup-worktree`. jt-forge does not install this file.
4. If `grok -w` gives you a checkout without a branch, create a branch before you commit: `git switch -c grok/<topic>`. The guard blocks a commit on `main` only. It does not block a commit without a branch.

Do not copy `.env` into a worktree if the agent does not need it. Claude Code copies the files that `.worktreeinclude` names. jt-forge does not install this file.

### What the harness does there

`tests/test-worktree.sh` checks these points for all four agents:

| Part | In a worktree |
|---|---|
| Hooks and policy | Each worktree uses its own `.harness/` files, from its own branch. |
| Commit on main | The guard reads the branch of the folder where the command runs. A commit on the branch of the worktree is allowed. `git -C <main checkout> commit` is denied. |
| Event log (`jt-forge-events`) | One file for each worktree, in its own git folder. |
| Stop counter (`harness-stop-<agent>`) | One file for each worktree. Two sessions do not count together. |
| Usage log (`jt-forge-usage.tsv`) | Shared. All worktrees write to one file. See [Usage log](usage.md). |
| Git identity | Shared. All worktrees use the same git config. |

Two sessions in the **same** folder share the event log and the stop counter. Use one worktree for each session.

### A session that moves into a worktree

Claude Code can move a running session into a worktree. The desktop app can also start a session in one. Then Claude Code starts the hooks in the main checkout, and `CLAUDE_PROJECT_DIR` names the main checkout ([worktrees](https://code.claude.com/docs/en/worktrees)). Only the field `cwd` of the hook input names the worktree.

So the hooks compare the two folders. When both belong to the same repo, the hooks use the worktree. `stop-verify` then checks the worktree, and the events go into its log. The hook scripts come from the main checkout.

## Sandboxes

A sandbox limits what a command can do while it runs. A guard reads the command before it runs. The guard cannot see what a script does. The sandbox can stop it. Use both.

| Agent | Sandbox | Default | What jt-forge sets | What you set |
|---|---|---|---|---|
| Claude Code | For shell commands on macOS, Linux, and WSL2. It limits writes and the network. | off | Repo layer: `sandbox.enabled` is `true`, and `sandbox.network.allowedDomains` (`adapters/claude/settings.repo.json`). The machine layer sets nothing. | On Linux and WSL2, install the two packages that the setup page names. Run `/sandbox` to see the status. |
| Grok Build, desktop app | For commands. It limits files and the network. | `workspace_readwrite`, network denied | The network allow list (`adapters/grok/sandbox.repo.json`). Machine layer: also `readBoundary` is `workspace` (`adapters/grok/sandbox.global.json`). | Nothing. `readBoundary` needs version 3.23 or later. |
| Grok Build, `grok` CLI | Landlock on Linux, Seatbelt on macOS. It uses profiles. | off | Nothing. We found no documentation that this CLI reads `sandbox.json`. | Start it with `grok --sandbox workspace` or another profile. On macOS, no built-in profile blocks the network of commands. |
| Antigravity | Seatbelt on macOS, namespaces on Linux, AppContainer on Windows. | App: on with the presets **Request Review** and **Auto**. CLI: off. | Nothing. | App: **Settings** > **Permissions** > **Permission Preset**. CLI: `agy --sandbox`, or `enableTerminalSandbox` in its settings. |
| Gemini CLI (legacy) | Seatbelt on macOS, a container, or another method. | off | Nothing. | `gemini --sandbox`, or `tools.sandbox` in `settings.json`. |

The allow list has the same five hosts for Claude Code and Grok Build: `registry.npmjs.org`, `github.com`, `api.github.com`, `pypi.org`, and `files.pythonhosted.org`.

The sandbox of Claude Code covers shell commands only. The tools that read and edit files, the hooks, and the MCP servers run outside it. Its documentation says that it is not a security boundary.

## Why there is no container image

jt-forge ships no container image. There are two reasons:

1. Each of the four agents has its own sandbox. A second one adds a layer that you must keep up to date.
2. We do not test the agents in a container. This repo does not ship what it does not test.

For a hostile repo, a container or a virtual machine is the stronger limit. Then use the instructions of your agent, for example the [sandbox environments](https://code.claude.com/docs/en/sandbox-environments) of Claude Code.

## Sources

Claude Code: [worktrees](https://code.claude.com/docs/en/worktrees), [sandboxing](https://code.claude.com/docs/en/sandboxing) · Grok Build: [CLI worktrees](https://docs.grok.com/build/features/worktrees), [worktree configuration](https://docs.grok.com/build/agents-window/configuration/worktrees), [CLI sandbox](https://docs.grok.com/build/features/sandbox), [`sandbox.json`](https://docs.grok.com/build/agents-window/reference/sandbox) · Antigravity: [projects](https://antigravity.google/docs/projects), [sandbox](https://antigravity.google/docs/sandbox) · Gemini CLI: [worktrees](https://geminicli.com/docs/cli/git-worktrees/), [sandbox](https://geminicli.com/docs/cli/sandbox/)
