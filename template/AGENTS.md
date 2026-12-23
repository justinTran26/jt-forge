# AGENTS.md

## Project
<one line: what this repo is>. Stack: <stack>.

## Commands (run from the repo root)
- Fast check (after each change): <typecheck and lint command>
- Targeted test: <test command> <path>
- Full gate (must pass before you say "done"): `./scripts/verify`

## Core protocol
1. If the task has two meanings, state your assumptions and ask. Do not guess.
2. For work in more than one file, write a short plan: `step -> verify: <command>`.
3. Change only the files that the task needs. Remove only what your change made unused.
4. Run the full gate after your last edit. Show the real output. Never weaken or skip a test.

## Hard invariants (tools check the marked ones)
- No `any`, unsafe casts, non-null assertions, or type-ignore comments. [lint]
- No empty catch or bare except. [lint] No await or I/O inside a loop. [lint for await]
- Max 70 lines per function, nesting depth 3, complexity 10, 400 lines per file. [size check]
- Layers import only downward. Parse untrusted input at the boundary. [layer check]
- Money is integer minor units or a decimal type. Never a float.
- Conventional Commits: `type(scope): subject`. Put the reason in the body. [commitlint]

## Topic modules (skills; load one only when the task needs it)
module-performance, module-architecture, module-typing, module-readability, module-ui, module-git-review.

## Git rules
- Work only on branches (`<agent>/<short-topic>`, for example `claude/fix-login`). Open pull requests. Never commit or push to main.
- Commit each verified change. Keep refactors and behavior changes in separate commits.
- Commit only as the identity in `.harness/owner.env`. No `--author`. No Co-authored-by or tool bylines. Check: `./scripts/check-author.sh`.
- Before a PR, use the pr-ready skill. Ask the user before you push or open a pull request. Never merge. Never force push. Never use `--no-verify`.
- If a hook blocks a command, report it. Do not try again in another form.
- Delete with `./scripts/trash <path>`, not `rm -r`.

## Boundaries
- Always: run verify. Add or update tests for the code you change.
- Ask first: new dependency, new service, schema change, change to CI, hooks, or this file.
- Never: commit or read secrets, .env files, signing keys, or licensed fonts. Edit generated files or lockfiles by hand.

## Where things live
- <path>: <what is there>

## Changing this file
- Add a rule only after the same mistake happens twice. Prefer a check to a rule.
- One in, one out: when you add a line, remove or move an old line to a module.
