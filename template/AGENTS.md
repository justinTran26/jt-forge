# AGENTS.md

## Project
<one line: what this repo is>. Stack: <stack>.

## Commands (run from the repo root)
- Verify (must pass before you say "done"): `./scripts/verify`
- Add repo commands here (install, typecheck, lint, test, run one test). Use exact commands.

## Git rules
- Work only on branches. Open pull requests. Never commit to main. Never push to main.
- Branch name: `cursor/<short-topic>`. Commit message: imperative mood, under 72 characters.
- Commit only with the git identity configured in this repo (see `.cursor/owner.env`). Do not change it. Do not use `--author`. Do not add Co-authored-by lines or tool bylines.
- Ask the user before you push or open a pull request. Never merge. Never force push. Never use `--no-verify`.
- Check your commits: `./scripts/check-author.sh`.

## Boundaries
- Always: run verify. Add or update tests for code you change.
- Ask first: new dependency, new service, schema change, change to CI, hooks, or this file, any big design choice.
- Never: commit secrets, .env files, signing keys, or licensed fonts. Edit generated files.

## Style
- Follow the linter and the formatter. Do not restyle code you do not change.
- Small functions. Clear names. No dead code. No commented-out code.

## Research
- Before a code change, read the official docs. Put the source URL in the PR description.

## Where things live
- <path>: <what is there>
