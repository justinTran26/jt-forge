#!/usr/bin/env bash
# Check the harness in a second git worktree: guards, .harness files, event log, stop counter.
# Each agent can start parallel sessions in worktrees. See docs/isolation.md
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME

tmp=$(mktemp -d) && tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "${tmp:?}"' EXIT
export HOME="$tmp/home" GIT_CONFIG_GLOBAL="$tmp/gitconfig"
mkdir -p "$HOME"
: >"$GIT_CONFIG_GLOBAL"
yes_no() { if "$@"; then echo yes; else echo no; fi; }

main="$tmp/main" tree="$tmp/side tree" # a path with a space
git init -q "$main"
git -C "$main" symbolic-ref HEAD refs/heads/main
git -C "$main" config user.name scratchowner
git -C "$main" config user.email scratchowner@example.invalid
"$root/scripts/apply.sh" --agent all --owner-github scratchowner "$main" >/dev/null 2>&1
check "apply exit 0" 0 "$?"
sed 's/^PACKAGE_MANAGER_JS=.*/PACKAGE_MANAGER_JS=pnpm/' "$main/.harness/harness.env" >"$tmp/env"
cat "$tmp/env" >"$main/.harness/harness.env"
git -C "$main" add -A
git -C "$main" commit -q -m "chore: scratch"
git -C "$main" worktree add -q -b feat/side "$tree" >/dev/null 2>&1
check "the worktree is on its own branch" feat/side "$(git -C "$tree" rev-parse --abbrev-ref HEAD)"

shell_input() { # shell_input <agent> <folder> <command>: the documented input
  case "$1" in
    claude) jq -n --arg c "$3" --arg d "$2" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},cwd:$d}' ;;
    gemini) jq -n --arg c "$3" --arg d "$2" '{hook_event_name:"BeforeTool",tool_name:"run_shell_command",tool_input:{command:$c},cwd:$d}' ;;
    antigravity) jq -n --arg c "$3" --arg d "$2" '{hookEventName:"PreToolUse",toolCall:{name:"run_command",args:{CommandLine:$c}},workspacePaths:[$d],cwd:$d}' ;;
    grok) jq -n --arg c "$3" --arg d "$2" '{hook_event_name:"beforeShellExecution",command:$c,cwd:$d,workspace_roots:[$d]}' ;;
  esac
}
# guard <agent> <folder> <command>: run the hook copy of that folder there. Print the decision.
guard() {
  local answer
  answer=$(shell_input "$@" | (cd "$2" && .harness/hooks/run "$1" guard-shell))
  [ -n "$answer" ] || { echo allow; return 0; }
  printf '%s' "$answer" | jq -r '.hookSpecificOutput.permissionDecision // .decision // .permission // "allow"'
}
log_of() { printf '%s/jt-forge-events' "$(git -C "$1" rev-parse --absolute-git-dir)"; }
lines() { if [ -f "$1" ]; then grep -c . "$1"; else echo 0; fi; }

# ---------- guards and files ----------
for a in claude antigravity gemini grok; do
  rm -f "$(log_of "$main")" "$(log_of "$tree")"
  check "$a: commit on the worktree branch is allowed" allow "$(guard "$a" "$tree" 'git commit -m x')"
  check "$a: no event for it" "0 0" "$(lines "$(log_of "$main")") $(lines "$(log_of "$tree")")"
  check "$a: commit in the main checkout, on main, is denied" deny "$(guard "$a" "$main" 'git commit -m x')"
  check "$a: the event is in the log of the main checkout only" "1 0" "$(lines "$(log_of "$main")") $(lines "$(log_of "$tree")")"
  check "$a: force push in the worktree is denied" deny "$(guard "$a" "$tree" 'git push --force')"
  check "$a: the event is in the log of the worktree only" "1 1" "$(lines "$(log_of "$main")") $(lines "$(log_of "$tree")")"
  check "$a: commit in the main checkout from the worktree is denied" deny "$(guard "$a" "$tree" "git -C '$main' commit -m x")"
  check "$a: the worktree reads .harness/harness.env" deny "$(guard "$a" "$tree" 'npm install')"
done
sed 's/^PACKAGE_MANAGER_JS=.*/PACKAGE_MANAGER_JS=npm/' "$tree/.harness/harness.env" >"$tmp/env"
cat "$tmp/env" >"$tree/.harness/harness.env"
check "each checkout has its own policy: the worktree" allow "$(guard claude "$tree" 'npm install')"
check "each checkout has its own policy: main" deny "$(guard claude "$main" 'npm install')"
git -C "$tree" checkout -q -- .harness/harness.env
git -C "$main" config user.email other@example.invalid
check "the worktree reads .harness/owner.env" deny "$(guard claude "$tree" 'git commit -m x')"
git -C "$main" config user.email scratchowner@example.invalid

# ---------- stop counter ----------
stop() { # stop <project-folder> <cwd>
  jq -n --arg d "$2" '{hook_event_name:"Stop",stop_hook_active:true,cwd:$d}' |
    (cd "$1" && CLAUDE_PROJECT_DIR="$1" .harness/hooks/run claude stop-verify) >/dev/null 2>&1
}
count_of() { cat "$(git -C "$1" rev-parse --absolute-git-dir)/harness-stop-claude" 2>/dev/null || echo none; }
stop "$tree" "$tree"
stop "$tree" "$tree"
stop "$main" "$main"
check "each checkout has its own stop counter" "1 2" "$(count_of "$main") $(count_of "$tree")"

# ---------- a session that moves into the worktree ----------
# Claude Code can move a session into a worktree (EnterWorktree, or a worktree session of the desktop app).
# Then CLAUDE_PROJECT_DIR stays the main checkout, and only "cwd" names the worktree.
# Source: https://code.claude.com/docs/en/worktrees
# project_dir() in core/hooks/lib/common.sh compares the two folders and uses the worktree.
moved() { # moved <hook>: run a hook of the main checkout for a session that is now in the worktree
  (cd "$main" && CLAUDE_PROJECT_DIR="$main" .harness/hooks/run claude "$1")
}
check "moved session: guard-shell uses the branch of the worktree" "" \
  "$(shell_input claude "$tree" 'git commit -m x' | moved guard-shell)"
rm -f "$(log_of "$main")" "$(log_of "$tree")"
answer=$(jq -n --arg f "$tree/.env" --arg d "$tree" '{hook_event_name:"PreToolUse",tool_name:"Read",tool_input:{file_path:$f},cwd:$d}' | moved guard-read)
check "moved session: guard-read denies" yes "$(yes_no grep -q '"deny"' <<<"$answer")"
check "moved session: the event of guard-read goes to the worktree log" "0 1" \
  "$(lines "$(log_of "$main")") $(lines "$(log_of "$tree")")"
# A failing check exists only in the worktree. stop-verify must find it there.
rm -f "$(log_of "$main")" "$(log_of "$tree")"
mkdir -p "$tree/scripts/verify.d"
printf '#!/usr/bin/env bash\necho WORKTREE-CHECK-RAN\nexit 1\n' >"$tree/scripts/verify.d/10-side.sh"
chmod +x "$tree/scripts/verify.d/10-side.sh"
stop_input=$(jq -n --arg d "$tree" '{hook_event_name:"Stop",stop_hook_active:false,cwd:$d}')
answer=$(cd "$tree" && printf '%s' "$stop_input" | CLAUDE_PROJECT_DIR="$tree" .harness/hooks/run claude stop-verify)
check "session started in the worktree: stop-verify checks the worktree" yes "$(yes_no grep -q WORKTREE-CHECK-RAN <<<"$answer")"
answer=$(printf '%s' "$stop_input" | moved stop-verify)
check "moved session: stop-verify checks the worktree" yes "$(yes_no grep -q WORKTREE-CHECK-RAN <<<"$answer")"
# The same for each agent: the project folder is the main checkout, and "cwd" is a folder in the worktree.
mkdir -p "$tree/sub dir"
for a in claude antigravity gemini grok; do
  case "$a" in
    antigravity) in=$(jq -n --arg m "$main" --arg d "$tree/sub dir" '{hookEventName:"Stop",terminationReason:"NO_TOOL_CALL",continuationActive:false,workspacePaths:[$m],cwd:$d}') ;;
    grok) in=$(jq -n --arg m "$main" --arg d "$tree/sub dir" '{status:"completed",loop_count:0,workspace_roots:[$m],cwd:$d}') ;;
    *) in=$(jq -n --arg d "$tree/sub dir" '{hook_event_name:"Stop",stop_hook_active:false,cwd:$d}') ;;
  esac
  hint=X
  case "$a" in claude) hint=CLAUDE_PROJECT_DIR ;; gemini) hint=GEMINI_PROJECT_DIR ;; esac
  answer=$(cd "$main" && printf '%s' "$in" | env "$hint=$main" .harness/hooks/run "$a" stop-verify)
  check "$a, moved session, in a subfolder: stop-verify checks the worktree" yes "$(yes_no grep -q WORKTREE-CHECK-RAN <<<"$answer")"
done
# The machine copy still yields to the repo copy, so the check runs once.
cp -R "$root/core/hooks" "$tmp/machine"
answer=$(printf '%s' "$stop_input" | CLAUDE_PROJECT_DIR="$main" "$tmp/machine/run" claude stop-verify)
check "moved session: the machine copy yields" "" "$answer"
# A folder of another repo is not a worktree of this one.
git init -q -b feat/other "$tmp/other"
rm -f "$tree/scripts/verify.d/10-side.sh"
answer=$(jq -n --arg d "$tmp/other" '{hook_event_name:"SessionStart",cwd:$d}' | moved session-start)
check "cwd in another repo: the project folder stays" yes "$(yes_no grep -q "branch 'main'" <<<"$answer")"
answer=$(jq -n --arg d "$tree" '{hook_event_name:"SessionStart",cwd:$d}' | moved session-start)
check "cwd in the worktree: session-start names its branch" yes "$(yes_no grep -q "branch 'feat/side'" <<<"$answer")"
finish
