# Architecture

This page explains how jt-forge works. It needs no knowledge of harnesses. The exact contract is in [SPEC.md](SPEC.md).

## The problem

An agent program (Claude Code, Antigravity, Grok Build, or the older Gemini CLI) connects a model to your computer. The model proposes a **tool call**, for example "run this shell command" or "edit this file". The program carries it out and gives the result back to the model.

You can write rules for the model in a text file. The model usually follows them. "Usually" is not enough for a force push or a leaked key. So a harness has two parts:

| Part | Examples | Strength |
|---|---|---|
| Soft: text that the model reads | `AGENTS.md`, rule files, skills | The model can forget or misread it. |
| Hard: code that runs outside the model | hooks, permission rules, sandbox, CI | The model cannot forget it. |

jt-forge uses text to help the agent do the right thing. It uses code to stop the wrong thing.

## The parts

| Term | Meaning | Where |
|---|---|---|
| Hook | A script that the agent program runs at a fixed moment (an event). | `core/hooks/` |
| Guard | A hook that can refuse a tool call. There are two: `guard-shell` and `guard-read`. | `core/hooks/` |
| Side hook | Any other hook. It checks, reminds, or saves work. | `core/hooks/` |
| Rule | A short instruction that the agent reads in a session. | `core/rules/`, `template/rules/`, `stacks/*/rules/` |
| Skill | A longer instruction file that the agent loads only for a matching task. | `skills/` |
| Subagent | A second agent with an empty memory and one job, for example to review a diff. | `core/agents/` |
| Sensor | A tool that checks a rule, for example a linter. | `scripts/verify.d/` in each repo |
| Policy | Settings for the hooks, one file per repo. | `.harness/harness.env` in each repo |

`tdd-guard` has "guard" in its name and can refuse an edit. But it is a side hook: when it cannot run, it does not block.

## Core and adapters

The four agent programs offer almost the same features with different names. For example, the event "before a shell command" has three names: `PreToolUse`, `BeforeTool`, and `beforeShellExecution`. Two programs share the name `PreToolUse`, but they send different JSON.

A copy of each hook for each agent would drift apart. So jt-forge splits the work:

- The **core** decides. It holds each hook, rule, and prompt once. It does not know the native formats.
- An **adapter** translates. It says which event starts which hook, and it holds the native settings files. It has no logic.
- One small file per agent, `core/hooks/lib/agent-<id>.sh`, reads the native input and prints the native output.

```mermaid
flowchart TB
  events["Native event of one agent"] --> run["run: picks the agent and the hook"]
  run --> parse["agent-ID.sh: reads the native input"]
  parse --> hook["The hook: makes the decision"]
  hook --> emit["agent-ID.sh: prints the native answer"]
  emit --> back["The agent program acts on the answer"]
```

The result: a command that the guard denies for one agent is denied for all four. The tests run one table of cases against each agent.

## Two layers

| | Machine layer | Repo layer |
|---|---|---|
| Installed by | `scripts/install-global.sh` | `scripts/apply.sh` |
| Lives in | your home folder: `~/.harness/` and the config folder of each agent | the repo: `.harness/` and the config folder of each agent |
| Protects | each repo that you open on this machine | this repo, on each machine that opens it |
| Contains | hooks, user rules, skills, subagents, machine settings | hooks, `AGENTS.md`, rules, subagents, policy, check scripts, CI |
| Shared by git | no | yes |

You can use one layer alone. Use both for the best cover. The machine layer covers a repo that has no jt-forge files. The repo layer covers a teammate or a cloud session that has no machine layer.

## The life of one tool call

You use Claude Code on the branch `claude/fix-login`. The agent wants to run `git push`.

```mermaid
sequenceDiagram
  participant M as Model
  participant C as Claude Code
  participant R as run
  participant G as guard-shell
  participant U as You
  M->>C: Tool call Bash, git push
  C->>R: PreToolUse event as JSON on stdin
  R->>G: Start guard-shell with HARNESS_AGENT set to claude
  G->>G: Parse the command, read the policy, check the branch
  G-->>C: JSON answer with permissionDecision ask
  C->>U: Prompt with the reason
  U-->>C: Approve or refuse
  C-->>M: Result of the push, or the refusal
```

1. The adapter told Claude Code to start `.harness/hooks/run claude guard-shell` before each `Bash` tool call.
2. `run` checks its two arguments against fixed lists. Then it starts the hook.
3. The hook calls `hook_begin`. This reads the JSON and sets plain variables such as `HOOK_COMMAND` and `HOOK_CWD`.
4. The hook looks at the command. It finds no reason to deny: this is not a force push, and the branch is not main. A push always needs your approval, so the decision is "ask".
5. `emit_decision ask` prints the answer in the format of Claude Code.

The same decision has another format on each agent:

| Decision | Claude Code | Antigravity | Gemini CLI | Grok Build |
|---|---|---|---|---|
| allow | no output | `decision` is `allow` | `{}` | `{"permission":"allow"}` |
| ask | `permissionDecision` is `ask` | `decision` is `force_ask` | `decision` is `deny`, with the command for you to run | `permission` is `ask` |
| deny | `permissionDecision` is `deny` | `decision` is `deny` | `decision` is `deny` | `permission` is `deny` |

[Hooks](hooks.md) has the events of each agent. Sources: the hook pages of [Claude Code](https://code.claude.com/docs/en/hooks), [Antigravity](https://antigravity.google/docs/hooks), [Gemini CLI](https://geminicli.com/docs/hooks/reference/), and [Grok Build](https://docs.grok.com/build/agents-window/hooks).

## Why allow prints nothing on Claude Code

On Claude Code, a hook that answers `allow` skips the permission prompt. That would make the guard an approver: each command that it does not know would run without a prompt. The guard must only refuse or ask. So for "allow" it stays silent, and the normal permission flow of Claude Code decides.

The word `allow` has another meaning on Antigravity. There, it passes the call to the normal permission check. The answer that skips the prompt is `auto_approve`, and jt-forge never uses it.

## Why guards fail closed

A hook can fail. For example, `jq` can be missing, so the hook cannot read its input. There are two ways to handle this:

- **Fail open:** the action continues. This is right for a reminder or a lint check. A broken reminder must not stop your work.
- **Fail closed:** the action is blocked. This is right for a guard. If a broken guard let commands through, you would think that you are protected when you are not.

A guard that cannot run prints a message and exits with code 2. Claude Code, Gemini CLI, and Grok Build treat code 2 as "block". The adapters add a second safety net where the agent has one: `onFailure: "block"` on Claude Code and `failClosed: true` on Grok Build. They block when the script crashes or times out.

Antigravity is different: it ignores a hook that fails, and the call continues. So for this agent, `run` changes each failure of a guard into a "deny" answer with exit code 0. The command in `hooks.json` does the same when `run` is missing. A guard that times out still does not block there.

If each command is suddenly blocked, read the message. The usual fix is to install `jq`. A desktop app can have a short `PATH`, so the hooks also look for `jq` in `/opt/homebrew/bin` and `/usr/local/bin`.

## Why hooks do not run twice

With both layers installed, the agent program runs the machine hooks and the repo hooks for the same event. Two guards are harmless: the second "deny" changes nothing. Two side hooks are not harmless. You would get two verify runs and two commit reminders. So side hooks follow two rules:

1. **The repo copy wins.** A side hook of the machine layer stops when the repo has its own jt-forge wiring for this agent.
2. **The native host wins.** Grok Build can also load the hooks of Claude Code from `.claude/settings.json`. When a Claude hook sees that it runs inside Grok Build, and the grok wiring is installed, it stops. The grok hook does the work. Source: [third-party hooks](https://docs.grok.com/build/agents-window/reference/third-party-hooks).

Guards ignore both rules. They always run.

## File classes: who owns a file

You run `apply.sh` again to get a new version of jt-forge. It must update the harness and keep your edits. So each file has a class:

| Class | Meaning | Examples | When your copy differs |
|---|---|---|---|
| managed | jt-forge owns it. Do not edit it. | `.harness/hooks/**`, `scripts/verify`, `.claude/agents/*.md` | `--update` replaces it. Else the script skips it and shows the diff. |
| owned | The repo owns it. Edit it. | `AGENTS.md`, `.harness/harness.env`, `.github/**` | The script never replaces it. It skips it and shows the diff. |
| json | You and jt-forge share it. | `.claude/settings.json`, `.agents/hooks.json`, `.gemini/settings.json` | The script merges. Your value wins. |

A merge adds the jt-forge hooks and the list entries that are missing. It does not change your other keys. A second merge gives the same file.

`.harness/lock` records the version, the agents, the stacks, and the skills choice. So the next `apply.sh` and `harness-check.sh` need no flags. If you give `--agent` or `--stack`, the new list replaces the recorded list. To add an agent, name the old ones too.

## The other checks

Hooks are one line of defense. The others catch what a hook misses:

| Check | When | Catches |
|---|---|---|
| Native permission rules | before a tool call | the same policy, enforced by the agent program |
| Sandbox | while a command runs | network and file access of a script, where the agent has a sandbox |
| pre-commit | at `git commit` | secrets, bad commit messages |
| `scripts/verify` | at the end of a turn, and in CI | failed tests, lint, layer rules |
| CI | on each pull request | all of the above, also for commits made without the harness |
| Branch protection | on GitHub | a push or merge that nobody reviewed |

## Next

- [Hooks](hooks.md): each hook in detail, and the policy file.
- One page for each agent: [Claude Code](agents/claude-code.md), [Antigravity](agents/antigravity.md), [Grok Build](agents/grok-build.md), and [Gemini CLI (legacy)](agents/gemini-cli.md).
- [Worktrees and sandboxes](isolation.md): how to run agents in parallel.
- [Usage log and report](usage.md): tokens, turns, and guard answers of each session.
- [Rule loop](rule-loop.md): how a repeated mistake becomes a rule.
- [Contributing](../CONTRIBUTING.md): how to add a hook or an agent.
