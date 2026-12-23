# Changelog

## 1.0.0 (unreleased)

- Four agents from one core: Claude Code (`claude`), Antigravity (`antigravity`), the Grok Build desktop app (`grok`, named Cursor until 30 November 2026), and Gemini CLI (`gemini`, legacy).
- Antigravity: hooks, rules, skills, and subagents in `.agents/` and `~/.gemini/config/`. You enter the permission rules by hand. The app ignores a hook that fails, so a guard that cannot run prints a deny. `pre-compact-wip` does not run there.
- Without `--agent`, apply.sh installs Claude Code, Antigravity, and Grok Build. Gemini CLI must be named or be in `.harness/lock`. install-global.sh can tell Antigravity and Gemini CLI apart in `~/.gemini`.
- New layout: `core/` (hooks, subagent prompts, user rules, policy), `skills/`, `adapters/<agent>/` (wiring and native settings), `scripts/lib/`. In a repo, shared files live in `.harness/`.
- One hook entry point: `core/hooks/run <agent> <hook>`. The guards make the same decision on each agent. Only the output format differs.
- New policy keys: ASK_FALLBACK (Gemini CLI hooks cannot ask) and BRANCH_PREFIX.
- apply.sh: new `--agent`, `--with-skills`, and `--update`. It merges into existing settings files and writes `.harness/lock`. It moves a 0.5 repo to the new layout.
- Breaking: apply.sh `--force` is now the old name of `--update`. It replaces managed files only. It no longer overwrites your `AGENTS.md` or your settings.
- install-global.sh: new `--agent`. It merges into existing Claude Code, Antigravity, and Gemini CLI settings and keeps a backup. `--uninstall` removes only what it added.
- Claude Code plugin and marketplace: `.claude-plugin/`. New scripts/build.sh writes the generated files. CI runs `build.sh --check`.
- On Claude Code, Antigravity, and Gemini CLI, remember-detect gives the agent the note at once.
- Fix: with machine and repo hooks installed, side hooks no longer run twice.
- Fix: check-author.sh reads owner.env as data. It no longer executes the file.
- Fix: a guard blocks by itself, with a message, when `jq` is missing.
- Guard: guard-shell now splits a command line into separate commands, and each rule reads the words of one command. It also reads `sudo`, `env`, `xargs`, `find -exec`, `sh -c`, `eval`, `$( )`, and here-documents. Quoted text no longer counts as a command.
- Guard: the git checks look at the repo of `git -C <path>`, `cd`, and `pushd`. A commit or push is denied when the guard cannot find the repo.
- Guard: new denials for `git commit -n`, `HUSKY=0`, `SKIP=<x>`, `git push --prune`, `git push <remote> :<branch>`, `git -c core.hooksPath=<x>`, `git -c alias.<x>=<y>`, `git -c user.email=<x> commit`, and a merge through `gh api`.
- Guard: new questions for a `gh api` call that writes data, `find -delete`, `unlink`, and a command that is too long or too deeply nested to check.
- Guard: a command that names a secret file is denied for every program, not only for a list of readers. Commands that do not show the content, such as `ls .env`, are allowed. Letter case does not matter.
- Guard: each `rm` in a command line counts.
- Guard: the branch checks follow `git switch` and `git checkout` in the same line. New denials for `git add` of a secret file, `git config core.hooksPath <x>`, `git config user.email <x>` with a value that is not the owner, and `GIT_CONFIG_*` before git. Each path in `.ssh`, `.aws`, and `.gnupg` is secret, except `*.pub`, `known_hosts`, and `config` in `.ssh`. New questions for `git update-ref` and `git branch -f` on main.
- Fix: a commit message can contain the text `--no-verify`.
- Fix: the hooks also look for `jq` in `/opt/homebrew/bin` and `/usr/local/bin`, because a desktop app can have a short PATH. HARNESS_EXTRA_PATH changes the folders.
- Fix: a guard blocks when its input is not a JSON object.
- Fix: Grok Build starts guard-shell for every shell command. The matcher is gone.
- guard-read also covers `read_many_files` of Gemini CLI, and the folders `.ssh`, `.aws`, and `.gnupg`. The ignore files list every name that guard-read blocks, and keep `.env.sample` and `.env.template`.
- New usage log: the hooks record turns, verify results, follow-ups, guard answers, and token counts on your machine. This uses no model tokens. `usage-report` shows the totals for each agent. Token counts are best effort, and only for Claude Code and Antigravity. `USAGE_LOG=0` turns the log off. See docs/usage.md. New test: test-usage.
- Fix: when a session moves into a git worktree, stop-verify checks the worktree, and the events go into its log.
- Guard: `git config --unset core.hooksPath` and `git config alias.<x> <y>` are denied. `git check-ignore <secret>` and the key file of `ssh -i`, `scp -i`, and `sftp -i` are allowed. A `git switch` directly after `false &&` or `exit &&` does not count.
- New opt-in live test: `tests/live/run.sh` starts the real agent programs in a scratch repo and checks that they call the guards and obey them. Results: docs/verified.md.
- New docs/isolation.md: parallel sessions in git worktrees, and the sandbox of each agent. New test: test-worktree.
- New scripts/bench.sh: the time of one guard call, and the size of the text that loads on every turn. New test: test-bench.
- New docs: architecture, hooks, one page per agent, rule loop, upgrading, specification. New CONTRIBUTING.md and SECURITY.md.
- New tests: test-protocol, test-render, test-adapters. CI also runs the tests on macOS (bash 3.2).
- Breaking: files moved in this repo, in each repo that uses jt-forge, and on your machine. See docs/upgrading.md.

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
