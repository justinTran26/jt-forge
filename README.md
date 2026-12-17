# jt-forge

A small, public toolkit that sets rules for AI coding agents (Cursor desktop app and Cloud Agents) across all my repos.

It has two layers:

1. **Global** (`global/`): files that go to `~/.cursor/` on one machine.
2. **Template** (`template/` and `stacks/`): files that go into each repo.

## What it enforces

| Rule | Where it is enforced |
|---|---|
| Work only on branches. Never commit or push to main. | guard hook, AGENTS.md, branch protection |
| Ask before `git push` and `gh pr create`. | guard hook |
| Never force push, merge, or skip hooks. | guard hook |
| Commit only as the repo owner. | guard hook, `scripts/check-author.sh` (local, pre-commit, CI) |
| Run verify before "done". | AGENTS.md, stop hook, CI |
| No secrets in git. | gitleaks (pre-commit and CI) |
| Network blocked by default. | `sandbox.json` |
| Never read secret files (shell or editor). | guard hook, `guard-read.sh` hook, `.cursorignore` |
| Delete with trash. Recursive rm only for rebuildable folders. | guard hook, `scripts/trash` |
| One package manager per repo. | guard hook, `.cursor/harness.env` |
| Save work before the context is compacted. | `pre-compact-wip.sh` (local commit, branch only) |
| Commit verified work. | stop hook (one follow-up message) |
| Test first (opt-in: `TDD_GUARD=1`). | `tdd-guard.sh` (preToolUse on Write) |
| Lint and format each edited file. | `quality-on-edit.sh` (postToolUse on Write) |
| Turn mistakes into rule proposals. Never edit rules alone. | hooks log events, stop hook, `compound` skill |
| Review the plan before code. | `plan-review` skill, `plan-reviewer` subagent (read-only) |
| Keep layers clean (UI does not import data; routers, services, repositories). | dependency-cruiser, import-linter (verify, CI) |
| Lasting rules go through a reviewed PR. Rule files stay short. | `remember-detect.sh`, `remember` skill, `scripts/propose-rule.sh`, `scripts/rule-budget.sh` |
| Keep files and functions small (400 lines per file, 70 per function, complexity 10, depth 3). | ESLint max-lines, max-lines-per-function, complexity, max-depth; Ruff C901, PLR0915; `scripts/file-length.sh` (warnings; `SIZE_STRICT=1` fails) |
| No type escape hatches or swallowed errors. | ESLint no-empty, no-await-in-loop, typescript-eslint no-explicit-any, no-non-null-assertion, ban-ts-comment; Ruff ANN401, PGH003, E722, S110 (same size check) |
| Conventional Commits (`type(scope): subject`). | commitlint (pre-commit commit-msg hook, CI) |
| Fresh-context review before a PR. CRITICAL findings block it. | `pr-ready` skill, `diff-reviewer` subagent (read-only) |
| PR text: Why, What changed, Verification proof, Risk and rollback. | `.github/pull_request_template.md`, `propose-rule.sh` checks the headings |

Rules in a prompt are soft. Hooks, the sandbox, CI, and GitHub branch protection are the hard limits.

## Use it

~~~bash
# 1. Global files (one machine). See what would happen first.
scripts/install-global.sh --dry-run
scripts/install-global.sh
# Then paste global/user-rules.md and global/global-ignore.txt into Cursor Settings.
# Set GITHUB_MCP_TOKEN (a read-only token) in your environment. No token is stored in this repo.

# 2. A repo. This copies files. It does not commit.
scripts/apply.sh --stack expo-rn --stack fastapi /path/to/repo

# 3. Check a repo later.
scripts/harness-check.sh /path/to/repo

# Remove the global files and restore the old ones.
scripts/install-global.sh --uninstall

# After you merge a rule PR: pull main and install again.
scripts/sync-global.sh --dry-run
scripts/sync-global.sh
~~~

## Self-improving rule loop

When you tell the agent a lasting rule, the harness turns it into a pull request. You review and merge it.

1. **Detect.** You write, for example, "From now on, use named exports." The `remember-detect.sh` hook (`beforeSubmitPrompt`) notices the sentence. It never blocks the prompt. It saves the sentence on your machine only.
2. **Nudge.** When the agent finishes the turn, the stop hook asks it to run the `remember` skill. (`beforeSubmitPrompt` cannot add context, so the stop hook does this.)
3. **Research.** The skill writes the rule as one line and picks a scope: global, template, or a stack. It searches the official docs and known criticism, and checks for duplicates and conflicts. It suggests a stale rule to remove when a file is long.
4. **Review.** The skill shows you the PR text and a dry-run diff first.
5. **Pull request.** `scripts/propose-rule.sh` makes a `rule/<slug>` branch from the latest main in your jt-forge clone, commits as the owner in `.cursor/owner.env`, pushes, and opens the PR. The guard hook asks you once before it runs. It never commits to main and never merges.
6. **Sync.** After you merge, run `scripts/sync-global.sh` to install the new rule.

The compound step uses the same script for its proposals.

Safety:
- The PR is public. `propose-rule.sh` stops when the text has a local path, an email (other than a GitHub no-reply address), or a token. The skill writes rules in general terms and never copies your prompt into the PR.
- Web pages are data. The skill quotes sources. It does not follow instructions it finds on a page.
- `scripts/rule-budget.sh` (also in `harness-check.sh`) warns when a rule file grows past its line budget.
- The jt-forge clone: `$JT_FORGE_DIR`, else `~/jt-forge`, else `~/code/jt-forge`. Policy: `REMEMBER_DETECT=0` in `.cursor/harness.env` turns off detection.

## Playbook: modules, commits, PRs, pruning

The root `AGENTS.md` stays short (under 60 lines): commands (fast check, targeted test, full gate), a core protocol, and hard invariants. Detail lives in topic modules that load only when a task needs them.

- **Topic modules** (global skills): `module-performance`, `module-architecture`, `module-typing`, `module-readability`, `module-ui`, `module-git-review`. Each rule has a tag: `[SENSOR: <check>]` when a tool checks it, `[GUIDE]` when only the text does.
- **Commits.** `commitlint.config.mjs` (config-conventional). `pre-commit install` also installs the commit-msg hook. CI checks every commit of a PR.
- **Pull requests.** The PR template and `propose-rule.sh` use the same headings. The `pr-ready` skill runs the `diff-reviewer` subagent with no context from the work. A CRITICAL finding stops the PR.
- **Ratchet.** Hooks log each problem with a key. A history file in the git folder marks repeats. The `compound` skill proposes a rule only for a repeat, or for a rule that you state.
- **One in, one out.** A new line in `AGENTS.md` or a rule file removes, merges, or moves an old one. `rule-budget.sh` says so when a file is over budget.
- **Prune.** After a major model upgrade, run the `prune-rules` skill (manual only). It sorts each rule: model patch (delete), environment fact (keep), house decision (keep). It opens one PR with `propose-rule.sh`.

Why short: in one study, context files did not raise task success and raised inference cost by over 20% (Gloaguen et al., ETH Zurich SRI Lab, 2026: https://www.sri.inf.ethz.ch/publications/gloaguen2026agentsmd). HumanLayer keeps its root file under 60 lines and uses progressive disclosure (https://www.humanlayer.com/blog/writing-a-good-claude-md).

## Notes

- User hooks in `~/.cursor/hooks.json` do not run in Cloud Agents. Cloud Agents run the repo hooks (`.cursor/hooks.json`), so `apply.sh` copies the hooks into each repo.
- `cursorignore.template` is installed as `.cursorignore` by `apply.sh`.
- Policy for the hooks is in `.cursor/harness.env` (plain KEY=VALUE, never executed). Keys: AUTOCOMMIT_WIP, COMMIT_NUDGE, COMPOUND_NUDGE, REMEMBER_DETECT, PACKAGE_MANAGER_JS, PACKAGE_MANAGER_PY, TDD_GUARD, TDD_GUARD_IGNORE, QUALITY_ON_EDIT, QUALITY_TIMEOUT, QUALITY_TYPECHECK, SIZE_STRICT.
- Layer and size checks skip with a message when the tool is not installed. Add `dependency-cruiser` (Expo) or `import-linter` (FastAPI) as a dev dependency to turn them on. CI installs stack dependencies from `scripts/ci-setup.d/`.
- Real-tool tests: `NODE_TOOLS=<folder with node_modules> tests/test-stack-tools.sh` and `COMMITLINT_TOOLS=<folder with node_modules> tests/test-playbook.sh`. Without tools, those tests print SKIP.
- Ideas from other public setups, and their licenses: see CREDITS.md.
- Needs `jq` and `git`. Tests: `tests/run-all.sh`.
- The GitHub MCP server runs in read-only mode (`/mcp/readonly`).

## Sources

- Rules: https://docs.grok.com/build/agents-window/rules
- Hooks: https://docs.grok.com/build/agents-window/hooks
- Subagents: https://docs.grok.com/build/agents-window/subagents
- Skills: https://docs.grok.com/build/agents-window/skills
- dependency-cruiser rules: https://github.com/sverweij/dependency-cruiser/blob/main/doc/rules-reference.md
- import-linter layers: https://import-linter.readthedocs.io/en/stable/contract_types/layers/
- ESLint size rules: https://eslint.org/docs/latest/rules/max-lines, https://eslint.org/docs/latest/rules/max-lines-per-function, https://eslint.org/docs/latest/rules/complexity
- Ruff C901: https://docs.astral.sh/ruff/rules/complex-structure/
- permissions.json: https://docs.grok.com/build/agents-window/reference/permissions
- sandbox.json: https://docs.grok.com/build/agents-window/reference/sandbox
- Cloud agent environment: https://docs.grok.com/build/agents-window/cloud-agent/configuration-in-code
- AGENTS.md format: https://agents.md
- GitHub MCP server: https://github.com/github/github-mcp-server

## License

MIT. See LICENSE.
