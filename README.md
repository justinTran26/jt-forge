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
| Keep files and functions small. | ESLint max-lines, max-lines-per-function, complexity; Ruff C901; `scripts/file-length.sh` (warnings; `SIZE_STRICT=1` fails) |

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
~~~

## Notes

- User hooks in `~/.cursor/hooks.json` do not run in Cloud Agents. Cloud Agents run the repo hooks (`.cursor/hooks.json`), so `apply.sh` copies the hooks into each repo.
- `cursorignore.template` is installed as `.cursorignore` by `apply.sh`.
- Policy for the hooks is in `.cursor/harness.env` (plain KEY=VALUE, never executed). Keys: AUTOCOMMIT_WIP, COMMIT_NUDGE, COMPOUND_NUDGE, PACKAGE_MANAGER_JS, PACKAGE_MANAGER_PY, TDD_GUARD, TDD_GUARD_IGNORE, QUALITY_ON_EDIT, QUALITY_TIMEOUT, QUALITY_TYPECHECK, SIZE_STRICT.
- Layer and size checks skip with a message when the tool is not installed. Add `dependency-cruiser` (Expo) or `import-linter` (FastAPI) as a dev dependency to turn them on. CI installs stack dependencies from `scripts/ci-setup.d/`.
- Real-tool tests: `NODE_TOOLS=<folder with node_modules> tests/test-stack-tools.sh`. Without tools, those tests print SKIP.
- Ideas from other public setups, and their licenses: see CREDITS.md.
- Needs `jq` and `git`. Tests: `tests/run-all.sh`.
- The GitHub MCP server runs in read-only mode (`/mcp/readonly`).

## Sources

- Rules: https://docs.grok.com/build/agents-window/rules
- Hooks: https://docs.grok.com/build/agents-window/hooks
- Subagents: https://docs.grok.com/build/agents-window/subagents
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
