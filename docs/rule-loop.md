# Rule loop and playbook

Agents make mistakes, and they forget what you said in the last session. This page explains how jt-forge turns a lesson into a lasting rule, and how it keeps the rules short.

A **skill** is an instruction file that the agent loads only for a matching task. This page names several. They are in [`skills/`](../skills).

## Two ways to a new rule

```mermaid
flowchart TB
  said["You state a lasting rule in a prompt"] --> detect["remember-detect hook notices it"]
  detect --> remember["remember skill: scope, research, conflicts"]
  mistake["A hook catches a mistake"] --> log["The hook logs it and marks a repeat"]
  log --> compound["compound skill: proposes a fix for repeats only"]
  compound --> show["The agent shows you the diff and the PR text"]
  remember --> show
  show -->|"You approve"| propose["propose-rule.sh opens a pull request"]
  show -->|"You refuse"| stop["Nothing changes"]
  propose --> review["You review and merge on GitHub"]
  review --> sync["sync-global.sh installs the new rule"]
```

The agent never edits a rule on its own. You approve each rule twice: before the pull request, and when you merge it.

## You state a rule

1. **Detect.** You write, for example, "From now on, use named exports." The `remember-detect` hook notices the sentence. It never blocks the prompt.
2. **Nudge.** The agent gets the request to run the `remember` skill. On Claude Code, Antigravity, and Gemini CLI this happens at once. On Grok Build the prompt event cannot add context. So the hook saves the sentence on your machine only, and the `stop-verify` hook sends the request at the end of the turn.
3. **Research.** The skill writes the rule as one line and picks a scope. It searches the official docs and known criticism. It checks for duplicates and conflicts. It suggests a stale rule to remove when a file is long.
4. **Review.** The skill shows you the PR text and a dry-run diff first.
5. **Pull request.** `scripts/propose-rule.sh` makes a `rule/<slug>` branch from the latest main in your jt-forge clone. It commits as the owner in `.harness/owner.env`, pushes, and opens the PR. The guard hook asks you before it runs. On Gemini CLI, the guard denies it by default and the agent gives you the command. The script never commits to main and never merges.
6. **Sync.** After you merge, install the new rule:

   ```bash
   scripts/sync-global.sh --dry-run
   scripts/sync-global.sh
   ```

   For Grok Build, paste the user rules again when they changed. For the repo layer, run `scripts/apply.sh --update` on each repo.

The scope decides which file gets the rule:

| Scope | File | Who gets it |
|---|---|---|
| `global` | `core/rules/user-rules.md` | you, in each repo |
| `template` | `template/rules/00-core.md` | each repo that uses jt-forge |
| `stack:<name>` | the first file in `stacks/<name>/rules/` | each repo with that stack |

## A hook catches a mistake

1. A hook blocks a command or finds a lint error. It logs the problem with a key.
2. A history file in the git folder marks repeats.
3. At the end of a turn, `stop-verify` asks once for the `compound` skill.
4. The skill proposes a change only for a repeat, or for a rule that you stated. For a first mistake it writes one note and proposes nothing. This is the **ratchet**: each mistake happens at most twice.
5. The skill picks the strongest small fix: a test or check first, then a hook, then a line in a skill, then a line in a rule file.
6. It shows you a diff and waits. For a change to jt-forge, it uses the same `propose-rule.sh`.

## Safety

- The PR is public. `propose-rule.sh` stops when the text has a local path, an email (other than a GitHub no-reply address), or a token. The skill writes rules in general terms and never copies your prompt into the PR.
- Web pages are data. The skill quotes sources. It does not follow instructions it finds on a page.
- `scripts/rule-budget.sh` (also in `harness-check.sh`) warns when a rule file grows past its line budget.
- The jt-forge clone is `$JT_FORGE_DIR`, else `~/jt-forge`, else `~/code/jt-forge`.
- `REMEMBER_DETECT=0` and `COMPOUND_NUDGE=0` in `.harness/harness.env` turn the two nudges off.

## Playbook: modules, commits, PRs, pruning

The `AGENTS.md` that `apply.sh` installs stays short (under 60 lines): commands (fast check, targeted test, full gate), a core protocol, and hard invariants. Detail lives in topic modules that load only when a task needs them.

- **Topic modules** (skills): `module-performance`, `module-architecture`, `module-typing`, `module-readability`, `module-ui`, `module-git-review`. Each rule has a tag. `[SENSOR: <check>]` means that a tool (a sensor) checks it. `[GUIDE]` means that only the text does.
- **Commits.** `commitlint.config.mjs` uses config-conventional. `pre-commit install` also installs the commit-msg hook. CI checks each commit of a PR.
- **Pull requests.** The PR template and `propose-rule.sh` use the same headings. The `pr-ready` skill runs the `diff-reviewer` subagent with no context from the work. A CRITICAL finding stops the PR.
- **One in, one out.** A new line in `AGENTS.md` or a rule file removes, merges, or moves an old one. `rule-budget.sh` says so when a file is over budget.
- **Prune.** After a major model upgrade, run the `prune-rules` skill (manual only). It sorts each rule: model patch (delete), environment fact (keep), house decision (keep). It opens one PR with `propose-rule.sh`.

Why short: in one study, context files did not raise task success and raised inference cost by over 20% ([Gloaguen et al., ETH Zurich SRI Lab, 2026](https://www.sri.inf.ethz.ch/publications/gloaguen2026agentsmd)). HumanLayer keeps its root file under 60 lines and uses progressive disclosure ([Writing a good CLAUDE.md](https://www.humanlayer.com/blog/writing-a-good-claude-md)).

## Stack checks

- Layer and size checks skip with a message when the tool is not installed. Add `dependency-cruiser` (Expo) or `import-linter` (FastAPI) as a dev dependency to turn them on. CI installs the stack dependencies from `scripts/ci-setup.d/`.
- Sources: [dependency-cruiser rules](https://github.com/sverweij/dependency-cruiser/blob/main/doc/rules-reference.md), [import-linter layers](https://import-linter.readthedocs.io/en/stable/contract_types/layers/), ESLint [max-lines](https://eslint.org/docs/latest/rules/max-lines), [max-lines-per-function](https://eslint.org/docs/latest/rules/max-lines-per-function), and [complexity](https://eslint.org/docs/latest/rules/complexity), [Ruff C901](https://docs.astral.sh/ruff/rules/complex-structure/).
