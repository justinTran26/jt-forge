# Changelog

## 0.5.0 (unreleased)

- Lean template AGENTS.md: fast check, targeted test, full gate, core protocol, hard invariants, module list, one in, one out.
- Topic module skills with [SENSOR] and [GUIDE] tags: performance, architecture, typing, readability, ui, git-review.
- Conventional Commits: commitlint.config.mjs, pre-commit commit-msg hook, CI job (template and jt-forge).
- PR contract (Why, What changed, Verification proof, Risk and rollback) in the PR template and rule PRs. propose-rule.sh titles are Conventional Commits.
- Review gate: new read-only diff-reviewer subagent. pr-ready stops on a CRITICAL finding.
- Ratchet: hooks log a key and a detail; a history file marks repeats; compound proposes rules only for repeats. New prune-rules skill. rule-budget hint.
- Lint invariants in the size checks: max-depth 3, 70 lines per function, no-empty, no-await-in-loop, typescript-eslint no-explicit-any, no-non-null-assertion, ban-ts-comment; ruff ANN401, PGH003, E722, S110, PLR0915.
- New tests: test-playbook.

## 0.4.0 (unreleased)

- Self-improving rule loop: remember-detect hook (beforeSubmitPrompt, never blocks), stop hook nudge, remember skill, scripts/propose-rule.sh (rule/* branch, owner commit, push, gh pr create), scripts/rule-pr-template.md.
- The guard asks before propose-rule.sh runs (it pushes). Dry runs need no approval.
- The compound skill can open its proposals with propose-rule.sh.
- New scripts/sync-global.sh (pull main, install again; --dry-run) and scripts/rule-budget.sh (also in harness-check).
- New tests: test-remember.

## 0.3.0 (unreleased)

- New hooks: tdd-guard (preToolUse, opt-in), quality-on-edit (postToolUse, local lint and format per file, time limit).
- Compound step: hooks log what they catch; the stop hook asks once for a rule proposal diff; new compound skill.
- New plan-review skill and read-only plan-reviewer subagent.
- Stricter coding principles rule.
- Stacks: dependency-cruiser layers (Expo), import-linter layers (FastAPI), size and complexity checks (warnings), CI setup step.
- New scripts/file-length.sh. New tests: test-quality, test-stack-tools.

## 0.2.0 (unreleased)

- New hooks: guard-read (secret files), pre-compact-wip (local WIP commit), session-start (git status note). Stop hook asks once for a commit.
- Guard: blocks recursive rm (except rebuildable folders), shell reads of secret files, other package managers (policy in harness.env).
- New: scripts/trash, harness.env, coding-principles rule, skills review-diff, handoff, go-public. Updated verify and pr-ready.
- Stack rules: Expo Router and secure-store; FastAPI response models, status codes, dependencies, CORS, rate limits.
- Fixes: global stop hook did not find the repo. mapfile (bash 4) and sed -i (GNU) removed for macOS. owner.env is read as data, not run as code.
- Added CREDITS.md and tests: hooks, trash, apply, install.

## 0.1.0 (unreleased)

- First version: global hooks, permissions, sandbox, MCP and skills; repo template; stacks (expo-rn, fastapi); install, apply and check scripts; tests; CI.
