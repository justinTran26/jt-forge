#!/usr/bin/env bash
# Tests for the hooks: guard-read, stop-verify, pre-compact-wip, session-start, and lib/common.sh.
# guard-read runs once per agent. The last part covers Antigravity: its input, and "a failed guard denies".
# The others use the Grok Build format. test-protocol.sh covers the formats of the other agents.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
# The agent that runs these tests can export its own variables. Each case sets what it needs.
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME
hooks="$root/core/hooks"
run="$hooks/run"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
owner_email="owner@example.com"

mkrepo() { # mkrepo <dir> <branch> <config-email>
  git init -q -b "$2" "$1"
  git -C "$1" config user.name "Owner"
  git -C "$1" config user.email "$3"
  git -C "$1" commit -q --allow-empty -m init
  mkdir -p "$1/.harness"
  printf 'OWNER_NAME="Owner"\nOWNER_EMAIL="%s"\n' "$owner_email" >"$1/.harness/owner.env"
}
commits() { git -C "$1" rev-list --count HEAD; }

# ---------- guard-read ----------
native_read() { # native_read <file>: print the hook input in the shape of $agent.
  case "$agent" in
    claude) jq -n --arg f "$1" '{hook_event_name:"PreToolUse", tool_name:"Read", tool_input:{file_path:$f}}' ;;
    gemini) jq -n --arg f "$1" '{hook_event_name:"BeforeTool", tool_name:"read_file", tool_input:{file_path:$f}}' ;;
    antigravity) jq -n --arg f "$1" '{hookEventName:"PreToolUse", toolCall:{name:"read_file", args:{Path:$f}}, cwd:"/repo"}' ;;
    grok) jq -n --arg f "$1" '{file_path:$f, content:""}' ;;
  esac
}
guard() { # run the guard with the input on stdin. Print allow, deny, or the bad exit code.
  local out rc
  out=$(cd "$tmp" && "$run" "$agent" guard-read)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "exit $rc"; return; fi
  case "$agent:$out" in
    claude: | gemini:"{}") echo allow ;;
    claude:*) printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision' ;;
    gemini:* | antigravity:*) printf '%s' "$out" | jq -r '.decision' ;;
    grok:*) printf '%s' "$out" | jq -r '.permission' ;;
  esac
}
rd() { native_read "$1" | guard; }
for agent in claude antigravity gemini grok; do
  check "$agent read .env -> deny" deny "$(rd /repo/.env)"
  check "$agent read .env.local -> deny" deny "$(rd /repo/apps/api/.env.local)"
  check "$agent read .env.example -> allow" allow "$(rd /repo/.env.example)"
  check "$agent read key.pem -> deny" deny "$(rd /repo/certs/key.pem)"
  check "$agent read id_rsa -> deny" deny "$(rd /home/u/.ssh/id_rsa)"
  check "$agent read credentials.json -> deny" deny "$(rd /repo/credentials.json)"
  check "$agent read AuthKey.p8 -> deny" deny "$(rd /repo/AuthKey_ABC.p8)"
  check "$agent read README.md -> allow" allow "$(rd /repo/README.md)"
  check "$agent read environment.ts -> allow" allow "$(rd /repo/src/environment.ts)"
  want="exit 2" # this code blocks. Antigravity ignores it, so there the answer is a deny.
  [ "$agent" != antigravity ] || want=deny
  check "$agent read malformed input -> $want" "$want" "$(printf 'nope' | guard 2>/dev/null)"
done

# ---------- project dir (the global stop hook runs in ~/.cursor) ----------
mkrepo "$tmp/feat" "cursor/topic" "$owner_email"
mkdir -p "$tmp/feat/scripts" "$tmp/elsewhere"
printf '#!/usr/bin/env bash\necho BROKEN CHECK\nexit 1\n' >"$tmp/feat/scripts/verify"
chmod +x "$tmp/feat/scripts/verify"
out=$(cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":0}' | CURSOR_PROJECT_DIR="$tmp/feat" "$run" grok stop-verify)
check "stop: project dir from CURSOR_PROJECT_DIR" yes "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"
out=$(cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":0,"workspace_roots":["%s"]}' "$tmp/feat" | CURSOR_PROJECT_DIR="" "$run" grok stop-verify)
check "stop: project dir from workspace_roots" yes "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"

# ---------- stop: commit nudge ----------
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/feat/scripts/verify"
stopi() { (cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":%s}' "$2" | CURSOR_PROJECT_DIR="$1" "$run" grok stop-verify | jq -r '.followup_message // "none"'); }
check "nudge: dirty + verify ok + loop 0 -> asks to commit" yes "$(stopi "$tmp/feat" 0 | grep -q 'Commit them' && echo yes || echo no)"
check "nudge: names the branch" yes "$(stopi "$tmp/feat" 0 | grep -q 'cursor/topic' && echo yes || echo no)"
check "nudge: loop 1 -> none" none "$(stopi "$tmp/feat" 1)"
printf 'COMMIT_NUDGE=0\n' >"$tmp/feat/.harness/harness.env"
check "nudge: COMMIT_NUDGE=0 -> none" none "$(stopi "$tmp/feat" 0)"
rm "$tmp/feat/.harness/harness.env"
mkrepo "$tmp/main" "main" "$owner_email"
echo x >"$tmp/main/file.txt"
check "nudge: main branch -> none" none "$(stopi "$tmp/main" 0)"
git -C "$tmp/feat" add -A
git -C "$tmp/feat" commit -q -m "save"
check "nudge: clean tree -> none" none "$(stopi "$tmp/feat" 0)"

# ---------- pre-compact-wip ----------
runpc() { (cd "$tmp/elsewhere" && printf '{"trigger":"auto","context_usage_percent":90}' | CURSOR_PROJECT_DIR="$1" "$run" grok pre-compact-wip); }

echo change >"$tmp/feat/work.txt"
before=$(commits "$tmp/feat")
out=$(runpc "$tmp/feat")
check "precompact: commit made" "$((before + 1))" "$(commits "$tmp/feat")"
check "precompact: message mentions branch" yes "$(printf '%s' "$out" | jq -r 'if (.user_message // "") | test("cursor/topic") then "yes" else "no" end')"
check "precompact: author is owner" "$owner_email" "$(git -C "$tmp/feat" log -1 --format=%ae)"
check "precompact: tree clean after" "" "$(git -C "$tmp/feat" status --porcelain)"
out=$(runpc "$tmp/feat")
check "precompact: clean tree -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"
check "precompact: clean tree -> no commit" "$((before + 1))" "$(commits "$tmp/feat")"

before=$(commits "$tmp/main")
runpc "$tmp/main" >/dev/null
check "precompact: main branch -> no commit" "$before" "$(commits "$tmp/main")"

mkrepo "$tmp/badid" "cursor/topic" "someone@else.com"
echo x >"$tmp/badid/f.txt"
before=$(commits "$tmp/badid")
runpc "$tmp/badid" >/dev/null
check "precompact: wrong identity -> no commit" "$before" "$(commits "$tmp/badid")"

echo more >"$tmp/feat/more.txt"
printf 'AUTOCOMMIT_WIP=0\n' >"$tmp/feat/.harness/harness.env"
before=$(commits "$tmp/feat")
runpc "$tmp/feat" >/dev/null
check "precompact: AUTOCOMMIT_WIP=0 -> no commit" "$before" "$(commits "$tmp/feat")"
rm "$tmp/feat/.harness/harness.env"

mkdir "$tmp/plain" && git init -q -b "cursor/x" "$tmp/plain"
git -C "$tmp/plain" config user.email "$owner_email"
git -C "$tmp/plain" config user.name Owner
git -C "$tmp/plain" commit -q --allow-empty -m init
echo x >"$tmp/plain/f.txt"
before=$(commits "$tmp/plain")
runpc "$tmp/plain" >/dev/null
check "precompact: no owner.env -> no commit" "$before" "$(commits "$tmp/plain")"

git -C "$tmp/feat" checkout -q --detach
before=$(commits "$tmp/feat")
runpc "$tmp/feat" >/dev/null
check "precompact: detached HEAD -> no commit" "$before" "$(commits "$tmp/feat")"
git -C "$tmp/feat" checkout -q cursor/topic
out=$(runpc "$tmp/nonexistent")
check "precompact: not a repo -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"

# ---------- session-start ----------
runss() { (cd "$tmp/elsewhere" && printf '{"session_id":"s1"}' | CURSOR_PROJECT_DIR="$1" "$run" grok session-start | jq -r '.additional_context // "none"'); }
check "session: shows branch" yes "$(runss "$tmp/feat" | grep -q "branch 'cursor/topic'" && echo yes || echo no)"
check "session: no warning on a clean branch" no "$(runss "$tmp/feat" | grep -q WARNING && echo yes || echo no)"
check "session: main branch warning" yes "$(runss "$tmp/main" | grep -q 'main branch' && echo yes || echo no)"
check "session: wrong identity warning" yes "$(runss "$tmp/badid" | grep -q 'WARNING' && echo yes || echo no)"
echo "state" >"$tmp/feat/.harness/handoff.local.md"
check "session: handoff file noted" yes "$(runss "$tmp/feat" | grep -q 'handoff.local.md' && echo yes || echo no)"
check "session: not a repo -> {}" "{}" "$(cd "$tmp/elsewhere" && printf '{}' | CURSOR_PROJECT_DIR="$tmp/elsewhere" "$run" grok session-start | jq -c .)"
check "session: output is valid JSON" 0 "$(runss "$tmp/feat" >/dev/null; echo $?)"

# ---------- antigravity (https://antigravity.google/docs/hooks) ----------
export HARNESS_HOME="$tmp/harness"
ag() { (cd "$tmp/elsewhere" && "$run" antigravity "$1"); } # ag <hook>: the hook input is on stdin
shell_in() { jq -n --arg c "$1" --arg d "$tmp/feat" '{hookEventName:"PreToolUse",toolCall:{id:"t",name:"run_command",args:{CommandLine:$c,WaitMsBeforeAsync:5000}},stepIdx:1,cwd:$d,conversationId:"c",workspacePaths:[$d]}'; }
check "antigravity: a normal command gets the neutral allow" '{"decision":"allow"}' "$(shell_in 'ls -la' | ag guard-shell)"
check "antigravity: push -> force_ask" force_ask "$(shell_in 'git push' | ag guard-shell | jq -r .decision)"
out=$(shell_in 'git push --force' | ag guard-shell)
check "antigravity: force push -> deny, exit 0" "0 deny yes" "$? $(jq -r '"\(.decision) \(if (.reason | length) > 0 then "yes" else "no" end)"' <<<"$out")"
task_in() { jq -n --arg a "$1" --arg i "$2" --arg d "$tmp/feat" '{hookEventName:"PreToolUse",toolCall:{name:"manage_task",args:{Action:$a,TaskId:"1"}},cwd:$d} | if $i == "" then . else .toolCall.args.Input = $i end'; }
check "antigravity: text for a running task is a command" deny "$(task_in send_input 'git push --force' | ag guard-shell | jq -r .decision)"
check "antigravity: listing the tasks is allowed" allow "$(task_in list '' | ag guard-shell | jq -r .decision)"

# A guard that cannot run: the app ignores exit codes, so the answer must be a deny with exit code 0.
fails_closed() { # fails_closed <name> <command...>: the hook input is on stdin
  local name="$1" out rc
  shift
  out=$(cd "$tmp/elsewhere" && "$@" 2>/dev/null)
  rc=$?
  check "antigravity: $name -> deny JSON, exit 0" "0 deny" "$rc $(jq -r .decision <<<"$out" 2>&1)"
}
mkdir -p "$tmp/nojq" "$tmp/broken"
for c in bash cat dirname git grep sed awk tr head tail cut; do ln -s "$(command -v "$c")" "$tmp/nojq/$c"; done
check "the test PATH has no jq" no "$(PATH="$tmp/nojq" command -v jq >/dev/null && echo yes || echo no)"
for g in guard-shell guard-read; do
  shell_in 'ls' | fails_closed "$g without jq" env HARNESS_EXTRA_PATH= PATH="$tmp/nojq" "$run" antigravity "$g"
  fails_closed "$g with empty input" "$run" antigravity "$g" </dev/null
  printf 'nope' | fails_closed "$g with bad JSON" "$run" antigravity "$g"
done
echo '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{}}}' | fails_closed "no CommandLine" "$run" antigravity guard-shell
echo '{"hookEventName":"PreToolUse","toolCall":{"name":"read_file","args":{"Path":7}}}' | fails_closed "no Path" "$run" antigravity guard-read
fails_closed "unknown guard" "$run" antigravity "guard-\"x\\y" </dev/null
cp -R "$hooks/." "$tmp/broken/"
echo 'exit 1' >"$tmp/broken/lib/common.sh"
shell_in 'ls' | fails_closed "a guard that crashes" "$tmp/broken/run" antigravity guard-shell
rm "$tmp/broken/guard-shell.sh"
shell_in 'ls' | fails_closed "a guard file that is missing" "$tmp/broken/run" antigravity guard-shell
check "antigravity: a side hook without jq stays silent" "0:" "$(out=$(HARNESS_EXTRA_PATH="" PATH="$tmp/nojq" "$run" antigravity stop-verify </dev/null 2>/dev/null); echo "$?:$out")"

# context: injectSteps, and for PostToolUse the tool output plus the text
out=$(jq -n --arg d "$tmp/feat" '{hookEventName:"SessionStart",cwd:$d,workspacePaths:[$d]}' | ag session-start)
check "antigravity session: injects the branch" yes "$(jq -r '.injectSteps[0].systemMessage.systemMessage' <<<"$out" | grep -q "branch 'cursor/topic'" && echo yes || echo no)"
mkdir -p "$tmp/feat/.venv/bin"
printf '#!/bin/sh\necho RUFF SAYS NO\nexit 1\n' >"$tmp/feat/.venv/bin/ruff"
chmod +x "$tmp/feat/.venv/bin/ruff"
echo 'x=1' >"$tmp/feat/a.py"
edit_in() { jq -n --arg d "$tmp/feat" --arg e "$1" '{hookEventName:"PostToolUse",toolCall:{name:"edit_file",args:{Path:"a.py"}},result:"EDITED",error:$e,cwd:$d,workspacePaths:[$d]}'; }
out=$(edit_in "" | ag quality-on-edit | jq -r .overwriteResult)
check "antigravity quality: keeps the output and adds the report" "EDITED yes" "$(head -n 1 <<<"$out") $(grep -q 'RUFF SAYS NO' <<<"$out" && echo yes || echo no)"
check "antigravity quality: a failed edit keeps its output" '{}' "$(edit_in "no such text" | ag quality-on-edit)"

# remember-detect runs before each model call. It must read each prompt once.
prompt_in() { jq -n --arg p "$1" --arg c "$2" --arg r "$3" --arg d "$tmp/feat" '{hookEventName:"PreInvocation",invocationNum:3,lastUserInput:$p,conversationId:$c,rootConversationId:$r,cwd:$d,workspacePaths:[$d]}'; }
nudge() { prompt_in "$@" | ag remember-detect | jq -r 'if .injectSteps then "nudge" else "none" end'; }
check "antigravity remember: a lasting rule" nudge "$(nudge 'From now on, use named exports.' c1 c1)"
check "antigravity remember: the same prompt again" none "$(nudge 'From now on, use named exports.' c1 c1)"
check "antigravity remember: another conversation" nudge "$(nudge 'From now on, use named exports.' c2 c2)"
check "antigravity remember: the next rule" nudge "$(nudge 'Always use tabs.' c1 c1)"
check "antigravity remember: a normal prompt" none "$(nudge 'Fix the test.' c1 c1)"
check "antigravity remember: a subagent prompt" none "$(nudge 'From now on, use tabs.' c3 c1)"
check "antigravity remember: the prompt is not saved" no "$(grep -rq 'named exports' "$tmp/feat/.git" && echo yes || echo no)"

# stop-verify: at most 3 follow-ups in one turn
printf '#!/usr/bin/env bash\necho BROKEN CHECK\nexit 1\n' >"$tmp/feat/scripts/verify"
stop_in() { jq -n --arg d "$tmp/feat" --argjson x "$1" '{hookEventName:"Stop",executionNum:0,terminationReason:"NO_TOOL_CALL",fullyIdle:true,continuationActive:false,conversationId:"c1",rootConversationId:"c1",cwd:$d,workspacePaths:[$d]} + $x'; }
stop() { stop_in "$1" | ag stop-verify | jq -r .decision; }
stops() { local n; for n in "$@"; do stop "$n"; done | paste -s -d ' ' -; }
check "antigravity stop: the message" yes "$(stop_in '{}' | ag stop-verify | jq -r .reason | grep -q 'BROKEN CHECK' && echo yes || echo no)"
on='{"executionNum":1,"continuationActive":true}'
check "antigravity stop: executionNum ends the loop" "continue continue continue allow" \
  "$(stops '{}' "$on" '{"executionNum":2,"continuationActive":true}' '{"executionNum":3,"continuationActive":true}')"
check "antigravity stop: the counter ends the loop when executionNum does not grow" "continue continue continue allow allow" "$(stops '{}' "$on" "$on" "$on" "$on")"
check "antigravity stop: a new turn starts again" continue "$(stop '{}')"
check "antigravity stop: without the flag, executionNum counts" "continue allow" "$(stops '{"continuationActive":null,"executionNum":2}' '{"continuationActive":null,"executionNum":3}')"
check "antigravity stop: no flag and no number -> silent" allow "$(stop '{"continuationActive":null,"executionNum":null}')"
for r in USER_CANCELED ERROR MAX_INVOCATIONS; do check "antigravity stop: $r -> silent" allow "$(stop "{\"terminationReason\":\"$r\"}")"; done
check "antigravity stop: a subagent -> silent" allow "$(stop '{"conversationId":"c9"}')"

# the repo copy wins
mkdir -p "$tmp/feat/.agents"
jq -n '{"jt-forge":{Stop:[{command:"x/hooks/run antigravity stop-verify"}]}}' >"$tmp/feat/.agents/hooks.json"
check "antigravity: a side hook of the machine yields to the repo copy" allow "$(stop '{}')"
check "antigravity: a guard never yields" deny "$(shell_in 'git push --force' | ag guard-shell | jq -r .decision)"
unset HARNESS_HOME

# ---------- lib/common.sh: env_get never runs code ----------
# shellcheck disable=SC2016
printf 'A=1\nB="two words"\nC=$(touch %s/pwned)\n' "$tmp" >"$tmp/test.env"
# shellcheck source=../core/hooks/lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$hooks/lib/common.sh"
check "env_get: plain value" 1 "$(env_get "$tmp/test.env" A x)"
check "env_get: quoted value" "two words" "$(env_get "$tmp/test.env" B x)"
check "env_get: missing key -> default" dflt "$(env_get "$tmp/test.env" Z dflt)"
env_get "$tmp/test.env" C x >/dev/null
check "env_get: does not run code" no "$([ -e "$tmp/pwned" ] && echo yes || echo no)"
check "env_get: missing file -> default" dflt "$(env_get "$tmp/none.env" A dflt)"

finish
