---
name: module-git-review
description: Use when you debug, write tests, commit, or open a pull request. Rules for TDD, commits, review, and PR text.
---

Load when: you debug, write tests, commit, or open a pull request.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. Never work on main. [SENSOR: `guard-shell.sh` blocks commits and pushes to main]
2. For a bug: write a test that fails for the right reason first. Then make the smallest fix. [SENSOR: `tdd-guard.sh` when `TDD_GUARD=1`]
3. Find the root cause. Do not stack patches on symptoms. Never weaken, skip, or delete a test to pass CI. [GUIDE]
4. Conventional Commits: `feat(scope): ...`, `fix(scope): ...`, `refactor(scope): ...`. Keep refactors and behavior changes in separate commits. Write the reason in the body. [SENSOR: commitlint (pre-commit commit-msg hook and CI)]
5. Commit as the owner only. [SENSOR: `check-author.sh` (pre-commit and CI)]
6. No secrets in commits. [SENSOR: gitleaks (pre-commit and CI)]
7. Before a PR, run the `pr-ready` skill. It runs the `diff-reviewer` subagent in a fresh context. A CRITICAL finding stops the PR. [GUIDE: the skill]
8. PR text: Why, What changed, Verification proof (commands and real output), Risk and rollback. [GUIDE: `.github/pull_request_template.md`]

Sources: Conventional Commits 1.0.0, https://www.conventionalcommits.org/en/v1.0.0/. commitlint, https://commitlint.js.org/. Subagents: https://code.claude.com/docs/en/sub-agents, https://antigravity.google/docs/subagents, https://geminicli.com/docs/core/subagents/, https://docs.grok.com/build/agents-window/subagents.
