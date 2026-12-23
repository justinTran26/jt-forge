#!/usr/bin/env bash
# Tests for the usage log (core/hooks/lib/usage.sh) and the report (core/bin/usage-report).
# The transcripts here are small fakes. The real formats are not documented. See docs/usage.md
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT
run="$root/core/hooks/run"
report="$root/core/bin/usage-report"

tmp=$(mktemp -d) && tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "${tmp:?}"' EXIT
export HOME="$tmp/home" HARNESS_HOME="$tmp/harness" GIT_CONFIG_GLOBAL="$tmp/gitconfig"
mkdir -p "$HOME" "$tmp/plain"
: >"$GIT_CONFIG_GLOBAL"
owner_email="owner@example.com"
yes_no() { if "$@"; then echo yes; else echo no; fi; }

mkrepo() { # mkrepo <dir>
  git init -q -b work/topic "$1"
  git -C "$1" config user.name Owner
  git -C "$1" config user.email "$owner_email"
  git -C "$1" commit -q --allow-empty -m init
  mkdir -p "$1/.harness" "$1/scripts"
  printf 'OWNER_NAME="Owner"\nOWNER_EMAIL="%s"\n' "$owner_email" >"$1/.harness/owner.env"
}
verify_exits() { # verify_exits <code>: the check script of the repo
  printf '#!/usr/bin/env bash\nexit %s\n' "$1" >"$r/scripts/verify"
  chmod +x "$r/scripts/verify"
}

# input <agent> <start|stop|compact|shell|read> <folder> [<command or path>]: the documented input
transcript=""
input() {
  jq -n --arg a "$1" --arg e "$2" --arg d "$3" --arg v "${4:-}" --arg t "$transcript" '
    def hooks($start; $stop; $compact; $tool): {start: $start, stop: $stop, compact: $compact, shell: $tool, read: $tool}[$e];
    if $a == "claude" then
      {hook_event_name: hooks("SessionStart"; "Stop"; "PreCompact"; "PreToolUse"), session_id: "s-claude", transcript_path: $t, cwd: $d, model: "claude-x"}
      + ({stop: {stop_hook_active: false}, shell: {tool_name: "Bash", tool_input: {command: $v}}, read: {tool_name: "Read", tool_input: {file_path: $v}}}[$e] // {})
    elif $a == "gemini" then
      {hook_event_name: hooks("SessionStart"; "AfterAgent"; "PreCompress"; "BeforeTool"), session_id: "s-gemini", transcript_path: $t, cwd: $d}
      + ({stop: {stop_hook_active: false}, shell: {tool_name: "run_shell_command", tool_input: {command: $v}}, read: {tool_name: "read_file", tool_input: {file_path: $v}}}[$e] // {})
    elif $a == "antigravity" then
      {hookEventName: hooks("SessionStart"; "Stop"; ""; "PreToolUse"), conversationId: "s-antigravity", rootConversationId: "s-antigravity", transcriptPath: $t, modelName: "gemini-x", cwd: $d, workspacePaths: [$d]}
      + ({stop: {terminationReason: "NO_TOOL_CALL", executionNum: 0, continuationActive: false}, shell: {toolCall: {name: "run_command", args: {CommandLine: $v}}}, read: {toolCall: {name: "read_file", args: {Path: $v}}}}[$e] // {})
    else
      {hook_event_name: hooks("sessionStart"; "stop"; "preCompact"; "beforeShellExecution"), conversation_id: "s-grok", transcript_path: $t, model: "grok-x", cwd: $d, workspace_roots: [$d]}
      + ({stop: {status: "completed", loop_count: 0}, shell: {command: $v}, read: {file_path: $v}}[$e] // {})
    end'
}
hook_of() { case "$1" in start) echo session-start ;; stop) echo stop-verify ;; compact) echo pre-compact-wip ;; shell) echo guard-shell ;; read) echo guard-read ;; esac; }
# fire <agent> <event> <folder> [<command or path>]: run the hook $run. The answer goes to $tmp/answer.
fire() { input "$@" | (cd "$tmp/plain" && "$run" "$1" "$(hook_of "$2")") >"$tmp/answer" 2>"$tmp/errors"; }
records() { if [ -f "$log" ]; then cut -f2- "$log" | tr '\t' ' ' | paste -s -d ';' -; fi; }
clear_log() { rm -f "$log" "$r/.git/jt-forge-events" "$r/.git/jt-forge-history"; }

r="$tmp/repo"
mkrepo "$r"
log="$r/.git/jt-forge-usage.tsv"

# ---------- one record for each kind, on each agent ----------
for a in claude antigravity gemini grok; do
  clear_log
  verify_exits 0
  fire "$a" start "$r"
  check "$a: start" "$a s-$a start -" "$(records)"
  check "$a: the line starts with the time" yes "$(yes_no grep -qE "^[0-9]{10}[[:space:]]${a}[[:space:]]" "$log")"
  clear_log
  fire "$a" stop "$r"
  check "$a: a turn that passes verify, and the commit follow-up" \
    "$a s-$a turn 0;$a s-$a verify pass;$a s-$a followup commit" "$(records)"
  clear_log
  verify_exits 1
  fire "$a" stop "$r"
  check "$a: a turn that fails verify" "$a s-$a turn 0;$a s-$a verify fail;$a s-$a followup verify" "$(records)"
  clear_log
  verify_exits 0
  fire "$a" shell "$r" "git push --force"
  check "$a: a denied command" "$a s-$a deny force-push" "$(records)"
  check "$a: the answer is still a deny" yes "$(yes_no grep -q '"deny"' "$tmp/answer")"
  clear_log
  fire "$a" shell "$r" "git push"
  check "$a: a question" "$a s-$a ask push" "$(records)"
  clear_log
  fire "$a" read "$r" "$r/.env"
  check "$a: a denied read" "$a s-$a deny secret-read" "$(records)"
  clear_log
  fire "$a" shell "$r" "git status"
  fire "$a" read "$r" "$r/README.md"
  check "$a: an allow writes nothing" "" "$(records)"
  if [ "$a" != antigravity ]; then # it has no event before a compaction
    clear_log
    fire "$a" compact "$r"
    check "$a: a work-in-progress commit" "$a s-$a wip commit" "$(records)"
    fire "$a" compact "$r"
    check "$a: no changes, no record" "$a s-$a wip commit" "$(records)"
    git -C "$r" reset -q --soft HEAD~1
    git -C "$r" reset -q
  fi
done
clear_log
fire claude stop "$r"
fire claude stop "$r"
rm -f "$r/scripts/verify"
git -C "$r" add -A
git -C "$r" commit -q -m "chore: save"
clear_log
fire claude stop "$r"
check "a clean repo: verify is none" "claude s-claude turn 0;claude s-claude verify none" "$(records)"
clear_log
printf '14:00 x\n' >"$r/.git/jt-forge-events"
fire claude stop "$r"
check "the compound follow-up" "claude s-claude turn 0;claude s-claude verify none;claude s-claude followup compound" "$(records)"
clear_log
echo "Always use tabs." >"$r/.git/jt-forge-remember"
fire grok stop "$r"
check "the remember follow-up" "grok s-grok turn 0;grok s-grok verify none;grok s-grok followup remember" "$(records)"
clear_log
input grok stop "$r" | jq '.loop_count = 3' | "$run" grok stop-verify >/dev/null
check "a stop at the limit" "grok s-grok turn 3;grok s-grok verify none" "$(records)"
clear_log
input grok stop "$r" | jq '.status = "aborted"' | "$run" grok stop-verify >/dev/null
check "a stop that the user caused" "grok s-grok turn 0;grok s-grok verify none" "$(records)"
clear_log
input antigravity stop "$r" | jq '.rootConversationId = "other"' | "$run" antigravity stop-verify >/dev/null
check "a subagent is not a turn" "" "$(records)"
input claude start "$r" | jq 'del(.session_id)' | "$run" claude session-start >/dev/null
input claude start "$r" | jq '.session_id = "a\tb\n/c d"' | "$run" claude session-start >/dev/null
check "a missing or strange session ID" "claude - start -;claude a_b__c_d start -" "$(records)"
clear_log

# Each message of the guards has a key.
# shellcheck disable=SC2016 # the commands are text for the guard
while IFS='|' read -r command want; do
  clear_log
  fire claude shell "$r" "$command"
  check "rule key: $command" "$want" "$(cut -f4,5 "$log" 2>/dev/null | tr '\t' ' ')"
done <<'EOF'
git commit --no-verify|deny no-verify
git commit --author=x|deny commit-author
git config core.hooksPath x|deny git-config
git add .env|deny secret-add
git push origin main|deny push-to-main
gh pr merge 1|deny merge
gh repo delete x|deny repo-delete
git -C $X commit|deny unknown-repo
rm -r src|deny recursive-rm
rm a.txt|ask rm
git reset --hard|ask destructive
printenv|ask print-env
gh api -X POST x|ask github-api
find . -delete|ask find-delete
scripts/propose-rule.sh|ask rule-pr
echo $(echo $(echo $(echo $(ls))))|ask too-deep
EOF
# "other" would hide a rule from the report.
known=$(cd "$root/core/hooks" && grep -hoE '(deny|ask) [0-9]+ "[^"$]*' guard-shell.sh | sed 's/^[a-z]* [0-9]* "//')
check "the messages of guard-shell were found" yes "$(yes_no [ "$(printf '%s\n' "$known" | grep -c .)" -ge 20 ])"
others=$(printf '%s\n' "$known" | (
  # shellcheck source=../core/hooks/lib/common.sh
  # shellcheck source-path=SCRIPTDIR
  . "$root/core/hooks/lib/common.sh"
  while IFS= read -r message; do
    [ -z "$message" ] || [ "$(usage_rule "$message")" != other ] || printf '%s\n' "$message"
  done
))
check "no message of guard-shell has the key other" "" "$others"

# ---------- privacy ----------
clear_log
fire claude shell "$r" "git push --force origin MARKERWORD"
fire claude shell "$r" "cat MARKERWORD/.env"
fire claude shell "$r" "rm MARKERWORD.txt"
fire claude read "$r" "$r/MARKERWORD/.env"
check "four answers, four records" 4 "$(grep -c . "$log")"
check "the log has no command text and no file name" no "$(yes_no grep -q MARKERWORD "$log")"
check "the log has no path" no "$(yes_no grep -q / "$log")"
check "only the user can read the log" -rw------- "$(find "$log" -exec ls -l {} \; | cut -c1-10)"

# ---------- USAGE_LOG=0 ----------
clear_log
printf 'USAGE_LOG=0\n' >"$r/.harness/harness.env"
transcript="$tmp/none"
for e in start stop; do fire claude "$e" "$r"; done
fire claude shell "$r" "git push --force"
check "USAGE_LOG=0: the guard still denies" yes "$(yes_no grep -q '"deny"' "$tmp/answer")"
check "USAGE_LOG=0: no log" no "$(yes_no test -e "$log")"
rm "$r/.harness/harness.env"
transcript=""

# ---------- outside a repo, and a log that cannot be written ----------
fire claude start "$tmp/plain"
fire claude shell "$tmp/plain" "git push --force"
check "outside a repo: the log of the machine" "start deny" "$(cut -f4 "$HARNESS_HOME/state/usage.tsv" | paste -s -d ' ' -)"
check "outside a repo: the report" 1 "$(cd "$tmp/plain" && "$report" --json | jq .denies.total)"
mkdir -p "$log"
fire claude shell "$r" "git push --force"
check "a log that cannot be written: exit 0, a deny, no message" "0 yes 0" "$? $(yes_no grep -q '"deny"' "$tmp/answer") $(wc -c <"$tmp/errors" | tr -d ' ')"
fire claude stop "$r"
check "a log that cannot be written: the stop hook runs" 0 "$?"
rmdir "$log"

# ---------- 5000 lines at most ----------
awk 'BEGIN { for (i = 1; i <= 4999; i++) printf "%d\tclaude\told\tturn\t0\n", i }' >"$log"
fire claude start "$r"
check "limit: 5000 lines stay" 5000 "$(grep -c . "$log")"
fire claude start "$r"
check "limit: line 5001 removes the oldest 1000" "4001 1001 start" \
  "$(grep -c . "$log") $(head -n 1 "$log" | cut -f1) $(tail -n 1 "$log" | cut -f4)"
check "limit: no other file is left" "$log" "$(printf '%s\n' "$log"*)"
clear_log

# ---------- two copies of a hook, or two agents in one host: one record ----------
cp -R "$root/core/hooks" "$HARNESS_HOME/hooks"
cp -R "$root/core/hooks" "$r/.harness/hooks"
mkdir -p "$r/.claude" "$r/.agents" "$r/.gemini" "$r/.cursor"
both() { # both <agent> <event> <folder> [<value>]: the machine copy and the repo copy run, as in the agent
  local run
  for run in "$HARNESS_HOME/hooks/run" "$r/.harness/hooks/run"; do fire "$@"; done
}
for pair in claude:.claude/settings.json antigravity:.agents/hooks.json gemini:.gemini/settings.json grok:.cursor/hooks.json; do
  a="${pair%%:*}"
  f="$r/${pair#*:}"
  printf '{"command":"x/.harness/hooks/run %s guard-shell"}\n' "$a" >"$f"
  clear_log
  both "$a" start "$r"
  both "$a" shell "$r" "git push --force"
  both "$a" read "$r" "$r/.env"
  rm -f "$r/.git/jt-forge-events"
  both "$a" stop "$r"
  check "$a: two copies, one record for each event" "start;deny force-push;deny secret-read;turn;verify" \
    "$(cut -f4,5 "$log" | sed -e 's/	[-0-9]*$//' -e 's/	none$//' -e 's/	pass$//' -e '/^followup/d' | tr '\t' ' ' | paste -s -d ';' -)"
  rm "$f"
done
printf '{"command":"x/.harness/hooks/run grok guard-shell"}\n' >"$r/.cursor/hooks.json"
clear_log
(
  export CURSOR_VERSION=1
  run="$r/.harness/hooks/run"
  fire claude shell "$r" "git push --force"
  fire grok shell "$r" "git push --force"
)
check "Grok Build also runs the Claude Code hooks: one record" "grok s-grok deny force-push" "$(records)"
rm -r "$r/.cursor" "$r/.harness/hooks"
clear_log

# ---------- tokens ----------
t="$tmp/t.jsonl"
claude_line() { # claude_line <id> <input> <output> <cache read> <cache write> [<model>]
  jq -cn --arg i "$1" --argjson n "[$2,$3,$4,$5]" --arg m "${6:-claude-y}" '{type:"assistant",sessionId:"s",message:{id:$i,model:$m,role:"assistant",
    content:[{type:"text",text:"SECRETTEXT \"usage\""}],usage:{input_tokens:$n[0],output_tokens:$n[1],cache_read_input_tokens:$n[2],cache_creation_input_tokens:$n[3]}}}'
}
ag_line() { jq -cn --argjson n "[$1,$2,$3]" '{type:"PLANNER_RESPONSE",step_index:1,content:"SECRETTEXT",model:"gemini-y",input_tokens:$n[0],output_tokens:$n[1],cache_read_tokens:$n[2]}'; }
tokens_of() { # tokens_of <agent>: the tokens and transcript records after one stop
  clear_log
  transcript="$t"
  fire "$1" stop "$r" || echo "exit $?"
  transcript=""
  awk -F '\t' '$4 == "tokens" || $4 == "transcript" { print $4, $5, $6 }' "$log"
}
{
  jq -cn '{type:"user",message:{content:"SECRETTEXT"}}'
  claude_line m1 10 1 100 5
  claude_line m1 10 20 100 5 # the same message again: only this line counts
  claude_line m2 1 2 3 4
  claude_line m3 0 0 0 0 '<synthetic>'
} >"$t"
check "claude: each message counts once" "tokens 11,22,103,9 claude-y" "$(tokens_of claude)"
check "the log has no text of the transcript" no "$(yes_no grep -q SECRETTEXT "$log")"
{ jq -cn '{type:"USER_INPUT",content:"input_tokens"}'; ag_line 10 2 5; ag_line 20 3 0; } >"$tmp/ag"
cp "$tmp/ag" "$t"
check "antigravity: the sum of the lines, no cache write" "tokens 30,5,5,- gemini-y" "$(tokens_of antigravity)"
for a in gemini grok; do check "$a: the format is not known, so no record" "" "$(tokens_of "$a")"; done
{ claude_line m1 1 2 3 4; claude_line m2 1 2 3 4 | cut -c1-200; } >"$t"
check "claude: a last line that is not complete does not count" "tokens 1,2,3,4 claude-y" "$(tokens_of claude)"
{ claude_line m1 1 2 3 4; echo '{"usage": broken'; claude_line m2 1 2 3 4; } >"$t"
check "claude: a broken line in the middle -> no record" "" "$(tokens_of claude)"
{ claude_line m1 1 2 3 4; claude_line m2 1 2 3 4 | jq -c 'del(.message.usage.output_tokens)'; } >"$t"
check "claude: a missing field -> no record" "" "$(tokens_of claude)"
claude_line m1 1 2 3 4 | jq -c 'del(.message.id)' >"$t"
check "claude: no message ID -> no record" "" "$(tokens_of claude)"
claude_line m1 1 2 3 4 | jq -c '.message.usage.input_tokens = "1"' >"$t"
check "claude: a text for a number -> no record" "" "$(tokens_of claude)"
{ ag_line 1 2 3; ag_line 1 2 3 | jq -c 'del(.cache_read_tokens)'; } >"$t"
check "antigravity: a missing field -> no record" "" "$(tokens_of antigravity)"
for bad in "" "no json" "[1,2]" '{"type":"assistant"}'; do
  printf '%s\n' "$bad" >"$t"
  check "a transcript with '$bad' -> no record" " " "$(tokens_of claude) $(tokens_of antigravity)"
done
rm "$t"
check "no transcript -> no record" "" "$(tokens_of claude)"
mkdir "$t"
check "the transcript is a folder -> no record" "" "$(tokens_of claude)"
rmdir "$t"

# ---------- a transcript that is too large for the hook ----------
{ claude_line m1 1000 2000 3000 4000; awk 'BEGIN { for (i = 0; i < 8500; i++) { printf "{\"type\":\"user\",\"x\":\""; for (j = 0; j < 100; j++) printf "0123456789"; print "\"}" } }'; } >"$t"
check "large transcript: its path is the record" "transcript $t " "$(tokens_of claude)"
out=$("$report" --repo "$r")
check "large transcript: the report counts it" yes "$(yes_no grep -qE '^claude +1 +1 +1,000 +2,000 +3,000 +4,000 +0$' <<<"$out")"
check "the report shows no path and no session ID" no "$(yes_no grep -qE "$tmp|s-claude" <<<"$out")"
check "large transcript: the count is saved" "tokens 1000,2000,3000,4000 claude-y" "$(tail -n 1 "$log" | cut -f4- | tr '\t' ' ')"
check "large transcript: saved with the time of the note" "$(awk -F '\t' '$4 == "transcript" { print $1 }' "$log")" "$(tail -n 1 "$log" | cut -f1)"
lines=$(grep -c . "$log")
"$report" --repo "$r" >/dev/null
check "large transcript: counted only once" "$lines" "$(grep -c . "$log")"
tokens_of claude >/dev/null
rm "$t"
check "large transcript that is gone: unknown" 1 "$("$report" --repo "$r" --json | jq .tokens.unknown_sessions)"

# ---------- the report ----------
now=$(date +%s)
old=$((now - 20 * 86400))
row() { local IFS=$'\t'; printf '%s\n' "$*"; }
{
  row "$old" claude A start -
  row "$old" claude A turn 0
  row "$old" claude A verify fail
  row "$old" claude A followup verify
  row "$old" claude A turn 1
  row "$old" claude A verify pass
  row "$old" claude A tokens 5,5,5,5 m
  row "$old" claude A tokens 100,200,300,400 m
  row "$now" claude B start -
  row "$now" claude B turn 0
  row "$now" claude B verify pass
  row "$now" claude B followup commit
  row "$now" claude B turn 0
  row "$now" claude B verify none
  row "$now" claude B wip commit
  row "$now" claude B tokens 1,2,3,4 m
  row "$now" antigravity A start -
  row "$now" antigravity A turn 0
  row "$now" antigravity A tokens 10,20,30,- m
  row "$now" antigravity SUB deny merge
  row "$now" gemini D start -
  for k in a a a b b c d e f; do row "$now" claude B deny "$k"; done
  row "$now" claude B ask push
  echo "a line that is not a record"
} >"$log"
get() { "$report" --repo "$r" --json "${@:2}" | jq -c "$1"; }
check "report: sessions and turns" "[4,4,1]" "$(get '[.sessions, .turns, .turns_per_session]')"
check "report: the last total of each session counts" '{"input":111,"output":222,"cache_read":333,"cache_write":404,"unknown_sessions":1}' "$(get .tokens)"
check "report: each agent" '[["antigravity",1,1,10,null,0],["claude",2,3,101,404,0],["gemini",1,0,null,null,1]]' \
  "$(get '[.agents[] | [.agent, .sessions, .turns, .tokens.input, .tokens.cache_write, .tokens.unknown_sessions]]')"
check "report: verify" '[2,1,2,0.5]' "$(get '.verify | [.pass, .fail, .sessions_checked, .first_pass_rate]')"
check "report: the pass rate" 67 "$(get '.verify.pass_rate * 100 | round')"
check "report: follow-ups" '{"total":2,"per_turn":0.5,"by_kind":{"commit":1,"verify":1}}' "$(get .followups)"
check "report: the five most frequent rules" '[10,[["a",3],["b",2],["c",1],["d",1],["e",1]]]' "$(get '.denies | [.total, [.top[] | [.rule, .count]]]')"
check "report: questions and WIP commits" '[1,1]' "$(get '[.asks.total, .wip_commits]')"
check "report --days: only the new sessions" '[7,3,1,1]' "$(get '[.days, .sessions, .verify.pass, .verify.first_pass_rate]' --days 7)"
out=$("$report" --repo "$r")
while IFS= read -r want; do
  check "report text: $want" yes "$(yes_no grep -qE "$want" <<<"$out")"
done <<'EOF'
^AGENT +SESSIONS +TURNS +INPUT +OUTPUT +CACHE READ +CACHE WRITE +UNKNOWN$
^antigravity +1 +1 +10 +20 +30 +- +0$
^gemini +1 +0 +- +- +- +- +1$
^total +4 +4 +111 +222 +333 +404 +1$
^Turns per session: +1$
^Verify runs that passed: +67% \(2 of 3\)$
^First verify passed: +50% of 2 session
^Follow-ups per turn: +0.5 \(commit 1, verify 1\)$
^Denied by a guard: +10 \(a 3, b 2, c 1, d 1, e 1\)$
^Asked by a guard: +1 \(push 1\)$
^Work-in-progress commits: +1$
EOF
rm "$log"
check "report: no log" yes "$(yes_no grep -q 'No records' <<<"$("$report" --repo "$r")")"
check "report --json: no log" '[0,null,null,0]' "$(get '[.sessions, .turns_per_session, .tokens.input, .denies.total]')"
for bad in "--nope" "--repo" "--repo $tmp/none" "--days" "--days x" "--days 0"; do
  # shellcheck disable=SC2086 # two arguments
  "$report" $bad >/dev/null 2>&1
  check "report $bad: exit 2" 2 "$?"
done
check "report --help" yes "$(yes_no grep -q '^# Usage: usage-report' <<<"$("$report" --help)")"

# ---------- installed copies, and worktrees ----------
"$root/scripts/apply.sh" --agent claude --owner-github scratchowner "$tmp/repo" >/dev/null 2>&1
check "repo: scripts/usage-report runs" 0 "$(cd "$r" && scripts/usage-report --json | jq .sessions)"
mkdir -p "$HARNESS_HOME/bin"
cp "$report" "$HARNESS_HOME/bin/usage-report"
check "machine: usage-report runs" 0 "$("$HARNESS_HOME/bin/usage-report" --repo "$r" --json | jq .sessions)"
cp "$report" "$tmp/plain/usage-report"
"$tmp/plain/usage-report" >/dev/null 2>&1
check "without the hooks: exit 1" 1 "$?"
git -C "$r" worktree add -q -b feat/side "$tmp/side tree" >/dev/null 2>&1
clear_log
run="$r/.harness/hooks/run"
fire claude start "$r"
mkdir -p "$tmp/side tree/sub"
fire claude shell "$tmp/side tree" "git push --force"
fire claude read "$tmp/side tree/sub" "$tmp/side tree/sub/.env"
check "worktrees share one log" "start - deny force-push deny secret-read" "$(cut -f4,5 "$log" | tr '\t' ' ' | paste -s -d ' ' -)"
check "worktrees: the report is the same in each" "$(get .)" "$(cd "$tmp/side tree/sub" && "$report" --json | jq -c .)"

finish
