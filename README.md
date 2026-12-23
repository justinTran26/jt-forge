# jt-forge

[![ci](https://github.com/justinTran26/jt-forge/actions/workflows/ci.yml/badge.svg)](https://github.com/justinTran26/jt-forge/actions/workflows/ci.yml)

jt-forge is one harness for four AI coding agents: Claude Code, Antigravity, Grok Build, and Gemini CLI (legacy).

| | Claude Code | Antigravity | Grok Build desktop app (named Cursor until 30 November 2026) | Gemini CLI (legacy) |
|---|---|---|---|---|
| Id in jt-forge | `claude` | `antigravity` | `grok` | `gemini` |
| Config folder | `.claude/` | `.agents/` | `.cursor/` | `.gemini/` |
| Hooks | all eight | seven; it has no event for `pre-compact-wip` | all eight | all eight |
| Skills and subagents | yes | yes | yes | yes |
| Instruction file | `CLAUDE.md`, which imports `AGENTS.md` | `AGENTS.md` | `AGENTS.md` | `AGENTS.md` and `GEMINI.md` |
| Details | [Claude Code](docs/agents/claude-code.md) | [Antigravity](docs/agents/antigravity.md) | [Grok Build](docs/agents/grok-build.md) | [Gemini CLI](docs/agents/gemini-cli.md) |

Google replaced Gemini CLI with Antigravity in June 2026 ([announcement](https://developers.googleblog.com/en/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)). `apply.sh` adds Gemini CLI only when you name it with `--agent gemini`, or when the repo already uses it.

The Grok Build adapter is for the desktop app. The `grok` terminal program has its own format, and also reads these hooks by default. [Grok Build](docs/agents/grok-build.md#the-terminal-program) explains the limits.

## Try it in ten seconds

You need only `bash`, `git`, and `jq`. Clone this repo, and run this command in the clone. It gives the guard the same input that Claude Code gives it before a shell command. The text `git push --force` is only input for the guard, so nothing is pushed.

```bash
echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git push --force"}}' |
  core/hooks/run claude guard-shell | jq .
```

The guard answers:

```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": "Blocked: force push or remote delete. Never force push or delete remote branches."
  }
}
```

This is the same command in the format of Antigravity:

```bash
echo '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git push --force"}}}' |
  core/hooks/run antigravity guard-shell | jq .
```

```json
{
  "decision": "deny",
  "reason": "Blocked: force push or remote delete. Never force push or delete remote branches."
}
```

The decision is the same. Only the format is different. `tests/test-playbook.sh` runs these commands and compares the output with this page.

## What is a harness?

An AI coding agent is a model that can read files, edit files, and run commands. The model decides what to try. A **harness** is all that surrounds the model: the rules it reads, the checks on its work, and the limits on its commands. A rule in a prompt is soft, because the model can forget it. A **hook** is a script that the agent program runs at a fixed moment, for example before each shell command. A hook does not forget, so jt-forge puts its important rules in hooks.

Example: the agent wants to run `git push --force`. The agent program first gives the command to a jt-forge hook. The hook answers "deny" and gives the reason. The command does not run, and the agent reads the reason.

## How it fits together

```mermaid
flowchart LR
  subgraph forge["jt-forge (this repo)"]
    core["core and skills: one copy of the logic and text"]
    adapters["adapters: one thin folder per agent"]
    core --> adapters
  end
  adapters -->|"install-global.sh"| machine["Machine layer: your home folder"]
  adapters -->|"apply.sh"| repo["Repo layer: files in each repo"]
  machine --> claude["Claude Code"]
  machine --> antigravity["Antigravity"]
  machine --> grok["Grok Build"]
  machine --> gemini["Gemini CLI (legacy)"]
  repo --> claude
  repo --> antigravity
  repo --> gemini
  repo --> grok
```

- The **core** holds the hooks, rules, and subagent prompts. It names no agent.
- An **adapter** translates the core for one agent: event names, settings, and file paths.
- The **machine layer** protects each repo that you open on one computer.
- The **repo layer** travels with the repo. Your team, CI, and cloud agents get it too.

[docs/architecture.md](docs/architecture.md) explains this step by step.

## Quick start

You need `bash` (3.2 or later), `git`, and `jq`. Clone this repo. Then run these commands in the clone.

1. Install the machine layer. Look at the dry run first.

   ```bash
   scripts/install-global.sh --dry-run
   scripts/install-global.sh
   ```

   The script finds the agents on your machine. To pick one, add `--agent claude`, `--agent antigravity`, `--agent grok`, or `--agent gemini`.

   For Antigravity, also add the [permission rules](adapters/antigravity/permissions.md) by hand.

2. Add the repo layer to a repo. The script copies files. It never commits.

   ```bash
   scripts/apply.sh --dry-run /path/to/repo
   scripts/apply.sh /path/to/repo
   ```

   Use `--agent` to pick agents. Use `--stack expo-rn` or `--stack fastapi` to add the checks for that stack.

3. Fill in the placeholders in the new `AGENTS.md`. If you used no stack, add one check script to `scripts/verify.d/`.

4. Check the repo now, and again after each update of jt-forge.

   ```bash
   scripts/harness-check.sh /path/to/repo
   ```

5. Do the first-session checklist of your agent: [Claude Code](docs/agents/claude-code.md#confirm-that-it-works), [Antigravity](docs/agents/antigravity.md#confirm-that-it-works), [Gemini CLI](docs/agents/gemini-cli.md#confirm-that-it-works), [Grok Build](docs/agents/grok-build.md#confirm-that-it-works).

**Claude Code plugin.** As an alternative to step 1, Claude Code can install the hooks, skills, and subagents as a plugin:

```bash
claude plugin marketplace add justinTran26/jt-forge
claude plugin install jt-forge@jt-forge
```

Use the plugin or `install-global.sh --agent claude`. Do not use both.

**Remove the machine layer.** This removes what jt-forge added and keeps your own settings:

```bash
scripts/install-global.sh --uninstall
```

## What it enforces

Rules in a prompt are soft. Hooks, native permission rules, the sandbox, CI, and GitHub branch protection are the hard limits. "None" means that only text asks for it.

| Rule | Hard limit | Soft help |
|---|---|---|
| Work only on branches. Never commit or push to main. | `guard-shell` hook, GitHub branch protection (you turn it on) | `AGENTS.md` |
| Ask before `git push` and `gh pr create`. | `guard-shell` hook, native ask rules (Claude Code, Gemini CLI; on Antigravity you enter them) | user rules |
| Never force push, merge, or skip hooks. | `guard-shell` hook | user rules |
| Commit only as the repo owner. | `guard-shell` hook | `scripts/check-author.sh` warns (local, pre-commit, CI) |
| Run verify before "done". | CI | `stop-verify` hook sends failures back, `AGENTS.md` |
| No secrets in git. | gitleaks (pre-commit and CI) | `module-git-review` skill |
| Network blocked by default. | Agent sandbox: Grok Build and Claude Code. jt-forge does not set it on Antigravity or Gemini CLI. | none |
| Never read secret files (shell or editor). | `guard-shell` and `guard-read` hooks, native deny rules or ignore files | user rules |
| Delete with trash. Recursive `rm` only for rebuildable folders. | `guard-shell` hook | `scripts/trash` |
| One package manager per repo. | `guard-shell` hook, set in `.harness/harness.env` | none |
| Save work before the context is compacted. | `pre-compact-wip` hook (local commit, branch only). Not on Antigravity. | none |
| Commit verified work. | none | `stop-verify` hook (one follow-up message) |
| Test first (opt-in: `TDD_GUARD=1`). | `tdd-guard` hook | `10-coding-principles` rule |
| Lint and format each edited file. | none | `quality-on-edit` hook reports problems to the agent |
| Turn mistakes into rule proposals. Never edit rules alone. | review of the pull request | hooks log events, `stop-verify` hook, `compound` skill |
| Review the plan before code. | none | `plan-review` skill, `plan-reviewer` subagent |
| Keep layers clean (UI does not import data; routers, services, repositories). | dependency-cruiser, import-linter (verify and CI, when installed) | `module-architecture` skill |
| Lasting rules go through a reviewed PR. Rule files stay short. | `scripts/propose-rule.sh` never commits to main | `remember-detect` hook, `remember` skill, `scripts/rule-budget.sh` warns |
| Keep files and functions small (400 lines per file, 70 per function, complexity 10, depth 3). | with `SIZE_STRICT=1`: ESLint `max-lines`, `max-lines-per-function`, `complexity`, `max-depth`; Ruff `C901`, `PLR0915`; `scripts/file-length.sh` | the same checks warn by default |
| No type escape hatches or swallowed errors. | with `SIZE_STRICT=1`: ESLint `no-empty`, `no-await-in-loop`, typescript-eslint `no-explicit-any`, `no-non-null-assertion`, `ban-ts-comment`; Ruff `ANN401`, `PGH003`, `E722`, `S110` | the same checks warn by default |
| Conventional Commits (`type(scope): subject`). | commitlint (pre-commit commit-msg hook, CI) | `AGENTS.md` |
| Fresh-context review before a PR. CRITICAL findings block it. | none | `pr-ready` skill, `diff-reviewer` subagent |
| Know the cost: tokens, turns, and checks of each session. | none | The hooks write a [usage log](docs/usage.md) on your machine. `scripts/usage-report` shows it. No model tokens. |
| PR text: Why, What changed, Verification proof, Risk and rollback. | `scripts/propose-rule.sh` checks the headings of rule PRs | `.github/pull_request_template.md` |

The harness lowers the risk of agent mistakes. It is not a sandbox against a hostile model. See [SECURITY.md](SECURITY.md).

## How the agents differ

The guards make the same decision on every agent. The agents differ in what a hook can say.

| | Claude Code | Antigravity | Gemini CLI | Grok Build |
|---|---|---|---|---|
| Guard says "ask" | You get a prompt. | You get a prompt. | Hooks cannot ask. The guard denies, and the agent gives you the command to run. `ASK_FALLBACK` changes this. | You get a prompt. |
| Allowed commands list | `permissions.allow` | by hand, in the settings | `tools.allowed` | `terminalAllowlist` |
| Secret files, native layer | `permissions.deny` | by hand, in the settings | `.geminiignore` | `.cursorignore` |
| Network allow list | `sandbox.network.allowedDomains` (repo settings) | none from jt-forge | none; use `tools.sandbox` | `sandbox.json` |
| A lasting rule in your prompt | The agent gets the note at once. | The agent gets the note at once. | The agent gets the note at once. | The agent gets the note at the end of the turn. |
| User rules | installed as a file | installed as a file | installed as a file | you paste them by hand |
| Cloud sessions | read the repo settings, not the user settings | not checked | not checked | run the repo hooks, except `session-start` |

The normal tests feed each hook the documented input and check the documented output. They do not run the four agent programs. An opt-in live test does: `tests/live/run.sh --agent claude`. It uses your model quota, so it asks first. [Live test results](docs/verified.md) shows what ran and what did not. [The specification](docs/SPEC.md) lists all known limits and sources.

## Short rules on purpose

The template `AGENTS.md` stays under 60 lines. Detail lives in **skills**: instruction files that an agent loads only when a task needs them. In one study, context files did not raise task success and raised inference cost by over 20% ([Gloaguen et al., ETH Zurich SRI Lab, 2026](https://www.sri.inf.ethz.ch/publications/gloaguen2026agentsmd)). HumanLayer keeps its root file under 60 lines and uses progressive disclosure ([Writing a good CLAUDE.md](https://www.humanlayer.com/blog/writing-a-good-claude-md)).

When you state a lasting rule, the harness helps the agent turn it into a pull request. You review and merge it. See [docs/rule-loop.md](docs/rule-loop.md).

## Cost

| What | Cost |
|---|---|
| `guard-shell`, allowed command (`git status`) | 58 to 71 ms for each call |
| `guard-shell`, denied command (`git push --force`) | 161 to 191 ms for each call |
| `guard-read`, allowed file | 41 to 55 ms for each call |
| `guard-read`, denied file | 146 to 240 ms for each call |
| Text that loads on every turn (template `AGENTS.md` and two rules) | 63 lines, about 900 tokens (estimate) |
| Hooks and the usage log | no model tokens, except for the messages that a hook sends to the agent |

The times are medians of 20 calls. The range covers the four agents. Measured on 2026-12-23 on one laptop with `scripts/bench.sh`; run it to measure yours.

The test suite (`tests/run-all.sh`) has 3710 checks on the same date.

## Repo layout

| Path | Content |
|---|---|
| `core/` | Hooks, subagent prompts, user rules, default policy, `trash`, `usage-report` |
| `skills/` | Skills, shared by every agent |
| `adapters/` | One folder per agent: wiring and native settings. No logic. |
| `template/` | Files for each repo: `AGENTS.md`, rules, scripts, CI |
| `stacks/` | Extra rules and checks for `expo-rn` and `fastapi` |
| `scripts/` | Install, apply, check, sync, and build scripts |
| `tests/` | Bash tests. No test framework. |
| `docs/` | The pages below |
| `.claude-plugin/` | Claude Code plugin and marketplace manifests |

## Documentation

| Page | Read it when |
|---|---|
| [Architecture](docs/architecture.md) | You want to understand how it works. Start here. |
| [Hooks](docs/hooks.md) | You want to know what each hook does, or change the policy. |
| [Claude Code](docs/agents/claude-code.md), [Antigravity](docs/agents/antigravity.md), [Grok Build](docs/agents/grok-build.md), [Gemini CLI (legacy)](docs/agents/gemini-cli.md) | You install or test one agent. |
| [Live-agent test results](docs/verified.md) | You want to know what was tested with the real agent programs. |
| [Usage log and report](docs/usage.md) | You want to see tokens, turns, and guard answers for each repo. |
| [Worktrees and sandboxes](docs/isolation.md) | You run agents in parallel, or you want more isolation. |
| [Rule loop and playbook](docs/rule-loop.md) | You want to add, change, or prune rules. |
| [Upgrading](docs/upgrading.md) | You use version 0.5. |
| [Specification](docs/SPEC.md) | You need the exact contract. |
| [Contributing](CONTRIBUTING.md), [Security](SECURITY.md), [Changelog](CHANGELOG.md) | You change jt-forge or report a problem. |

## Credits and license

Ideas from other public setups, and their licenses: see [CREDITS.md](CREDITS.md).

MIT. See [LICENSE](LICENSE).
