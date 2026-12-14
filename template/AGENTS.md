# AGENTS.md

## Project
<one line: what this repo is>. Stack: <stack>.

## Commands (run from the repo root)
- Verify (must pass before you say "done"): `./scripts/verify`
- Add other exact commands here (install, run one test, start the app).

## Git rules
- Work only on branches (`cursor/<short-topic>`). Open pull requests. Never commit or push to main.
- Commit each verified change. Imperative message under 72 characters.
- Commit only as the identity in `.cursor/owner.env`. No `--author`. No Co-authored-by or tool bylines. Check: `./scripts/check-author.sh`.
- Ask the user before you push or open a pull request. Never merge. Never force push. Never use `--no-verify`.
- If a hook blocks a command, report it. Do not try again in another form.
- Delete with `./scripts/trash <path>`, not `rm -r`.

## Boundaries
- Always: run verify. Add or update tests for the code you change.
- Ask first: new dependency, new service, schema change, change to CI, hooks, or this file.
- Never: commit or read secrets, .env files, signing keys, or licensed fonts. Edit generated files.

## Where things live
- <path>: <what is there>
