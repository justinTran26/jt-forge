# Hooks

A hook is a script that the agent program runs at a fixed moment. jt-forge has eight hooks. Two are guards: they protect you, and they block when they cannot run or cannot read their input. Six are side hooks: they check, remind, or save work, and they do nothing when they cannot run. [Architecture](architecture.md) explains why.

| Hook | Kind | Claude Code | Antigravity | Gemini CLI (legacy) | Grok Build | Time limit |
|---|---|---|---|---|---|---|
| [guard-shell](#guard-shell) | guard | `PreToolUse` | `PreToolUse` | `BeforeTool` | `beforeShellExecution` | 10 s |
| [guard-read](#guard-read) | guard | `PreToolUse` | `PreToolUse` | `BeforeTool` | `beforeReadFile` | 10 s |
| [tdd-guard](#tdd-guard) | side | `PreToolUse` | `PreToolUse` | `BeforeTool` | `preToolUse` | 10 s |
| [quality-on-edit](#quality-on-edit) | side | `PostToolUse` | `PostToolUse` | `AfterTool` | `postToolUse` | 60 s |
| [remember-detect](#remember-detect) | side | `UserPromptSubmit` | `PreInvocation` | `BeforeAgent` | `beforeSubmitPrompt` | 5 s |
| [stop-verify](#stop-verify) | side | `Stop` | `Stop` | `AfterAgent` | `stop` | 600 s |
| [pre-compact-wip](#pre-compact-wip) | side | `PreCompact` | none | `PreCompress` | `preCompact` | 120 s |
| [session-start](#session-start) | side | `SessionStart` | `SessionStart` | `SessionStart` | `sessionStart` | 10 s |

Event names come from the documentation of [Claude Code](https://code.claude.com/docs/en/hooks), [Antigravity](https://antigravity.google/docs/hooks), [Gemini CLI](https://geminicli.com/docs/hooks/reference/), and [Grok Build](https://docs.grok.com/build/agents-window/hooks). The policy keys below are in `.harness/harness.env` of each repo. The [full table](#policy-keys) is at the end.

## guard-shell

**What it does.** It reads each shell command and answers allow, ask, or deny.

| Decision | Commands |
|---|---|
| deny | `--no-verify`, and the other ways to skip the git hooks: `git commit -n`, `HUSKY=0`, and `SKIP=<x>`. A commit message can contain the text. |
| deny | `git -c core.hooksPath=<x>` and `git -c alias.<x>=<y>`. As their own commands: `git config core.hooksPath <x>`, `git config --unset core.hooksPath`, and `git config alias.<x> <y>`. |
| deny | a git command with a `GIT_CONFIG_*` variable, for example `GIT_CONFIG_COUNT=1 git status` |
| deny | force push, delete of a remote branch, `gh pr merge`, a merge through `gh api`, `gh repo delete` |
| deny | commit or push on `main` or `master`, or a push to them. After `git -C <folder>` or `cd <folder>`, the guard checks the repo in that folder. |
| deny | a commit or push when the guard cannot find the repo: `--git-dir`, `--work-tree`, `GIT_DIR=`, or a folder that does not exist or contains a variable |
| deny | a commit with a custom author, also with `git -c user.email=<x>`, or with a git identity that is not the owner in `.harness/owner.env`. Also `git config user.email <x>` or `user.name <x>` with a value that is not the owner. |
| deny | a command that names a secret file, for example `cat .env` or `python3 x.py key.pem`. Commands that do not show the content are allowed, for example `ls .env`. |
| deny | `git add` of a secret file, for example `git add .env`. `git rm --cached .env` is allowed. |
| deny | the wrong package manager, when the repo sets one |
| deny | `rm -r`, except for folders that a command rebuilds (`node_modules`, `dist`, `build`, `.expo`, `.next`, `.turbo`, `coverage`, `__pycache__`, `.pytest_cache`, `.cache`). The guard checks each `rm` in the line. |
| ask | `git push`, `gh pr create`, `scripts/propose-rule.sh` (it pushes) |
| ask | a `gh api` call that writes data |
| ask | `git update-ref` and `git branch -f` on `main` or `master` |
| ask | a command with more than three levels of nested commands, or with more than 20,000 characters |
| ask | `rm` or `unlink` of a file, `find -delete`, `git reset --hard`, `git clean`, `printenv` or `env` |
| allow | all other commands |

**When it runs.** Before a shell command: `Bash` on Claude Code, `run_command` and `manage_task` on Antigravity, `run_shell_command` on Gemini CLI, `beforeShellExecution` on Grok Build.

**Policy keys.** `PACKAGE_MANAGER_JS`, `PACKAGE_MANAGER_PY`, `ASK_FALLBACK` (Gemini CLI), `BRANCH_PREFIX` (the branch name in the hint).

**What you see.** On "ask", you get a prompt on Claude Code, Antigravity, and Grok Build. On Gemini CLI, the agent gets a deny and the instruction to give you the exact command. You can run it with the `!` prefix. On "deny", the agent gets the reason and the safe alternative. The hook also logs the event for the [rule loop](rule-loop.md), and the name of the rule in the [usage log](usage.md).

**Limits.**
- It reads the text of the command, not its effect. It does not see a script file that the agent writes and then runs.
- It does not see a variable as the program name (`g=git; $g push`), a git alias in the git config, or a command that `ssh` sends to a different computer.
- It does not see text that a program makes for a shell, for example `curl <x> | sh`.
- It follows `git switch` and `git checkout` in the same line, but it cannot know if the switch fails.
- It can deny a harmless command that names a secret file, for example `find . -name .env | head`.
- The [specification](SPEC.md#12-known-limits) has the full list.
- "Allow" is not an approval on Claude Code. The normal permission flow still decides.

## guard-read

**What it does.** It denies a read of a secret file by name: `.env` and `.env.*`, `*.pem`, `*.key`, `id_rsa`, `id_ed25519`, `*.p8`, `*.p12`, `*.jks`, `*.keystore`, `*.mobileprovision`, `credentials.json`, and `secrets.json`. Each path in `.ssh`, `.aws`, and `.gnupg` is also secret. In `.ssh`, these are allowed: `*.pub`, `known_hosts`, and `config`. Upper case and lower case are the same. It allows `.env.example`, `.env.sample`, and `.env.template`.

**When it runs.** Before the file-read tool: `Read` on Claude Code, `read_file` on Antigravity, `read_file` and `read_many_files` on Gemini CLI, `beforeReadFile` on Grok Build.

**Policy keys.** None.

**What you see.** A message that the agent tried to read a secret file, with the file name.

**Limits.** It knows names, not content. A key in `notes.txt` is not blocked. For `read_many_files`, it denies a pattern that asks for secret names, such as `.env*` or `*.pem`. It allows a broad pattern, such as `**/*` or `*.json`. Only `.geminiignore` covers a broad pattern. `guard-shell` covers shell commands. A script file can still open a secret file.

## tdd-guard

**What it does.** It blocks a change to a source file (JavaScript, TypeScript, Python) until a test file has uncommitted changes. So the agent writes the test first. It is **off by default**.

**When it runs.** Before a file edit: `Edit|Write|MultiEdit|NotebookEdit` on Claude Code, `write_file|edit_file` on Antigravity, `write_file|replace` on Gemini CLI, `Write` on Grok Build.

**Policy keys.** `TDD_GUARD=1` turns it on. `TDD_GUARD_IGNORE` is a regular expression for paths that need no test.

**What you see.** The agent gets a deny with the list of test file patterns. It writes a test, and then the edit is allowed.

**Limits.** It checks that a test file changed. It does not check that the test is good, or that it fails first. It skips type files, config files, migrations, `scripts/`, and the agent config folders.

## quality-on-edit

**What it does.** It runs the linter and the formatter check on the file that the agent changed. JavaScript and TypeScript: ESLint and Prettier from the `node_modules` of the repo. Python: Ruff. It can also run a type check.

**When it runs.** After a file edit, for the same tools as `tdd-guard`.

**Policy keys.** `QUALITY_ON_EDIT`, `QUALITY_TIMEOUT`, `QUALITY_TYPECHECK`.

**What you see.** Nothing when the file is clean. Else the agent gets the errors and fixes them before it continues.

**Limits.** It never installs a tool. It skips a tool that is missing. It reports and does not block. `scripts/verify` and CI are the hard check.

## remember-detect

**What it does.** It notices a lasting rule in your prompt, such as "From now on, use named exports." It then asks the agent to run the `remember` skill. See the [rule loop](rule-loop.md).

**When it runs.** When you send a prompt. On Antigravity the event runs before each model call, so the hook saves a checksum and reads each prompt once.

**Policy keys.** `REMEMBER_DETECT=0` turns it off.

**What you see.** Your prompt is never blocked. On Claude Code, Antigravity, and Gemini CLI, the agent gets the note together with your prompt. On Grok Build this event cannot add context, so the hook saves the sentence on your machine and `stop-verify` sends the note at the end of the turn.

**Limits.** It uses fixed English phrases ("from now on", "always", "never", "remember to", "stop using"). It ignores questions and code. It can miss a rule or notice a sentence that is not one. The skill asks you before it does anything.

## stop-verify

**What it does.** When the agent finishes, it does the first of these steps that applies:

1. The repo has uncommitted changes, and `scripts/verify` fails: send the last lines of the output back, so the agent fixes the errors.
2. Verify passes, and changes are not committed: ask the agent once to commit on its branch. It never asks for a push.
3. Grok Build only: a lasting rule was saved. Ask for the `remember` skill.
4. The hooks caught problems in this session: ask once for the `compound` skill, which proposes rule changes.

It also writes the turn, the verify result, and the token count into the [usage log](usage.md).

**When it runs.** At the end of a turn. After three follow-ups in a row it stops, on every agent.

**Policy keys.** `COMMIT_NUDGE`, `COMPOUND_NUDGE`. `SIZE_STRICT` changes what verify reports.

**What you see.** The agent continues to work after it said that it was done. The follow-up message says why.

**Limits.** It runs verify only in a git repo with changes and an executable `scripts/verify`. After three follow-ups the agent can stop with a failed check. CI is the hard limit. A slow `scripts/verify` makes each turn slow.

## pre-compact-wip

**What it does.** A long session fills the memory (context) of the model. The agent program then compacts it: it replaces the history with a summary. Before that, this hook saves your work as a local commit with the message `wip: auto-save before context compaction`.

**When it runs.** Before a compaction. Antigravity has no event for this, so the hook does not run there.

**Policy keys.** `AUTOCOMMIT_WIP=0` turns it off.

**What you see.** A short message with the branch name.

**Limits.** It commits only when all of these are true: the repo has an `owner.env`, the git identity is the owner, the branch is not `main` or `master`, and there are changes. It runs the normal git hooks. If one fails, there is no commit. It never pushes. You can squash the commit later.

## session-start

**What it does.** It gives the agent a short note: the branch, the number of uncommitted files, a warning when you are on main or the git identity is wrong, and the handoff file `.harness/handoff.local.md` when it exists.

**When it runs.** At the start of a session.

**Policy keys.** `BRANCH_PREFIX` (the branch name in the hint).

**What you see.** Usually nothing. The note goes to the agent.

**Limits.** It does not run in Grok Build Cloud Agents. On Gemini CLI it does not run after a compaction.

## Policy keys

The policy is in `.harness/harness.env`. The repo owns this file: edit it. Use plain `KEY=VALUE` lines. The hooks read the file as data and never execute it. Version 0.5 repos with `.cursor/harness.env` still work.

| Key | Default | Used by | Meaning |
|---|---|---|---|
| `AUTOCOMMIT_WIP` | `1` | pre-compact-wip | `0` turns off the local commit before a compaction. |
| `COMMIT_NUDGE` | `1` | stop-verify | `0` turns off the request to commit verified work. |
| `REMEMBER_DETECT` | `1` | remember-detect | `0` turns off the detection of lasting rules. |
| `COMPOUND_NUDGE` | `1` | stop-verify | `0` turns off the request for rule proposals. |
| `PACKAGE_MANAGER_JS` | empty | guard-shell | `npm`, `pnpm`, `yarn`, or `bun`. The guard denies the others. Empty means no policy. |
| `PACKAGE_MANAGER_PY` | empty | guard-shell | `uv`, `pip`, or `poetry`. The guard denies the others. Empty means no policy. |
| `TDD_GUARD` | `0` | tdd-guard | `1` turns on the test-first guard. |
| `TDD_GUARD_IGNORE` | empty | tdd-guard | A regular expression for paths that need no test. |
| `QUALITY_ON_EDIT` | `1` | quality-on-edit | `0` turns off the check after each edit. |
| `QUALITY_TIMEOUT` | `15` | quality-on-edit | Seconds for each tool. |
| `QUALITY_TYPECHECK` | `0` | quality-on-edit | `1` adds a type check. It is slow. |
| `SIZE_STRICT` | `0` | `scripts/verify` | `1` makes the size and invariant checks fail. `0` only warns. |
| `USAGE_LOG` | `1` | stop-verify, session-start, pre-compact-wip, the guards | `0` turns off the [usage log](usage.md). |
| `ASK_FALLBACK` | `deny` | guard-shell | Gemini CLI only. `deny` turns an "ask" into a deny. `native` leaves the decision to the CLI and its policy file. |
| `BRANCH_PREFIX` | empty | guard-shell, session-start | The prefix in branch hints: `git switch -c <prefix>/<topic>`. Empty means the agent id. |

Set a stack with `apply.sh --stack`, and the stack sets its package manager: `expo-rn` sets `npm`, and `fastapi` sets `uv`.

`ASK_FALLBACK=native` needs the machine layer. Without `~/.gemini/policies/jt-forge.toml`, only the confirmation of the CLI itself is left.

## Find jq

The hooks need `jq`. A desktop app can start a hook with a shorter `PATH` than your terminal. So the hooks also look in `/opt/homebrew/bin` and `/usr/local/bin`, after the folders in `PATH`. To use other folders, set the environment variable `HARNESS_EXTRA_PATH`, for example `/opt/tools/bin:/usr/local/bin`. The app must see this variable. An empty value turns the search off. This is not a key of `harness.env`.

If a guard cannot find `jq`, it blocks each command and says so.

## State on your machine

The hooks keep small files in the git folder of the repo. Git never commits them: `jt-forge-events` (problems of this session), `jt-forge-history` (to find repeats), `jt-forge-remember` (saved rules, Grok Build), `jt-forge-prompts` (checksums of prompts, Antigravity), and `jt-forge-usage.tsv` (the [usage log](usage.md), one file for all worktrees). You can delete them at any time.
