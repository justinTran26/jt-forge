# jt-forge 1.0 specification

Status: normative for version 1.0. If the code and this file disagree, one of them has a bug.

## 1. Purpose

jt-forge is one harness for many AI coding agents. A harness is the set of rules, hooks, checks, and
skills around a model. The model writes code. The harness decides what the model may do, checks what
it did, and turns repeated mistakes into rules.

Version 0.5 supported one agent. Version 1.0 supports four:

| Id | Product | Config folder |
|---|---|---|
| `claude` | Claude Code (CLI, desktop, web) | `.claude/` |
| `antigravity` | Google Antigravity 2.x | `.agents/` in a repo, `~/.gemini/config/` on a machine |
| `gemini` | Gemini CLI (legacy: Google replaced it with Antigravity in June 2026) | `.gemini/` |
| `grok` | Grok Build desktop app (named Cursor until 30 November 2026) and its Cloud Agents | `.cursor/` |

## 2. Design rules

1. **One core, thin adapters.** Hook logic, skills, rules, and subagent prompts exist once, in an
   agent-neutral form. An adapter only translates: event names, input fields, output shape, file paths.
2. **Same decision on every agent.** A command that the guard denies for one agent is denied for all.
   Conformance tests run one case table against every adapter.
3. **Hard limits are code.** Prompt rules are soft. Hooks, native permission rules, the sandbox, and CI
   are the hard limits. Each rule in the README names its hard limit.
4. **Guards fail closed.** If a guard cannot run (no `jq`, bad state), it blocks. Other hooks fail open.
5. **Never destroy user config.** Installers merge into existing settings, keep a backup, and undo only
   what they added.
6. **`AGENTS.md` is the one instruction file.** Agent-specific files only point to it.
7. **Mirror, do not extend.** An adapter copies the policy of the core (allow lists, network list,
   secret-file list). A new policy entry is a separate, reviewed change.
8. **Portable shell.** Bash 3.2 (macOS) and bash 5 (Linux). No `mapfile`, no `sed -i`, no GNU-only
   flags. Needs only `bash`, `git`, `jq`.

## 3. Repository layout

```
core/                       agent-neutral source of truth
  hooks/run                 the one entry point: run <agent> <hook>
  hooks/<hook>.sh           eight hooks (section 5.2)
  hooks/lib/common.sh       shared helpers (policy, git, events, timeouts)
  hooks/lib/protocol.sh     hook_begin and the emit_* functions
  hooks/lib/shell-text.sh   shell parser for guard-shell: text to separate commands
  hooks/lib/secret-names.sh the secret file names, for both guards
  hooks/lib/usage.sh        the usage log (section 5.9)
  hooks/lib/agent-<id>.sh   one file per agent: parse input, print output
  agents/<name>.md          subagent prompts: frontmatter has name and description only
  rules/user-rules.md       user-level rules (all repos)
  policy/harness.env        default policy keys
  bin/trash                 safe delete
  bin/usage-report          report of the usage log
skills/<name>/SKILL.md      Agent Skills. Shared by every agent. Root folder on purpose (section 9).
adapters/<id>/              what differs per agent (section 6)
template/                   agent-neutral files for each repo (AGENTS.md, rules/, scripts/, .github/)
stacks/<stack>/             stack overlays: rules/, verify.d/, ci-setup.d/, files/, harness.set
scripts/                    install-global.sh, apply.sh, harness-check.sh, sync-global.sh,
                            propose-rule.sh, rule-budget.sh, build.sh, bench.sh, lib/{stage,render,merge}.sh
tests/                      bash tests. No test framework. live/ starts the real agent programs (opt-in).
docs/                       this file, architecture, hooks, one page per agent, isolation, usage, live results,
                            rule loop, upgrading
.claude-plugin/             Claude Code plugin and marketplace manifests
```

## 4. Installed layouts

### 4.1 Repo layer (written by `scripts/apply.sh`)

Shared by all agents:

```
AGENTS.md                         owned
.harness/hooks/**                 managed   (copy of core/hooks)
.harness/harness.env              owned     (policy)
.harness/owner.env                owned     (commit identity)
.harness/lock                     written on each apply (VERSION, AGENTS, STACKS, SKILLS)
scripts/verify, check-author.sh, file-length.sh, trash, usage-report    managed
scripts/verify.d/*, scripts/ci-setup.d/*, stack files     owned
.github/**, SECURITY.md, .gitleaks.toml, .pre-commit-config.yaml, commitlint.config.mjs   owned
```

Per agent:

| Agent | Files |
|---|---|
| `claude` | `CLAUDE.md` (owned, content `@AGENTS.md`), `.claude/settings.json` (json), `.claude/rules/*.md`, `.claude/agents/*.md` (managed) |
| `antigravity` | `.agents/hooks.json` (json), `.agents/rules/*.md`, `.agents/agents/*.md` (managed). It reads `AGENTS.md` itself. |
| `gemini` | `GEMINI.md` (managed, generated), `.gemini/settings.json` (json), `.gemini/rules/*.md`, `.gemini/agents/*.md` (managed), `.geminiignore` (owned) |
| `grok` | `.cursor/hooks.json` (managed), `.cursor/permissions.json`, `.cursor/sandbox.json`, `.cursor/environment.json`, `.cursorignore` (owned), `.cursor/rules/*.mdc`, `.cursor/agents/*.md` (managed) |

Rule files that come from `template/rules/` are managed. Rule files from a stack are owned.
With `--with-skills`, `skills/**` is also copied to `.claude/skills/`, `.agents/skills/`, `.gemini/skills/`, `.cursor/skills/` (managed).

File classes:

| Class | Missing | Differs |
|---|---|---|
| managed | add | overwrite with `--update`. Else SKIP and show the diff. A `GEMINI.md` without the jt-forge mark is the user's file: always SKIP. |
| owned | add | never overwrite. SKIP and show the diff. |
| json | add | merge (section 7.3). A file that is not plain JSON stays unchanged: print what to add, exit 1. |

### 4.2 Machine layer (written by `scripts/install-global.sh`)

`HARNESS_HOME` is `~/.harness` unless the variable is set.

```
~/.harness/hooks/**          copy of core/hooks
~/.harness/bin/trash, usage-report
~/.harness/state/usage.tsv   usage log of the sessions outside a repo (section 5.9). --uninstall removes it.
~/.harness/state/manifest    what was installed (for --uninstall)
~/.harness/state/settings/    <kind>.ours.json (what was merged), <kind>.before.json (the user's file)
~/.harness/state/backup/<timestamp>/...
```

| Agent | Files |
|---|---|
| `claude` | `~/.claude/settings.json` (json merge), `~/.claude/rules/jt-forge.md` (user rules), `~/.claude/skills/**`, `~/.claude/agents/*.md` |
| `antigravity` | `~/.gemini/config/hooks.json` (json merge), `~/.gemini/config/rules/jt-forge.md` (user rules), `~/.gemini/config/skills/**`, `~/.gemini/config/agents/*.md`. The permission rules are entered by hand (`adapters/antigravity/permissions.md`). `~/.gemini/config/config.json` is not documented and is never written. |
| `gemini` | `~/.gemini/settings.json` (json merge), `~/.gemini/jt-forge-rules.md` plus a marked block in `~/.gemini/GEMINI.md` that imports it, `~/.gemini/policies/jt-forge.toml`, `~/.gemini/skills/**`, `~/.gemini/agents/*.md` |
| `grok` | `~/.cursor/hooks.json` (replaced, with backup), `~/.cursor/permissions.json`, `~/.cursor/sandbox.json` (replaced, with backup), `~/.cursor/mcp.json` (never replaced), `~/.cursor/skills/**`, `~/.cursor/agents/*.md`. User rules and the global ignore list are pasted by hand: Grok Build has no file for them. |

Hook commands in machine-level config use the absolute path of `HARNESS_HOME`, resolved at install time.

## 5. Hook contract

### 5.1 Entry point

Every agent config calls the same command:

```
<hooks-dir>/run <agent> <hook>
```

`run` checks both arguments against fixed lists, exports `HARNESS_AGENT`, and `exec`s `<hook>.sh`.
An unknown agent or hook blocks for `guard-*` hooks (section 5.4) and exits 0 for the others.

For the guards of `antigravity`, `run` does not `exec`. It reads the answer. If the guard exits with a code
other than 0, or prints no JSON object, `run` prints a deny and exits 0.

`run` adds the folders of `HARNESS_EXTRA_PATH` to the end of `PATH`. The default is
`/opt/homebrew/bin:/usr/local/bin`. It adds only absolute folders that exist and are not in `PATH`. Reason: a
desktop app can start a hook with a short `PATH`. Then `jq` is not found, and a guard blocks each command.
An empty value turns this off.

A hook started without `run` detects the agent: `HARNESS_AGENT`, else `GEMINI_PROJECT_DIR` set means
`gemini`, else `CLAUDE_PROJECT_DIR` set and `CURSOR_VERSION` unset means `claude`, else `grok`.
Antigravity documents no variable, so it is never detected. Its wiring always uses `run`.

### 5.2 Hooks and events

| Hook | Kind | Purpose | `claude` | `antigravity` | `gemini` | `grok` |
|---|---|---|---|---|---|---|
| `guard-shell` | guard | allow, ask, or deny a shell command | `PreToolUse` / `Bash` | `PreToolUse` / `run_command\|manage_task` | `BeforeTool` / `run_shell_command` | `beforeShellExecution` |
| `guard-read` | guard | deny reads of secret files | `PreToolUse` / `Read` | `PreToolUse` / `read_file` | `BeforeTool` / `read_file\|read_many_files` | `beforeReadFile` |
| `tdd-guard` | side | test first (opt-in) | `PreToolUse` / `Edit\|Write\|MultiEdit\|NotebookEdit` | `PreToolUse` / `write_file\|edit_file` | `BeforeTool` / `write_file\|replace` | `preToolUse` / `Write` |
| `quality-on-edit` | side | lint the edited file | `PostToolUse` / same matcher | `PostToolUse` / `write_file\|edit_file` | `AfterTool` / `write_file\|replace` | `postToolUse` / `Write` |
| `remember-detect` | side | notice a lasting rule in the prompt | `UserPromptSubmit` | `PreInvocation` | `BeforeAgent` | `beforeSubmitPrompt` |
| `stop-verify` | side | verify, commit nudge, rule nudges | `Stop` | `Stop` | `AfterAgent` | `stop` |
| `pre-compact-wip` | side | local WIP commit before compaction | `PreCompact` | none: no such event | `PreCompress` | `preCompact` |
| `session-start` | side | short git note | `SessionStart` | `SessionStart` | `SessionStart` | `sessionStart` |

Timeouts (seconds; the gemini adapter writes milliseconds): remember-detect 5, guards 10, tdd-guard 10,
quality-on-edit 60, stop-verify 600, pre-compact-wip 120, session-start 10.

### 5.3 `hook_begin <guard|side>`

Each hook sources `lib/common.sh` (which sources `lib/protocol.sh`) and calls `hook_begin` first. It:

1. Loads `lib/agent-$HARNESS_AGENT.sh` when `HARNESS_AGENT` is set, so that `fail_closed` knows the agent.
   Then it checks for `jq`. Missing: a guard calls `fail_closed`; a side hook exits 0 with no output.
2. Reads stdin into `hook_input`. For a guard, the input must be one JSON object. If not, the guard calls
   `fail_closed`. Without `HARNESS_AGENT`, it finds and loads the agent now. Then it calls `agent_parse`.
3. For a side hook, applies the de-duplication rules of section 5.6.
4. Updates the stop counter (below). This step is after step 3, so that a machine copy and a repo copy
   do not count the same stop twice.

`agent_parse` sets these variables (empty when the event has no such field):

| Variable | Meaning | `claude` | `antigravity` | `gemini` | `grok` |
|---|---|---|---|---|---|
| `HOOK_EVENT` | native event name | `.hook_event_name` | `.hookEventName` | `.hook_event_name` | `.hook_event_name` |
| `HOOK_COMMAND` | shell command | `.tool_input.command` | `.toolCall.args.CommandLine`; for `manage_task`, `.toolCall.args.Input` | `.tool_input.command` | `.command`, else `.tool_input.command`, else `.toolInput.command` |
| `HOOK_CWD` | folder of the command | `.cwd` | `.cwd` | `.tool_input.dir_path` (relative to `.cwd`), else `.cwd` | `.cwd` |
| `HOOK_FILE` | file path of the tool call | `.tool_input.file_path`, else `.tool_input.notebook_path` | `.toolCall.args.Path` (relative to `.cwd`) | `.tool_input.file_path` (relative to `.cwd`) | `.file_path`, else the 0.5 `tool_file` logic |
| `HOOK_FILES` | paths and glob patterns of a tool that reads many files, one per line, as the agent wrote them | empty | empty | `.tool_input.include` (`read_many_files`) | empty |
| `HOOK_PROMPT` | user prompt | `.prompt` | `.lastUserInput` (`PreInvocation`, not in a subagent) | `.prompt` | `.prompt` |
| `HOOK_PROMPT_ID` | conversation of a prompt that the agent sends many times | empty | `.conversationId` | empty | empty |
| `HOOK_STATUS` | stop status | `completed` | `completed` when `.terminationReason` is `NO_TOOL_CALL` or absent, `subagent`, else `stopped` | `completed` | `.status` (default empty) |
| `HOOK_LOOP` | stop follow-ups so far in this turn | counter (below) | counter and `.executionNum` (below) | counter (below) | `.loop_count` (default 0) |
| `HOOK_SESSION` | session ID (default `-`) | `.session_id` | `.conversationId` | `.session_id` | `.conversation_id` |
| `HOOK_MODEL` | model name | `.model` (newer versions) | `.modelName` | empty | `.model` |
| `HOOK_TRANSCRIPT` | path of the transcript | `.transcript_path` | `.transcriptPath` | `.transcript_path` | `.transcript_path` |
| `HOOK_PROJECT_HINT` | project folder before git lookup | `$CLAUDE_PROJECT_DIR`, `.cwd` | `.workspacePaths[0]`, `.cwd` | `$GEMINI_PROJECT_DIR`, `.cwd` | `$CURSOR_PROJECT_DIR`, `.workspace_roots[0]`, `.cwd` |

`agent_parse` reads the event, the session, the model, and the transcript with one `jq` call, so the usage log
adds no process to a guard that allows a command.

`project_dir` (in common.sh) returns the git top folder of `HOOK_PROJECT_HINT`. Exception: when `HOOK_CWD` is in
a work tree with the same `--git-common-dir`, it returns the top folder of `HOOK_CWD`. Reason: Claude Code can move
a session into a worktree, and then only `cwd` names that worktree. `hint_dir` returns the folder without this
exception. The de-duplication rules (section 5.6) use it, because the agent reads its hook wiring there.

Stop counter for `claude` and `gemini`: these agents send only `stop_hook_active` (true or false).
`agent_parse` puts it in `HOOK_STOP_ACTIVE`. When it is false, `HOOK_LOOP` is 0 and the counter file is
reset. When it is true, the counter goes up by one and `HOOK_LOOP` is its value. If the counter cannot
be saved, the hook acts as if the limit is reached, so that it cannot loop. File: `<git-dir>/harness-stop-<agent>`, or
`$HARNESS_HOME/state/stop-<agent>` outside a repo. `stop-verify` sends no follow-up when
`HOOK_LOOP` is 3 or more, on every agent.

Stop counter for `antigravity`: `.continuationActive` takes the place of `stop_hook_active`. Also, when
`.executionNum` is 3 or more, `HOOK_LOOP` is that number. So a counter file that cannot grow and an
`executionNum` that does not grow each leave the other limit in place. When both fields are absent,
`HOOK_LOOP` is 3 and the hook stays silent. The app has its own limit too (default 10).

A guard on `antigravity` also blocks when it finds no tool name, a `run_command` without a text in
`CommandLine`, or a `read_file` without a text in `Path`.

### 5.4 Output functions

Each function prints the native output and exits 0 (except `fail_closed` on three agents).

| Function | `grok` | `claude` | `antigravity` | `gemini` |
|---|---|---|---|---|
| `emit_decision allow` | `{"permission":"allow"}` | no output | `{"decision":"allow"}` | `{}` |
| `emit_decision deny U A` | `{"permission":"deny","user_message":U,"agent_message":A}` | `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"U A"}}` | `{"decision":"deny","reason":"U A"}` | `{"decision":"deny","reason":"U A","systemMessage":U}` |
| `emit_decision ask U A` | `{"permission":"ask",...}` | same as deny with `"ask"`; the reason is `U` | `{"decision":"force_ask","reason":U}` | see `ASK_FALLBACK` below |
| `emit_context T` | `{"additional_context":T}` | `{"hookSpecificOutput":{"hookEventName":<HOOK_EVENT>,"additionalContext":T}}` | `{"injectSteps":[{"systemMessage":{"systemMessage":T}}]}`; after a tool, `{"overwriteResult":<result and T>}` | same shape as claude |
| `emit_followup T` | `{"followup_message":T}` | `{"decision":"block","reason":T}` | `{"decision":"continue","reason":T}` | `{"decision":"deny","reason":T}` |
| `emit_notice T` | `{"user_message":T}` | `T` on stderr, no stdout | `T` on stderr, then `emit_none` | `{"systemMessage":T}` |
| `emit_none` | `{}` | no output | `{"decision":"allow"}` for `PreToolUse` and `Stop`, else `{}` | `{}` |
| `emit_prompt_ok` | `{"continue":true}` | no output | `{}` | `{}` |
| `fail_closed MSG` | `MSG` on stderr, exit 2 | same | `MSG` on stderr, `{"decision":"deny","reason":MSG}`, exit 0 | same as grok |

Reasons for the shapes:

- **claude, allow prints nothing.** A `PreToolUse` hook that answers `allow` skips the permission prompt.
  The guard must not approve a command. It only refuses or asks. Silence leaves the normal flow in place.
- **claude, `emit_notice` uses stderr.** Stdout of a `PreCompact` hook becomes compaction instructions.
- **gemini cannot ask.** Gemini CLI hooks document only `allow` and `deny`. Policy key `ASK_FALLBACK`:
  `deny` (default) turns an ask into a deny. The message tells the agent to give the user the exact
  command, which the user can run with the `!` prefix. `native` prints `{}` and leaves the decision to
  the CLI's own confirmation and to `~/.gemini/policies/jt-forge.toml`.
- **antigravity, allow is neutral.** `allow` passes the call to the normal permission check. The answer that
  skips the prompt is `auto_approve`, and jt-forge never prints it. Before version 2.41.1 the app denied a
  call when the answer had no decision, so `{}` is not used there.
- **antigravity, ask is `force_ask`.** The answer `ask` respects "Always Allow". One click would turn off the
  question before each push.
- **antigravity, `emit_context` after a tool.** `PostToolUse` has no field for context. It can only replace
  the tool output. So the answer holds the original output and the text. A failed call keeps its output.
- Exit code 2 blocks on `claude`, `gemini`, and `grok`. **It does not block on `antigravity`:** the app logs a
  hook that fails, and the call continues. So `agent-antigravity.sh` has `agent_fail_closed MSG`, which
  prints a deny without `jq`. `fail_closed` calls it and exits 0. The two guard commands in `hooks.json` also
  end in `|| printf '<deny>'`, for a `run` file that is missing. A guard that times out does not block there.

### 5.5 Capabilities

`agent-<id>.sh` also sets `AGENT_CAN_INJECT_PROMPT` (claude 1, antigravity 1, gemini 1, grok 0),
`AGENT_REPO_WIRING` (`.claude/settings.json`, `.agents/hooks.json`, `.gemini/settings.json`,
`.cursor/hooks.json`), and `AGENT_HOME_WIRING` (the same for the home folder; antigravity:
`.gemini/config/hooks.json`). `agent_fail_closed` is optional (section 5.4).

`remember-detect`: when the agent can inject, the hook calls `emit_context` with the nudge at once and
writes no pending file. When it cannot (grok), it saves the sentence and `stop-verify` sends the nudge,
as in 0.5.

On `antigravity` the event runs before each model call. When `HOOK_PROMPT_ID` is set, the hook saves a checksum
of the ID and the prompt in the git folder (`jt-forge-prompts`, 200 lines at most). It reads each prompt once.
If it cannot save the checksum, it stays silent.

### 5.6 De-duplication (side hooks only)

Two cases make one event run the same hook twice. Guards always run: a second deny is harmless.
`is_primary_copy` succeeds when neither rule applies. A guard calls it before it writes a usage record.

1. **Machine and repo copies.** Claude Code, Antigravity, Gemini CLI, and Grok Build all run user-level and
   project-level hooks together. A side hook that is not inside `<project>/.harness/hooks` calls
   `emit_none` when `<project>/<AGENT_REPO_WIRING>` contains `hooks/run <agent>`. The repo copy wins.
2. **Foreign host.** Grok Build also loads Claude Code hooks from `.claude/settings.json` and
   `~/.claude/settings.json`. When `HARNESS_AGENT` is not `grok` and one of `CURSOR_VERSION`,
   `CURSOR_PROJECT_DIR`, `GROK_HOOK_EVENT`, `GROK_SESSION_ID` is set, a side hook calls `emit_none` if
   `<project>/.cursor/hooks.json` or `~/.cursor/hooks.json` contains `hooks/run grok`.

### 5.7 Policy and identity files

`policy_get <top> KEY [default]` reads `<top>/.harness/harness.env`, else `<top>/.cursor/harness.env`
(0.5 layout). The fallback is per file, not per key: when the new file exists, the old file is ignored. `owner_get <top> KEY` reads `owner.env` the same way. Files are parsed, never executed.

New keys in `core/policy/harness.env`:

- `ASK_FALLBACK=deny` (section 5.4).
- `BRANCH_PREFIX=` Branch name in hints (`git switch -c <prefix>/<topic>`). Empty means the agent id.
- `USAGE_LOG=1` The usage log (section 5.9). `0` turns it off.

State files stay in the git folder with their 0.5 names (`jt-forge-events`, `jt-forge-history`,
`jt-forge-remember`). Outside a repo, the pending-rule file is `$HARNESS_HOME/state/remember-pending`.
The handoff file is `.harness/handoff.local.md`.

### 5.8 Guard decisions

`tests/test-guard.sh` defines the decisions of `guard-shell` and `guard-read`. The decisions of version
0.5 are no longer frozen. To change a decision, change the test first.

**Parse.** `guard-shell` does not match raw text. `lib/shell-text.sh` splits the text into commands, and
each rule reads the words of one command.

1. It splits at `;`, `&`, `&&`, `|`, `||`, brackets, braces, and new lines. It skips shell words such as
   `if`, `then`, and `do`. It removes quotes and backslashes. It ignores comments.
2. It removes what comes before the program: `NAME=value`, a folder path, and programs such as `sudo`,
   `env`, `command`, `exec`, `nohup`, `time`, `nice`, and `timeout`, with their options.
3. It reads the command after `xargs`, and after `-exec`, `-execdir`, and `-ok` of `find`.
4. It reads text that a shell runs: `sh -c`, `eval`, `$( )`, backticks, and a here-document or a pipe into
   a shell. It reads three levels. If there are more, it asks.
5. It asks when the command is longer than 20,000 characters.

If a quote stays open, the guard reads the text again as if it had no quotes.

**Order.** One line can contain more than one command. Then deny is stronger than ask, and ask is
stronger than allow.

**Git.**
- Each word with `-` between `git` and the subcommand is a global option.
- The branch and identity checks use the folder of `-C`, `cd`, and `pushd`. If the guard cannot find the
  repo, it denies a commit or push.
- `cd "$(git rev-parse --show-toplevel)"` is known: the guard finds the top folder itself.
- A `git switch` or `git checkout` earlier in the same line selects the branch for the branch checks. A switch
  that git refuses does not count: a branch that does not exist, or `-c` with an old name. A switch directly
  after `false &&` or `exit &&` does not count. If the guard cannot read the name of the branch, it denies.
- `git -c` and `--config-env` cannot set an author for a commit. For all git commands, they cannot set
  `core.hooksPath` or an alias. `git config` as its own command also cannot set these two, and it cannot unset
  `core.hooksPath`. To read them is allowed.
- A `GIT_CONFIG_*` variable before a git command is denied.
- `git config user.email <x>` and `user.name <x>` are denied when the value is not the one in `owner.env`.
- `git update-ref` and `git branch -f` on `main` or `master` need an approval.
- `git commit -n`, `HUSKY=0`, and `SKIP=<x>` are the same as `--no-verify`.
- `git push -f`, `--prune`, and `:<branch>` are the same as `--force` or `--delete`.
- `gh api` on a path that ends in `/merge` is a merge. A `gh api` call that writes data needs an approval.

**Secret files.**
- The guard denies a command when a word, or the file after `<`, names a secret file. These programs do
  not show the content, so they are allowed: `ls`, `test`, `[`, `[[`, `touch`, `mkdir`, `chmod`, `chown`,
  `stat`, `rm`, `unlink`, `trash`, `echo`, and `printf`. Output with `>` is not a read.
- `git add <secret>` is denied, with its own message. `git rm --cached <secret>` and `git check-ignore <secret>`
  are allowed.
- The value of `--env-file` is allowed, but not for programs that print files, such as `cat`. The value of `-i` of
  `ssh`, `scp`, and `sftp` is allowed. The program reads these files, not the agent.
- `find -name <secret>` (also `-iname` and `-path`) is allowed when the line has no pipe, no output file, no
  `$( )`, and no `-exec`, `-ok`, `-delete`, `-fprint`, or `-fls`.
- The first word of `grep`, `egrep`, `fgrep`, `rg`, `ag`, `sed`, `awk`, and `jq` is a pattern, not a file.
- In a script for `python`, `node`, `ruby`, `perl`, or `php` in the command, the guard looks for the names
  in the raw text.
- Upper case and lower case are the same.
- A glob pattern is denied when it matches a secret name, but does not match a name on the neutral list in
  `lib/secret-names.sh`. So `.e*` is denied, and `*.json` is allowed.
- Each path in `.ssh`, `.aws`, and `.gnupg` is secret. In `.ssh`, these are allowed: `*.pub`, `known_hosts`, and `config`.

**Delete.** Each `rm` in the line counts. `unlink` is the same as `rm` of one file. `find -delete` needs an
approval.

**Ignore files.** `.geminiignore`, `.cursorignore`, and `global-ignore.txt` cover each secret name.

The `tdd-guard` skip list gains `.claude`, `.agents`, `.gemini`, `.harness` next to `.cursor`.

### 5.9 Usage log

`lib/usage.sh` records how each session went. [usage.md](usage.md) explains it for users.

- File: `<git common dir>/jt-forge-usage.tsv`. Outside a repo: `$HARNESS_HOME/state/usage.tsv`. Mode 600.
- Line: `<epoch seconds>\t<agent>\t<session id>\t<kind>\t<value>[\t<extra>]`. At most 5000 lines: line 5001 removes
  the oldest 1000.
- `usage_record <kind> <value> [extra]` adds one line. It ignores each error and prints nothing. `USAGE_LOG` other
  than `1` turns it off.

| Kind | Written by | Value |
|---|---|---|
| `start` | `session-start` | `-` |
| `turn` | `stop-verify`, at each stop, but not for a subagent | `HOOK_LOOP`: `0` is a new turn |
| `verify` | `stop-verify`, at each stop | `pass`, `fail`, or `none` |
| `followup` | `stop-verify` | `verify`, `commit`, `remember`, or `compound` |
| `tokens` | `stop-verify`, `usage-report` | `<input>,<output>,<cache read>,<cache write>` of the session so far. Extra: the model, or `-`. |
| `transcript` | `stop-verify` | the path of a transcript over 8 MB, or one that takes more than 2 seconds |
| `deny`, `ask` | `emit_decision` | the rule key from `usage_rule`. An unknown message is `other`. |
| `wip` | `pre-compact-wip` | `commit` |

- **Privacy.** No command, prompt, file name, or file content goes into the log. Only the kind `transcript` holds a path.
- **No double count.** Side hooks stop in `hook_begin` when another copy wins. Guards run in each copy, so
  `emit_decision` records only when `is_primary_copy` succeeds.
- **Cost.** An allow writes no record and starts no more processes than before.
- **Tokens.** `agent_usage_filter` in `agent-<id>.sh` is optional. It prints the `jq` program for the transcript of
  the agent. `claude` and `antigravity` have it. Both formats are not documented. The program prints nothing when a field is
  missing, and then the hook records no count.
  - `claude`: `.message.usage.{input_tokens,output_tokens,cache_read_input_tokens,cache_creation_input_tokens}` of the
    lines with `.type` `assistant`. The last line of each `.message.id` counts.
  - `antigravity`: `.input_tokens`, `.output_tokens`, and `.cache_read_tokens`. No number for cache write (`-`).
- `core/bin/usage-report [--repo <path>] [--days N] [--json]` prints the report. For a `transcript` line without a
  later `tokens` line, it counts the tokens and adds a `tokens` line. It prints no path and no session ID.

## 6. Adapters

`adapters/<id>/` holds only data: wiring, native settings, and frontmatter. No logic.

| File | claude | antigravity | gemini | grok |
|---|---|---|---|---|
| `hooks.json` (wiring; `{{HOOKS}}` is the hooks folder) | yes | yes, in the group `jt-forge` | yes | yes |
| `agent.frontmatter` (extra subagent frontmatter lines) | `tools: Read, Grep, Glob, Bash`, `model: inherit` | `tools:` list `read_file, run_command, send_message`, `mainAgent: false`, `subagent: true`, `model: inherit`, `commandExecutionPolicy: sandbox` | `tools:` list `read_file, grep_search, glob, list_directory, read_many_files, run_shell_command`, `model: inherit` | `model: inherit`, `readonly: true` |
| repo settings | `settings.repo.json` | none | `settings.repo.json`, `geminiignore` | `permissions.repo.json`, `sandbox.repo.json`, `environment.json`, `cursorignore` |
| machine settings | `settings.global.json` | none; `permissions.md` is a list to enter by hand | `settings.global.json`, `policies/jt-forge.toml` | `permissions.global.json`, `sandbox.global.json`, `mcp.json`, `global-ignore.txt` |
| other | `instructions.template.md` (installed as `CLAUDE.md`), `mcp.example.json`, `plugin/` (generated) | `mcp.example.json` | `mcp.example.json` | |

`{{HOOKS}}` values: repo claude `\"$CLAUDE_PROJECT_DIR\"/.harness/hooks`; repo antigravity
`\"$(git rev-parse --show-toplevel)\"/.harness/hooks` (a hook starts in the folder of its `hooks.json`); repo gemini
`\"$GEMINI_PROJECT_DIR\"/.harness/hooks`; repo grok `.harness/hooks`; machine level: the absolute
path of `$HARNESS_HOME/hooks`; Claude plugin `\"${CLAUDE_PLUGIN_ROOT}\"/core/hooks`.

Claude wiring sets `"onFailure": "block"` on the two guard handlers.

In the antigravity wiring, `PreToolUse` and `PostToolUse` hold groups (`matcher`, `hooks`). The other events
hold a flat list of handlers.

### 6.1 Mirrored policy

| Policy | Source in 0.5 | claude | antigravity (by hand) | gemini |
|---|---|---|---|---|
| Commands that run without a prompt | `terminalAllowlist` | `permissions.allow` as `Bash(<cmd> *)` | Allow: `command(<cmd>)` | `tools.allowed` as `run_shell_command(<cmd>)` |
| Ask before push and PR | guard | `permissions.ask`: `Bash(git push *)`, `Bash(gh pr create *)` | Ask: `command(git push)`, `command(gh pr create)` | `policies/jt-forge.toml` `ask_user` rules (machine level only) |
| Secret files | guard-read list, `.cursorignore` | `permissions.deny` `Read(...)` rules | Deny: `read_file(<name>)`, exact names only | `.geminiignore` |
| Network allow list | `sandbox.json` | `sandbox.network.allowedDomains` (repo settings only) | none | none (see 12) |
| No tool byline | guard, check-author | `attribution: {"commit": "", "pr": ""}` | guard, check-author | guard, check-author |
| Instruction file | native `AGENTS.md` | `CLAUDE.md` with `@AGENTS.md` | native `AGENTS.md` | `context.fileName: ["AGENTS.md", "GEMINI.md"]` |

Claude `Read` deny rules cannot have exceptions. So the native list has exact names only (`.env`,
`.env.local`, `.env.*.local`, `.env.development`, `.env.production`, key and certificate patterns).
The `guard-read` hook keeps the full rule (`.env.*` except `.env.example`, `.env.sample`, `.env.template`).

Gemini policy file: `deny` for force push, `gh pr merge`, `gh repo delete`; `ask_user` for `git push`,
`gh pr create`, `git reset --hard`, `git clean`, `rm`, `printenv`. Project policy files do not work in
Gemini CLI today, so this file is installed at machine level only.

## 7. Scripts

### 7.1 `scripts/lib/render.sh`

- `render_rule <agent> <src>`: print the rule file for an agent. Source format: Markdown with the
  frontmatter keys `description`, `globs` (comma list), `alwaysApply`.
  - grok: the source, unchanged. File name `<name>.mdc`.
  - claude: `alwaysApply: true` gives the body only. `globs` gives a `paths:` YAML list and the body.
    A description alone gives `> Scope: <description>` and the body.
  - gemini: the body only.
  - antigravity: frontmatter with `trigger`, then the body. `alwaysApply: true`, or no scope at all, gives
    `always_on`. `globs` gives `glob` and one string of patterns, with braces written out. A description
    alone gives `model_decision`. The app discards a file without a valid `trigger` and gives no message.
- `render_gemini_md <rule-src>...`: print `GEMINI.md`. Always-on rules become `@./.gemini/rules/<name>.md`
  imports. Other rules become one pointer line each, with the description or the globs.
- `render_agent <agent> <src>`: frontmatter `name` and `description` from the source, then the lines of
  `adapters/<agent>/agent.frontmatter`, then the body.
- `render_hooks <agent> <hooks-dir-value>`: `adapters/<agent>/hooks.json` with `{{HOOKS}}` replaced.

### 7.2 `scripts/lib/stage.sh`

Builds the full file set in a temp folder. Every consumer (apply, install, check) reads the same
staging result, so apply, install, and check cannot drift.

- Inputs (shell variables): `HARNESS_ROOT`, `STAGE_AGENTS`, `STAGE_STACKS`, `STAGE_SKILLS` (0 or 1),
  `OWNER_NAME`, `OWNER_EMAIL`, `OWNER_GITHUB`, and for the machine layer `STAGE_HARNESS_HOME`.
- `stage_repo <out>` and `stage_global <out>` write `<out>/tree/**` and `<out>/manifest`.
- Manifest lines: `<class>\t<path>[\t<extra>]`. Classes: `managed`, `owned`, `json` (extra: `claude`,
  `antigravity`, or `gemini`), `block` (extra: marker id), `keep` (install only when missing), `lock`.

### 7.3 `scripts/lib/merge.sh`

- `merge_settings <kind> <existing> <ours>`: print the merged JSON.
  - A harness command is a hook command that matches `/hooks/run (claude|antigravity|gemini|grok) `.
  - `hooks.<Event>` = existing groups without their harness commands (a group that becomes empty is
    removed), then our groups. A command that the user added to one of our groups stays.
  - Harness commands in an event that the adapter no longer uses are removed.
  - Lists (`permissions.allow|ask|deny`, `sandbox.network.allowedDomains`, `tools.allowed`,
    `context.fileName`): existing entries, then our entries that are missing.
  - Any other key: the existing value wins. Our value is used only when the key is absent.
  - Merging twice gives the same file.
  - `antigravity`: `hooks.json` holds named groups. The full group `jt-forge` is ours and is replaced. Every
    other key stays. `unmerge_settings` removes the group, or restores it from `before`.
    `settings_current` compares the group.
- `unmerge_settings <kind> <current> <ours> <before>`: remove what we added: harness hook groups, list
  entries that are in ours and not in before, scalar keys that equal ours and are absent in before.
  Remove objects and lists that became empty and were absent in before.
- `settings_current <kind> <existing> <ours>`: succeed when the harness hook groups in existing equal ours.
- `block_set <file> <text-file>`, `block_remove <file>`: a block between `<!-- jt-forge:start -->` and
  `<!-- jt-forge:end -->`.

### 7.4 `scripts/apply.sh`

```
scripts/apply.sh [--agent NAME]... [--stack NAME]... [--with-skills]
                 [--owner-name N] [--owner-email E] [--owner-github G]
                 [--dry-run] [--update] [--force] <repo-path>
```

- `--agent`: `claude`, `antigravity`, `gemini`, `grok`, or `all` (all four). Default: the agents in
  `.harness/lock`, else `claude`, `antigravity`, and `grok`. `gemini` is legacy, so it must be named.
  `--stack` and `--with-skills` default to the lock in the same way.
  A given list replaces the list in the lock.
- `--force` is the 0.5 name of `--update`. It never overwrites an owned file or a user setting.
- Never commits. Never deletes. Exit 0, 1 for a problem, 2 for wrong usage.
- 0.5 repos: when `.harness/harness.env` or `.harness/owner.env` is missing and the `.cursor/` copy
  exists, the staged file starts from the old content (`migrate`). Keys that are new in 1.0 are added.
  At the end the script lists the old files that the user can remove (`.cursor/hooks/`,
  `.cursor/harness.env`, `.cursor/owner.env`, `.cursor/.harness-version`).

### 7.5 `scripts/harness-check.sh [--strict] <repo-path>`

Stages with the lock, then reports each file: `OK`, `MISSING`, `OUTDATED`, `WARN`. A json file is
`OUTDATED` when `settings_current` fails. Content checks from 0.5 stay. New checks: `CLAUDE.md` imports
`AGENTS.md`; Gemini settings list `AGENTS.md` in `context.fileName`; hooks and `run` are executable; each
file in `.agents/rules/` has a valid `trigger`; the lock version equals `VERSION`. A repo without a lock is reported as a 0.5 layout with the fix.

### 7.6 `scripts/install-global.sh [--agent NAME]... [--dry-run] [--uninstall]`

- Default agents: those that it finds. claude: `~/.claude`. grok: `~/.cursor`. antigravity: `~/.gemini`
  contains `config`, `antigravity`, `antigravity-cli`, or `antigravity-ide`. gemini: `~/.gemini/settings.json`
  exists, or `~/.gemini` exists without an Antigravity folder. `--agent all` installs all four. No agent found and none given: stop with a message.
- Idempotent. Backs up each file before it changes it. The manifest records files (`F`), backups (`B`),
  merged settings (`J`), blocks (`K`), and agents (`A`).
- A settings file that is not plain JSON stays unchanged. The text to merge goes to
  `state/settings/<kind>.by-hand.json`. The other files are installed. Exit 1.
- `--uninstall`: remove files, `unmerge_settings` merged files (delete a file that we created and that
  is empty after the unmerge), remove blocks, restore replaced files. With `--agent`: only that agent.
  The hooks stay while another agent is installed, or while a settings file still starts them.
  Empty agent folders and the backups stay.
- 0.5 installs (`~/.cursor/.jt-forge/manifest`): files of the old layout are backed up and removed, the
  old backups are kept, and the old manifest is deleted.

### 7.7 Other scripts

- `sync-global.sh`: after the fast-forward, runs `install-global.sh` for the agents in the manifest.
- `propose-rule.sh`: scope targets are `core/rules/user-rules.md` (global),
  `template/rules/00-core.md` (template), and the first `stacks/<s>/rules/*.md`. Reads
  `.harness/owner.env`. Runs `scripts/build.sh` after the change and before the commit. It uses the
  copy from main, so code in a patch does not run.
- `rule-budget.sh`: budgets as in 0.5, on the new paths, plus the rendered rule folders of an applied repo.
  In a repo with `.agents/`, it also warns about a rule file over 24,000 bytes: Antigravity cuts it there.
- `build.sh [--check]`: writes the generated files of section 9. `--check` fails when one is stale.
- `template/scripts/check-author.sh`: reads `owner.env` as data (0.5 sourced it, which runs code).
  Knows the tool names of all four agents.

## 8. Skills, rules, and subagents

- Skills follow the Agent Skills format (`SKILL.md`, frontmatter `name` and `description`). All four
  agents load it. Skill text names no agent folder: it says `.harness/...`, "the rule files", "the
  `diff-reviewer` subagent".
- `prune-rules` keeps `disable-model-invocation: true` (Claude Code and Grok Build honor it).
- Rule sources live in `template/rules/` and `stacks/*/rules/` with the 0.5 frontmatter. Their content
  does not change in this release.

## 9. Claude Code plugin

The repo root is a Claude Code plugin and a one-plugin marketplace.

- `.claude-plugin/plugin.json`: `name` `jt-forge`, `version` equal to `VERSION`, `agents` (the two
  files in `adapters/claude/plugin/agents/`), `hooks` (`./adapters/claude/plugin/hooks.json`). Skills
  load from the default root folder `skills/`.
- `.claude-plugin/marketplace.json`: one plugin with `"source": "./"`.
- `adapters/claude/plugin/**` is generated by `scripts/build.sh` and committed. CI runs `build.sh --check`.
- The plugin brings the hooks, the skills, and the subagents. It does not bring the user rules, the
  permission lists, or the `attribution` setting. `install-global.sh --agent claude` brings all of them.
  Use one of the two: with both, each side hook runs twice, because section 5.6 does not cover this case.
- The manifests follow the plugin reference. They are not validated with `claude plugin validate` yet.

No Gemini extension in 1.0: an extension must sit at the repo root and declares hooks only in
`hooks/hooks.json`, a path that Claude Code also loads as plugin hooks.

No Antigravity plugin in 1.0: a plugin needs `hooks.json`, `rules/`, and `agents/` in the Antigravity format at
its root. The root of this repo has another layout. `install-global.sh` and `apply.sh` install all these files.

## 10. Tests

All tests are bash scripts under `tests/` and run with `tests/run-all.sh`.

- Every 0.5 test stays, on the new paths.
- `test-guard.sh` runs its full case table once per agent and compares the canonical decision.
- `test-protocol.sh`: output shapes of section 5.4 for each agent, agent detection, `run` argument
  checks, `HARNESS_EXTRA_PATH`, fail closed without `jq` and with bad input, the stop counter and limit, `ASK_FALLBACK`, both de-duplication
  rules, prompt injection.
- `test-render.sh`: `render_*`, `merge_settings`, `unmerge_settings`, blocks, `build.sh --check`.
- `test-adapters.sh`: every wiring file covers the eight hooks (antigravity: seven); timeouts agree (seconds and
  milliseconds); the mirrored lists of section 6.1 agree; all JSON parses; plugin manifests are valid
  and their paths exist; the plugin version equals `VERSION`.
- `test-install.sh` and `test-apply.sh`: one case per agent, json merge into an existing file,
  uninstall restores the old state, 0.5 migration, `--update`, the lock.
- `test-usage.sh`: each kind of record on each agent, no double count, `USAGE_LOG=0`, the line limit, the two
  transcript formats, bad transcripts, the report, the privacy rule, one log for all worktrees.
- `test-worktree.sh`: guards, policy, event log, and stop counter in a second worktree, and a session that moves into one.
- `test-playbook.sh`: also runs the commands of "Try it in ten seconds" in the README and compares the output.
- `test-bench.sh` checks the output of `scripts/bench.sh`. `test-live-runner.sh` checks `tests/live/run.sh` with fake
  programs. `tests/live/run.sh` itself uses the model quota of the user, so `run-all.sh` does not start it.

## 11. Compatibility

- Hooks read `.harness/` first and the 0.5 `.cursor/` files second, so a 0.5 repo keeps working with a
  1.0 machine install.
- `apply.sh --update` moves a 0.5 repo to 1.0. `install-global.sh` moves a 0.5 machine install.
- Script names and flags from 0.5 still work.

## 12. Known limits

- **Antigravity.** A guard that times out does not block. The guards do not see MCP tools, `read_resource`, the
  image paths of `generate_image`, or the older search tools (`grep_search`, `list_dir`, `find_by_name`) that a
  custom subagent can use. No event before a compaction. The permission rules are entered by hand, and they
  have no documented file patterns. In a folder without trust, the app ignores the hooks of the repo. The
  start folder of a hook is documented only on the ACP page.
- **Gemini CLI.** No ask from hooks (section 5.4). Project policy files do not work. No per-domain
  network list: use `tools.sandbox`. No setting for commit bylines. `SessionStart` does not fire after
  compaction.
- **Claude Code.** A `Read` deny rule and the guard cover the Read tool and common shell readers. A
  script can still read a file. The sandbox is the limit for that. Cloud sessions read the repo
  settings, not the user settings.
- **Grok Build.** Cloud Agents do not run `sessionStart` or user hooks. User rules are pasted by hand.
  The `grok` terminal program has its own `.grok/` format. By default it also reads `.cursor/hooks.json` and
  `.claude/settings.json` (keys `[compat.cursor]` and `[compat.claude]`), after you trust the folder. The
  adapter targets the desktop app. A native `.grok/` adapter is future work.
- **Guard rules.** The guards read the text of a command. They do not run it. They cannot see:
  - a variable or `$( )` as the program name, such as `g=git; $g push`, or as a part of a file name, such
    as `cat ${X}.env`
  - a git alias in the git config, and git settings from a file, such as `git -c include.path=<x>`
  - a script file that the agent writes and then runs, and git commands in Python or Node code
  - a command on a different computer or in a container, such as `ssh` or `docker exec`
  - a download or encoded text that goes into a shell, such as `curl <x> | sh`
  - words that `xargs` reads from its input, such as `echo .env | xargs cat`
  - if a branch change in the same line fails. After `git switch old; git commit` on `main`, the guard
    checks `old`. If git refuses the switch because of local changes, the commit goes to `main`.
  - other ways to change the branch, such as `git branch -m`, `git symbolic-ref`, and `gh pr checkout`
  - a program name that comes from braces, such as `{rm,-r,src}`
  - a file in `.ssh`, `.aws`, or `.gnupg` after `cd` into that folder, such as `cd ~/.ssh && cat work`
- **Guard rules, too strict.** The guard denies some commands that do not show a secret, such as
  `find . -name .env | head` and `ssh-add ~/.ssh/work`. It denies a commit
  after `cd` into a folder that does not exist yet.
- **Gemini CLI, `read_many_files`.** `guard-read` allows a broad pattern, such as `**/*` or `*.json`.
  Only `.geminiignore` covers the secret files that it matches.
- **Usage log.** The token counts are best effort: the transcript formats are not documented. There is no count for
  Grok Build and Gemini CLI. Outside a repo, only a `harness.env` in the folder itself can turn the log off.
- **De-duplication.** Rule 1 looks for `hooks/run <agent>` in the repo wiring, so a repo that wires
  another path gets no side hooks from the machine copy. Rule 2 trusts environment variables: a Claude
  Code or Gemini CLI session that inherits `CURSOR_*` or `GROK_*` variables loses its side hooks when
  Grok wiring exists. The guards always run.
- **Repo-layer merges only add.** When a later version drops a permission entry, `apply.sh` leaves the
  old entry in the repo. `harness-check.sh` compares hook wiring only, not permission or sandbox lists.
- `apply.sh --update` replaces the file at each managed path, also a file of the same name that the
  repo had before jt-forge (for example its own `scripts/verify`).
- None of the agent programs is run in `tests/run-all.sh`. [verified.md](verified.md) has the results of the
  live test. The normal tests feed each hook the documented input and check
  the documented output.

## 13. Sources

Checked on 2026-12-23.

- Claude Code: https://code.claude.com/docs/en/hooks, /settings, /permissions, /memory, /skills,
  /sub-agents, /plugins-reference, /plugin-marketplaces, /mcp
- Antigravity: https://antigravity.google/docs/hooks, /rules, /skills, /subagents, /permissions, /mcp, /sandbox,
  /customization-discovery, /workspace-trust, /ide/extensions/acp, https://antigravity.google/changelog,
  https://developers.googleblog.com/en/an-important-update-transitioning-gemini-cli-to-antigravity-cli/
- Gemini CLI: https://geminicli.com/docs/hooks/, /hooks/reference/, /reference/policy-engine/,
  /reference/configuration/, /cli/skills/, /core/subagents/, /extensions/reference/
- Grok Build: https://docs.grok.com/build/agents-window/hooks, /rules, /skills, /subagents,
  /reference/permissions, /reference/sandbox, /reference/third-party-hooks,
  /cloud-agent/configuration-in-code. Name change: https://grok.com/news/cursor-is-now-grok-build.
  Terminal program: https://docs.grok.com/build/features/hooks, https://docs.grok.com/build/settings/reference,
  https://grok.com/product/build/changelog
- AGENTS.md: https://agents.md
