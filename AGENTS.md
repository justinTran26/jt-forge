# AGENTS.md (jt-forge)

## Project
jt-forge is a public toolkit for agent rules, hooks, and guardrails. Bash scripts and JSON/Markdown config. No secrets, ever.

## Commands
- Test: `./tests/run-all.sh` (needs bash, git, jq)
- Live test (uses model quota; ask the user first): `tests/live/run.sh --agent <id>`
- Lint: `shellcheck scripts/*.sh scripts/lib/*.sh core/hooks/run core/hooks/*.sh core/hooks/lib/*.sh core/bin/trash core/bin/usage-report template/scripts/* tests/*.sh tests/live/*.sh tests/live/agents/*.sh`
- Build check: `scripts/build.sh --check`
- JSON check: `find . -name '*.json' -not -path './.git/*' -print0 | xargs -0 -n1 jq empty`
- Secret scan: `gitleaks git .`

## Git rules
- Work only on branches. Open pull requests. Never commit to main. Never push to main.
- Commit only as the repo owner (see `.harness/owner.env`). No tool bylines. No Co-authored-by lines for tools.
- Commit messages are Conventional Commits (`type(scope): subject`). CI checks them with commitlint.
- Ask the user before you push or open a pull request. Never merge.

## Boundaries
- Never add a token, key, personal detail, or licensed asset. This repo is public.
- Ask first: change to a hook rule, a permission, or the sandbox allow list.
