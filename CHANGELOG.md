# Changelog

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
