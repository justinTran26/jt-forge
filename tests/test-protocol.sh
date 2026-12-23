#!/usr/bin/env bash
# Tests for the hook API (core/hooks/run and core/hooks/lib): output shapes per agent, input fields,
# agent detection, argument checks, fail closed, the stop counter, ASK_FALLBACK, de-duplication,
# prompt injection, and the policy files of version 0.5.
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
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
export HARNESS_HOME="$tmp/harness"
mkdir -p "$HOME" "$HARNESS_HOME" "$tmp/plain"
owner_email="owner@example.com"
yes_no() { if "$@"; then echo yes; else echo no; fi; }

mkrepo() { # mkrepo <dir> [branch]
  git init -q -b "${2:-work/topic}" "$1"
  git -C "$1" config user.name Owner
  git -C "$1" config user.email "$owner_email"
  git -C "$1" commit -q --allow-empty -m init
}

# api <agent> <input json> <function> [arguments]: load the API as a hook does, then call one function.
api() (
  export HARNESS_AGENT="$1"
  input="$2"
  shift 2
  # shellcheck source=../core/hooks/lib/common.sh
  # shellcheck source-path=SCRIPTDIR
  . "$hooks/lib/common.sh"
  cd "$tmp/plain" || exit 1
  hook_begin guard <<<"$input"
  "$@"
)
bytes() { wc -c | tr -d ' '; }
# var <agent> <input json> <variable>: print one HOOK_* variable after agent_parse.
var() { api "$1" "$2" eval "printf '%s' \"\$$3\""; }
# blocked <agent> <exit code> <stdout>: succeed when this answer of a guard blocks the call.
# Exit code 2 blocks, except on Antigravity. There, only a printed deny with exit code 0 blocks.
blocked() {
  case "$1" in
    antigravity) [ "$2" = 0 ] && [ "$(jq -r .decision <<<"$3" 2>/dev/null)" = deny ] ;;
    *) [ "$2" = 2 ] && [ -z "$3" ] ;;
  esac
}

# ---------- output shapes ----------
ev='{"hook_event_name":"SessionStart"}'
# claude
check "claude allow: no output" 0 "$(api claude "$ev" emit_decision allow | bytes)"
check "claude deny" '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"U A"}}' "$(api claude "$ev" emit_decision deny U A | jq -c .)"
check "claude deny without agent message" "U" "$(api claude "$ev" emit_decision deny U | jq -r .hookSpecificOutput.permissionDecisionReason)"
check "claude ask: the reason is the user message" '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"U"}}' "$(api claude "$ev" emit_decision ask U A | jq -c .)"
check "claude context" '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"T"}}' "$(api claude "$ev" emit_context T | jq -c .)"
check "claude followup" '{"decision":"block","reason":"T"}' "$(api claude "$ev" emit_followup T | jq -c .)"
check "claude notice: no stdout" 0 "$(api claude "$ev" emit_notice T 2>/dev/null | bytes)"
check "claude notice: text on stderr" T "$(api claude "$ev" emit_notice T 2>&1 >/dev/null)"
check "claude none: no output" 0 "$(api claude "$ev" emit_none | bytes)"
check "claude prompt ok: no output" 0 "$(api claude "$ev" emit_prompt_ok | bytes)"
# gemini
check "gemini allow" '{}' "$(api gemini "$ev" emit_decision allow | jq -c .)"
check "gemini deny" '{"decision":"deny","reason":"U A","systemMessage":"U"}' "$(api gemini "$ev" emit_decision deny U A | jq -c .)"
check "gemini context" '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"T"}}' "$(api gemini "$ev" emit_context T | jq -c .)"
check "gemini followup" '{"decision":"deny","reason":"T"}' "$(api gemini "$ev" emit_followup T | jq -c .)"
check "gemini notice" '{"systemMessage":"T"}' "$(api gemini "$ev" emit_notice T | jq -c .)"
check "gemini none" '{}' "$(api gemini "$ev" emit_none | jq -c .)"
check "gemini prompt ok" '{}' "$(api gemini "$ev" emit_prompt_ok | jq -c .)"
# grok
check "grok allow" '{"permission":"allow"}' "$(api grok "$ev" emit_decision allow | jq -c .)"
check "grok deny" '{"permission":"deny","user_message":"U","agent_message":"A"}' "$(api grok "$ev" emit_decision deny U A | jq -c .)"
check "grok ask" '{"permission":"ask","user_message":"U","agent_message":"A"}' "$(api grok "$ev" emit_decision ask U A | jq -c .)"
check "grok context" '{"additional_context":"T"}' "$(api grok "$ev" emit_context T | jq -c .)"
check "grok followup" '{"followup_message":"T"}' "$(api grok "$ev" emit_followup T | jq -c .)"
check "grok notice" '{"user_message":"T"}' "$(api grok "$ev" emit_notice T | jq -c .)"
check "grok none" '{}' "$(api grok "$ev" emit_none | jq -c .)"
check "grok prompt ok" '{"continue":true}' "$(api grok "$ev" emit_prompt_ok | jq -c .)"
# antigravity: PreToolUse and Stop need a decision
ag_pre='{"hookEventName":"PreToolUse","toolCall":{"name":"list_dir","args":{}}}'
ag_ev() { printf '{"hookEventName":"%s","toolCall":{"name":"x","args":{}},"result":"R","error":"%s"}' "$1" "${2:-}"; }
check "antigravity allow: neutral, not auto_approve" '{"decision":"allow"}' "$(api antigravity "$ag_pre" emit_decision allow)"
check "antigravity deny" '{"decision":"deny","reason":"U A"}' "$(api antigravity "$ag_pre" emit_decision deny U A)"
check "antigravity ask: force_ask, the reason is the user message" '{"decision":"force_ask","reason":"U"}' "$(api antigravity "$ag_pre" emit_decision ask U A)"
for e in SessionStart PreInvocation; do
  check "antigravity context: $e" '{"injectSteps":[{"systemMessage":{"systemMessage":"T"}}]}' "$(api antigravity "$(ag_ev "$e")" emit_context T)"
done
check "antigravity context: PostToolUse keeps the output" '{"overwriteResult":"R\n\nT"}' "$(api antigravity "$(ag_ev PostToolUse)" emit_context T)"
check "antigravity context: a failed tool keeps its output" '{}' "$(api antigravity "$(ag_ev PostToolUse bad)" emit_context T)"
check "antigravity followup" '{"decision":"continue","reason":"T"}' "$(api antigravity "$(ag_ev Stop)" emit_followup T)"
check "antigravity notice: text on stderr" T "$(api antigravity "$(ag_ev PostToolUse)" emit_notice T 2>&1 >/dev/null)"
for pair in 'PreToolUse:{"decision":"allow"}' 'Stop:{"decision":"allow"}' 'PostToolUse:{}' 'SessionStart:{}'; do
  check "antigravity none: ${pair%%:*}" "${pair#*:}" "$(api antigravity "$(ag_ev "${pair%%:*}")" emit_none)"
done
check "antigravity prompt ok" '{}' "$(api antigravity "$(ag_ev PreInvocation)" emit_prompt_ok)"
check "antigravity fail_closed: valid JSON for any text" 'a q x b' \
  "$(api antigravity "$ag_pre" fail_closed 'a "q" \x
b' 2>/dev/null | jq -r .reason)"
for a in claude antigravity gemini grok; do
  [ "$a" != antigravity ] || ev="$ag_pre"
  api "$a" "$ev" emit_decision deny U A >/dev/null
  check "$a deny: exit 0" 0 "$?"
  out=$(api "$a" "$ev" fail_closed MSG 2>/dev/null)
  check "$a fail_closed: blocks" yes "$(yes_no blocked "$a" "$?" "$out")"
  check "$a fail_closed: message on stderr" MSG "$(api "$a" "$ev" fail_closed MSG 2>&1 >/dev/null)"
  # shellcheck disable=SC2016 # literal text: it must not be expanded
  check "$a: special characters survive" yes "$(yes_no grep -qF 'a \"q\" $(x)\nb' <<<"$(api "$a" "$ev" emit_followup 'a "q" $(x)
b')")"
  ev='{"hook_event_name":"SessionStart"}'
done

# ---------- input fields ----------
tool='{"hook_event_name":"E","cwd":"/w","tool_input":{"command":"ls","file_path":"/w/a.ts"},"prompt":"hi"}'
for a in claude gemini; do
  check "$a input: fields" "E|ls|/w|/w/a.ts|hi|completed" \
    "$(var "$a" "$tool" HOOK_EVENT)|$(var "$a" "$tool" HOOK_COMMAND)|$(var "$a" "$tool" HOOK_CWD)|$(var "$a" "$tool" HOOK_FILE)|$(var "$a" "$tool" HOOK_PROMPT)|$(var "$a" "$tool" HOOK_STATUS)"
done
check "claude input: notebook_path" /w/n.ipynb "$(var claude '{"tool_input":{"notebook_path":"/w/n.ipynb"}}' HOOK_FILE)"
rel='{"cwd":"/w","tool_input":{"dir_path":"sub","file_path":"src/a.ts"}}'
check "gemini input: dir_path is relative to cwd" /w/sub "$(var gemini "$rel" HOOK_CWD)"
check "gemini input: file_path is relative to cwd" /w/src/a.ts "$(var gemini "$rel" HOOK_FILE)"
check "gemini input: absolute dir_path" /x "$(var gemini '{"cwd":"/w","tool_input":{"dir_path":"/x"}}' HOOK_CWD)"
check "gemini input: include is a list, as written" "a.ts src/*.pem" "$(var gemini '{"cwd":"/w","tool_input":{"include":["a.ts","src/*.pem"]}}' HOOK_FILES | paste -s -d ' ' -)"
check "gemini input: include leaves HOOK_FILE empty" "" "$(var gemini '{"cwd":"/w","tool_input":{"include":["a.ts"]}}' HOOK_FILE)"
for a in claude gemini grok; do
  check "$a input: one file leaves HOOK_FILES empty" "" "$(var "$a" "$tool" HOOK_FILES)"
done
check "grok input: command at the top" ls "$(var grok '{"command":"ls"}' HOOK_COMMAND)"
check "grok input: command in toolInput" ls "$(var grok '{"toolInput":{"command":"ls"}}' HOOK_COMMAND)"
check "grok input: tool_input as a JSON string" a.ts "$(var grok '{"tool_input":"{\"path\":\"a.ts\"}"}' HOOK_FILE)"
check "grok input: status and loop count" "aborted|2" "$(var grok '{"status":"aborted","loop_count":2}' HOOK_STATUS)|$(var grok '{"loop_count":2}' HOOK_LOOP)"
check "grok input: default status and loop count" "|0" "$(var grok '{}' HOOK_STATUS)|$(var grok '{}' HOOK_LOOP)"
ag='{"hookEventName":"E","cwd":"/w","workspacePaths":["/top","/two"],"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}},"lastUserInput":"hi","conversationId":"c"}'
check "antigravity input: command" "E|ls|/w|/top||" \
  "$(var antigravity "$ag" HOOK_EVENT)|$(var antigravity "$ag" HOOK_COMMAND)|$(var antigravity "$ag" HOOK_CWD)|$(var antigravity "$ag" HOOK_PROJECT_HINT)|$(var antigravity "$ag" HOOK_FILE)|$(var antigravity "$ag" HOOK_PROMPT)"
check "antigravity input: no workspace -> cwd" /w "$(var antigravity "$(jq 'del(.workspacePaths)' <<<"$ag")" HOOK_PROJECT_HINT)"
for pair in src/a.ts:/w/src/a.ts /x/a.ts:/x/a.ts; do
  check "antigravity input: Path ${pair%%:*}" "${pair#*:}" \
    "$(var antigravity "$(jq --arg p "${pair%%:*}" '.toolCall = {name:"read_file",args:{Path:$p}}' <<<"$ag")" HOOK_FILE)"
done
pre=$(jq '.hookEventName = "PreInvocation"' <<<"$ag")
check "antigravity input: prompt and its conversation" "hi|c" "$(var antigravity "$pre" HOOK_PROMPT)|$(var antigravity "$pre" HOOK_PROMPT_ID)"
sub=$(jq '.rootConversationId = "root"' <<<"$pre")
check "antigravity input: a subagent has no user prompt" "|subagent" "$(var antigravity "$sub" HOOK_PROMPT)|$(var antigravity "$sub" HOOK_STATUS)"

# ---------- agent detection without run ----------
det() { printf '{"cwd":"/","command":"gh pr merge 1","tool_input":{"command":"gh pr merge 1"}}' | env "$@" "$hooks/guard-shell.sh" | jq -r 'if .permission then "grok" elif .hookSpecificOutput then "claude" elif .decision then "gemini" else "?" end'; }
check "detect: nothing set -> grok" grok "$(det A=1)"
check "detect: CLAUDE_PROJECT_DIR -> claude" claude "$(det CLAUDE_PROJECT_DIR="$tmp")"
check "detect: GEMINI_PROJECT_DIR wins over its alias" gemini "$(det GEMINI_PROJECT_DIR="$tmp" CLAUDE_PROJECT_DIR="$tmp")"
check "detect: CLAUDE_PROJECT_DIR in Grok Build -> grok" grok "$(det CLAUDE_PROJECT_DIR="$tmp" CURSOR_VERSION=1)"
check "detect: HARNESS_AGENT wins" claude "$(det HARNESS_AGENT=claude GEMINI_PROJECT_DIR="$tmp")"
printf '{}' | HARNESS_AGENT=other "$hooks/guard-shell.sh" >/dev/null 2>&1
check "detect: unknown HARNESS_AGENT, guard -> exit 2" 2 "$?"
printf '{}' | HARNESS_AGENT=../x "$hooks/session-start.sh" >/dev/null 2>&1
check "detect: bad HARNESS_AGENT, side hook -> exit 0" 0 "$?"

# ---------- run: argument checks ----------
rc() { printf '{}' | "$run" "$@" >/dev/null 2>&1; echo $?; }
check "run: unknown agent, guard -> exit 2" 2 "$(rc nobody guard-shell)"
check "run: unknown agent, side hook -> exit 0" 0 "$(rc nobody session-start)"
check "run: unknown guard -> exit 2" 2 "$(rc claude guard-nothing)"
check "run: unknown guard, antigravity -> deny" yes "$(yes_no blocked antigravity 0 "$("$run" antigravity guard-nothing 2>/dev/null </dev/null)")"
check "run: unknown hook -> exit 0" 0 "$(rc claude nothing)"
check "run: path as a hook -> exit 0, not run" 0 "$(rc claude ../run)"
check "run: two agents in one argument -> exit 2" 2 "$(rc 'claude gemini' guard-read)"
check "run: no arguments -> exit 0" 0 "$(rc)"
check "run: says what is wrong" yes "$(yes_no grep -q "unknown agent 'nobody'" <<<"$("$run" nobody guard-shell 2>&1 </dev/null)")"

# ---------- bad input: guards block, side hooks stay silent ----------
for a in claude antigravity gemini grok; do
  for h in guard-shell guard-read; do
    for bad in '' 'nope' '[]' 'null' '{} {}' '{"command":'; do
      out=$(cd "$tmp" && printf '%s' "$bad" | "$run" "$a" "$h" 2>/dev/null)
      check "bad input '$bad': $a $h -> blocks" yes "$(yes_no blocked "$a" "$?" "$out")"
    done
  done
  (cd "$tmp" && printf 'nope' | "$run" "$a" remember-detect >/dev/null 2>&1)
  check "bad input: $a side hook -> exit 0" 0 "$?"
done
check "bad input: the guard says why" "jt-forge guard cannot run: the hook input is not a JSON object." \
  "$(cd "$tmp" && printf 'nope' | "$run" claude guard-shell 2>&1)"
check "bad input: antigravity says why" "jt-forge guard cannot run: the hook input is not a JSON object." \
  "$(cd "$tmp" && printf 'nope' | "$run" antigravity guard-shell 2>/dev/null | jq -r .reason)"
check "bad input: antigravity, a command without text -> deny" deny \
  "$(printf '{"toolCall":{"name":"run_command","args":{}}}' | "$run" antigravity guard-shell 2>/dev/null | jq -r .decision)"

# ---------- no jq: guards block, side hooks stay silent ----------
mkdir -p "$tmp/bin"
for c in bash git env cat dirname basename grep sed awk tail head tr cut date mkdir rm mv wc mktemp; do
  ln -s "$(command -v "$c")" "$tmp/bin/$c"
done
check "no jq: the test PATH has no jq" no "$(PATH="$tmp/bin" bash -c 'command -v jq >/dev/null && echo yes || echo no')"
export HARNESS_EXTRA_PATH="" # else "run" finds jq in a folder of this machine
for a in claude antigravity gemini grok; do
  for h in guard-shell guard-read tdd-guard quality-on-edit remember-detect stop-verify pre-compact-wip session-start; do
    out=$(PATH="$tmp/bin" "$run" "$a" "$h" 2>/dev/null <<<'{}')
    r=$?
    case "$h" in
      guard-*) check "no jq: $a $h -> blocks" yes "$(yes_no blocked "$a" "$r" "$out")" ;;
      *) check "no jq: $a $h -> exit 0, no stdout" "0:" "$r:$out" ;;
    esac
  done
done
check "no jq: the guard says why" yes "$(yes_no grep -q 'jq is not installed' <<<"$(PATH="$tmp/bin" "$run" claude guard-shell 2>&1 <<<'{}')")"
check "no jq: antigravity says why" "jt-forge guard cannot run: jq is not installed. Install jq." \
  "$(PATH="$tmp/bin" "$run" antigravity guard-shell 2>/dev/null <<<'{}' | jq -r .reason)"

# ---------- HARNESS_EXTRA_PATH: "run" finds jq when the PATH of the app is short ----------
mkdir -p "$tmp/extra dir" "$tmp/fake"
ln -s "$(command -v jq)" "$tmp/extra dir/jq"
extra() { # extra <HARNESS_EXTRA_PATH>: the decision of a guard that starts with a PATH without jq
  printf '{"cwd":"/","tool_input":{"command":"gh pr merge 1"}}' | (cd "$tmp" && HARNESS_EXTRA_PATH="$1" PATH="$tmp/bin" "$run" claude guard-shell 2>/dev/null) | jq -rs '.[0].hookSpecificOutput.permissionDecision // "none"'
}
check "extra path: empty -> jq is not found" none "$(extra "")"
check "extra path: jq is found, after a folder that does not exist" deny "$(extra "$tmp/none:$tmp/extra dir")"
check "extra path: a relative folder is ignored" none "$(extra "extra dir")"
printf '#!/bin/sh\nexit 1\n' >"$tmp/fake/jq"
chmod +x "$tmp/fake/jq"
check "extra path: the folder is last, so the PATH of the user wins" 2 \
  "$(printf '{}' | HARNESS_EXTRA_PATH="$tmp/extra dir" PATH="$tmp/fake:$tmp/bin" "$run" claude guard-shell >/dev/null 2>&1; echo $?)"
cp -R "$hooks" "$tmp/path"
# shellcheck disable=SC2016 # literal text
printf 'echo "$PATH"\n' >"$tmp/path/session-start.sh"
check "extra path: no folder is added twice" "$tmp/bin:$tmp/extra dir" \
  "$(HARNESS_EXTRA_PATH="$tmp/extra dir:$tmp/extra dir:$tmp/bin" PATH="$tmp/bin" "$tmp/path/run" claude session-start)"
unset HARNESS_EXTRA_PATH

mkdir -p "$tmp/broken"
cp "$hooks/run" "$hooks/guard-shell.sh" "$hooks/session-start.sh" "$tmp/broken/"
"$tmp/broken/run" claude guard-shell >/dev/null 2>&1 <<<'{}'
check "no lib folder: guard -> exit 2" 2 "$?"
check "no lib folder: antigravity guard -> deny" yes "$(yes_no blocked antigravity 0 "$("$tmp/broken/run" antigravity guard-shell 2>/dev/null <<<'{}')")"
"$tmp/broken/run" claude session-start >/dev/null 2>&1 <<<'{}'
check "no lib folder: side hook -> exit 0" 0 "$?"

# ---------- stop counter ----------
s="$tmp/stop"
mkrepo "$s"
mkdir -p "$s/scripts"
printf '#!/usr/bin/env bash\necho BROKEN\nexit 1\n' >"$s/scripts/verify"
chmod +x "$s/scripts/verify"
stop() { # stop <agent> <stop_hook_active>: print the decision, or "silent"
  printf '{"hook_event_name":"Stop","cwd":"%s","stop_hook_active":%s}' "$s" "$2" | "$run" "$1" stop-verify | jq -rs '.[0].decision // "silent"'
}
for pair in claude:block gemini:deny; do
  a="${pair%:*}"
  d="${pair#*:}"
  check "$a stop: 3 follow-ups, then silent" "$d $d $d silent silent" "$(stop "$a" false) $(stop "$a" true) $(stop "$a" true) $(stop "$a" true) $(stop "$a" true)"
  check "$a stop: a new turn resets the counter" "$d $d" "$(stop "$a" false) $(stop "$a" true)"
  check "$a stop: counter is in the git folder" 1 "$(cat "$s/.git/harness-stop-$a")"
done
grok_stop() { printf '{"status":"completed","loop_count":%s}' "$1" | CURSOR_PROJECT_DIR="$s" "$run" grok stop-verify | jq -r 'if .followup_message then "yes" else "no" end'; }
check "grok stop: loop_count 2 -> follow-up, 3 -> none" "yes no" "$(grok_stop 2) $(grok_stop 3)"
counter() { printf '{"cwd":"%s","stop_hook_active":%s}' "$1" "$2" | "$run" claude stop-verify >/dev/null; }
counter "$tmp/plain" true
counter "$tmp/plain" true
check "stop: outside a repo the counter is in HARNESS_HOME" 2 "$(cat "$HARNESS_HOME/state/stop-claude")"
counter "$tmp/plain" false
check "stop: false removes the counter" no "$(yes_no [ -e "$HARNESS_HOME/state/stop-claude" ])"
printf 'x' >"$tmp/file"
ag_stop() { # ag_stop <executionNum> <continuationActive>
  printf '{"hookEventName":"Stop","terminationReason":"NO_TOOL_CALL","cwd":"%s","workspacePaths":["%s"],"executionNum":%s,"continuationActive":%s}' "$s" "$s" "$1" "$2" | "$run" antigravity stop-verify | jq -r .decision
}
check "antigravity stop: 3 follow-ups, then silent" "continue continue continue allow" "$(ag_stop 0 false) $(ag_stop 1 true) $(ag_stop 2 true) $(ag_stop 3 true)"
check "antigravity stop: the counter file also ends the loop" "continue continue continue allow" "$(ag_stop 0 false) $(ag_stop 1 true) $(ag_stop 1 true) $(ag_stop 1 true)"
check "stop: counter cannot be saved -> limit" 3 "$(HARNESS_HOME="$tmp/file" api claude '{}' stop_count true)"

# ---------- ASK_FALLBACK (gemini) ----------
g="$tmp/ask"
mkrepo "$g"
mkdir -p "$g/.harness"
gem() { jq -n --arg c "$1" --arg d "$g" '{hook_event_name:"BeforeTool", cwd:$d, tool_input:{command:$c}}' | "$run" gemini guard-shell | jq -c .; }
out=$(gem "git push")
check "ASK_FALLBACK default: ask becomes deny" deny "$(jq -r .decision <<<"$out")"
check "ASK_FALLBACK default: the agent gives the command to the user" yes "$(yes_no grep -q 'exact command.*! prefix' <<<"$(jq -r .reason <<<"$out")")"
check "ASK_FALLBACK default: the user reads how to approve" yes "$(yes_no grep -q '! prefix' <<<"$(jq -r .systemMessage <<<"$out")")"
printf 'ASK_FALLBACK=native\n' >"$g/.harness/harness.env"
check "ASK_FALLBACK=native: no answer" '{}' "$(gem "git push")"
check "ASK_FALLBACK=native: a deny stays a deny" deny "$(gem "git push --force" | jq -r .decision)"
printf 'ASK_FALLBACK=typo\n' >"$g/.harness/harness.env"
check "ASK_FALLBACK=<unknown>: deny" deny "$(gem "git push" | jq -r .decision)"

# ---------- de-duplication 1: machine copy and repo copy ----------
cp -R "$hooks" "$HARNESS_HOME/hooks"
machine="$HARNESS_HOME/hooks/run"
p="$tmp/dedup"
mkrepo "$p"
mkdir -p "$p/.harness" "$p/.claude" "$p/.gemini" "$p/.cursor"
cp -R "$hooks" "$p/.harness/hooks"
wire() { # wire <file> <agent>: write a minimal hook config for one agent
  # shellcheck disable=SC2016 # literal text
  printf '{"hooks":{"X":[{"command":"\\"$DIR\\"/.harness/hooks/run %s session-start"}]}}\n' "$2" >"$1"
}
start() { # start <run file> <agent>: print "runs" or "defers"
  printf '{"hook_event_name":"SessionStart","cwd":"%s","workspace_roots":["%s"]}' "$p" "$p" | "$1" "$2" session-start | grep -q 'Git: branch' && echo runs || echo defers
}
for pair in claude:.claude/settings.json gemini:.gemini/settings.json grok:.cursor/hooks.json; do
  a="${pair%%:*}"
  f="$p/${pair#*:}"
  other=claude
  [ "$a" != claude ] || other=gemini
  check "dedup: $a, repo has no wiring -> machine copy runs" runs "$(start "$machine" "$a")"
  wire "$f" "$other"
  check "dedup: $a, repo wires another agent -> machine copy runs" runs "$(start "$machine" "$a")"
  wire "$f" "$a"
  check "dedup: $a, repo wires this agent -> machine copy defers" defers "$(start "$machine" "$a")"
  check "dedup: $a, the repo copy runs" runs "$(start "$p/.harness/hooks/run" "$a")"
  rm "$f"
done
ag_start() { printf '{"hookEventName":"SessionStart","cwd":"%s","workspacePaths":["%s"]}' "$p" "$p" | "$1" antigravity session-start | grep -q 'Git: branch' && echo runs || echo defers; }
mkdir -p "$p/.agents"
check "dedup: antigravity, repo has no wiring -> machine copy runs" runs "$(ag_start "$machine")"
jq '{"jt-forge": .hooks}' >"$p/.agents/hooks.json" <<<'{"hooks":{"Stop":[{"command":"x/.harness/hooks/run antigravity stop-verify"}]}}'
check "dedup: antigravity, repo wires this agent -> machine copy defers" defers "$(ag_start "$machine")"
check "dedup: antigravity, the repo copy runs" runs "$(ag_start "$p/.harness/hooks/run")"
rm "$p/.agents/hooks.json"
wire "$p/.claude/settings.json" claude
check "dedup: a guard never defers" deny "$(jq -n --arg d "$p" '{cwd:$d, tool_input:{command:"gh pr merge 1"}}' | "$machine" claude guard-shell | jq -r .hookSpecificOutput.permissionDecision)"
for r in "$machine" "$p/.harness/hooks/run"; do
  printf '{"cwd":"%s","stop_hook_active":true}' "$p" | "$r" claude stop-verify >/dev/null
done
check "dedup: two copies count one stop once" 1 "$(cat "$p/.git/harness-stop-claude")"
rm "$p/.claude/settings.json"

# ---------- de-duplication 2: Grok Build also loads the hooks of Claude Code ----------
wire "$p/.cursor/hooks.json" grok
check "foreign host: not in Grok Build -> claude hook runs" runs "$(start "$machine" claude)"
for v in CURSOR_VERSION CURSOR_PROJECT_DIR GROK_HOOK_EVENT GROK_SESSION_ID; do
  check "foreign host: $v is set, repo wires grok -> claude hook defers" defers "$(export "$v=$p"; start "$machine" claude)"
done
check "foreign host: the grok hook runs" runs "$(CURSOR_VERSION=1 start "$p/.harness/hooks/run" grok)"
check "foreign host: a guard never defers" deny "$(jq -n --arg d "$p" '{cwd:$d, tool_input:{command:"gh pr merge 1"}}' | CURSOR_VERSION=1 "$machine" claude guard-shell | jq -r .hookSpecificOutput.permissionDecision)"
rm "$p/.cursor/hooks.json"
check "foreign host: grok has no wiring -> claude hook runs" runs "$(CURSOR_VERSION=1 start "$machine" claude)"
mkdir -p "$HOME/.cursor"
wire "$HOME/.cursor/hooks.json" grok
check "foreign host: the machine wires grok -> claude hook defers" defers "$(CURSOR_VERSION=1 start "$machine" claude)"
rm "$HOME/.cursor/hooks.json"

# ---------- remember-detect: context at once, or a pending file ----------
m="$tmp/remember"
mkrepo "$m"
say() { jq -n --arg p "$2" --arg d "$m" '{hook_event_name:"PromptEvent", cwd:$d, workspace_roots:[$d], prompt:$p}' | "$run" "$1" remember-detect; }
for a in claude gemini; do
  out=$(say "$a" "Fix it. From now on, use pnpm.")
  check "$a remember: event name in the answer" PromptEvent "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")"
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$out")
  check "$a remember: quotes the rule" yes "$(yes_no grep -qx 'From now on, use pnpm.' <<<"$ctx")"
  check "$a remember: names the skill" yes "$(yes_no grep -q 'remember skill' <<<"$ctx")"
  check "$a remember: no pending file" no "$(yes_no [ -e "$m/.git/jt-forge-remember" ])"
done
check "claude remember: no rule -> no output" 0 "$(say claude "Fix the login page" | bytes)"
check "gemini remember: no rule -> {}" '{}' "$(say gemini "Fix the login page" | jq -c .)"
check "grok remember: answer is continue" '{"continue":true}' "$(say grok "From now on, use pnpm." | jq -c .)"
check "grok remember: pending file" "From now on, use pnpm." "$(cat "$m/.git/jt-forge-remember")"

# ---------- policy files: .harness first, then the 0.5 layout ----------
l="$tmp/legacy"
mkrepo "$l" main
mkdir -p "$l/.cursor"
printf 'PACKAGE_MANAGER_JS=pnpm\nBRANCH_PREFIX=team/\n' >"$l/.cursor/harness.env"
printf 'OWNER_EMAIL="new@example.com"\n' >"$l/.cursor/owner.env"
sh_reason() { jq -n --arg c "$1" --arg d "$l" '{cwd:$d, tool_input:{command:$c}}' | "$run" claude guard-shell | jq -rs '.[0].hookSpecificOutput.permissionDecisionReason // "allow"'; }
check "0.5 harness.env is read" yes "$(yes_no grep -q 'use pnpm, not npm' <<<"$(sh_reason "npm install")")"
check "0.5 harness.env: BRANCH_PREFIX in the hint" yes "$(yes_no grep -q 'git switch -c team/<topic>' <<<"$(sh_reason "git commit -m x")")"
git -C "$l" switch -q -c team/x
check "0.5 owner.env is read" yes "$(yes_no grep -q 'user.email new@example.com' <<<"$(sh_reason "git commit -m x")")"
echo note >"$l/.cursor/handoff.local.md"
note() { printf '{"hook_event_name":"SessionStart","cwd":"%s"}' "$l" | "$run" claude session-start | jq -r .hookSpecificOutput.additionalContext; }
check "0.5 handoff file is noted" yes "$(yes_no grep -q ' .cursor/handoff.local.md' <<<"$(note)")"
mkdir -p "$l/.harness"
printf 'PACKAGE_MANAGER_JS=npm\n' >"$l/.harness/harness.env"
printf 'OWNER_EMAIL="%s"\n' "$owner_email" >"$l/.harness/owner.env"
echo note >"$l/.harness/handoff.local.md"
check ".harness/harness.env wins" allow "$(sh_reason "npm install")"
check ".harness/owner.env wins" allow "$(sh_reason "git commit -m x")"
check ".harness/handoff.local.md wins" yes "$(yes_no grep -q ' .harness/handoff.local.md' <<<"$(note)")"

# ---------- the text of the guard answers ----------
while IFS='|' read -r command want; do
  check "message: $command" "$want" "$(sh_reason "$command")"
done <<'E'
git -c core.hooksPath=x status|Blocked: git config override. Do not override hooks or aliases on the command line.
git -c alias.p=push p|Blocked: git config override. Do not override hooks or aliases on the command line.
git -c user.email=x commit|Blocked: custom commit author. Do not set an author. Use the git identity that is configured in this repo.
gh api -X PUT repos/o/r/pulls/1/merge|Blocked: merge. Only the user merges pull requests.
gh api -X POST repos/o/r/issues|Agent wants to change GitHub through the API. Approve?
find . -name x -delete|Agent wants to delete files with find -delete. Approve?
echo $(echo $(echo $(echo $(ls))))|This command is too deeply nested to check. Approve?
E
check "message: a long command" "This command is too long to check. Approve?" "$(sh_reason "echo $(printf '%020001d' 0)")"

git -C "$l" switch -q main
for a in claude gemini; do
  out=$(jq -n --arg d "$l" '{cwd:$d, tool_input:{command:"git commit -m x"}}' | "$run" "$a" guard-shell)
  check "BRANCH_PREFIX empty: hint uses $a" yes "$(yes_no grep -q "git switch -c $a/<topic>" <<<"$out")"
done

finish
