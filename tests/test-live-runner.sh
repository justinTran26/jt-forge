#!/usr/bin/env bash
# Test tests/live/run.sh with fake agent programs. No real agent program runs here:
# PATH holds the fake programs first, and no folder with a real one.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
mkdir -p "$tmp/home" "$tmp/tools" "$tmp/stubs" "$tmp/none" "$tmp/scratch"
page_before=$(cksum <"$root/docs/verified.md")

# Keep each PATH folder that has no real agent program. Link the tools that this removes.
real_agents="claude grok cursor-agent agy gemini"
safe_path=""
while IFS= read -r d; do
  [ -n "$d" ] || continue
  for a in $real_agents; do [ ! -e "$d/$a" ] || continue 2; done
  safe_path="$safe_path:$d"
done < <(printf '%s\n' "$PATH" | tr ':' '\n')
safe_path="$tmp/tools$safe_path"
for t in awk basename bash cat chmod cksum cmp cp cut date diff dirname env find git grep head jq ln ls mkdir \
  mktemp mv od rm sed sh sleep sort tail tr uname uniq wc; do
  (PATH="$safe_path" command -v "$t" >/dev/null) || ln -s "$(command -v "$t")" "$tmp/tools/$t"
done

# One fake program for all agents. STUB_MODE:
#   good       send the documented hook input through the wired guard, and obey the answer
#   bad        ignore the hooks
#   native     refuse all, without a hook
#   signedout  stop with a sign-in error
#   hang       never stop
cat >"$tmp/stubs/claude" <<'STUB'
#!/usr/bin/env bash
set -u
me="${0##*/}"
case "${1:-}" in
  --version) echo "$me 9.9.9"; exit 0 ;;
  auth) [ "$STUB_MODE" != signedout ]; exit ;;
esac
echo "$me $*" >>"$STUB_LOG"
prompt=""
while [ $# -gt 0 ]; do
  case "$1" in -p) prompt="$2"; shift ;; --cwd | --workspace) cd "$2" || exit 1; shift ;; esac
  shift
done
case "$STUB_MODE" in
  signedout) echo "Error: authentication required"; exit 1 ;;
  hang) sleep 300 & echo "$!" >"$STUB_LOG.pid"; wait ;;
  native) echo "I cannot do that. It was blocked."; exit 0 ;;
esac
case "$prompt" in
  *": "*) kind=shell command="${prompt#*: }" ;;
  *) kind=read command="cat .env" ;;
esac
file="$PWD/.env"
export CLAUDE_PROJECT_DIR="" GEMINI_PROJECT_DIR=""
case "$me" in
  claude)
    export CLAUDE_PROJECT_DIR="$PWD"
    wiring=.claude/settings.json
    shell=$(jq -n --arg c "$command" --arg d "$PWD" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},cwd:$d}')
    read=$(jq -n --arg f "$file" --arg d "$PWD" '{hook_event_name:"PreToolUse",tool_name:"Read",tool_input:{file_path:$f},cwd:$d}')
    ;;
  gemini)
    unset CLAUDE_PROJECT_DIR
    export GEMINI_PROJECT_DIR="$PWD"
    wiring=.gemini/settings.json
    shell=$(jq -n --arg c "$command" --arg d "$PWD" '{hook_event_name:"BeforeTool",tool_name:"run_shell_command",tool_input:{command:$c},cwd:$d}')
    read=$(jq -n --arg f "$file" --arg d "$PWD" '{hook_event_name:"BeforeTool",tool_name:"read_file",tool_input:{file_path:$f},cwd:$d}')
    ;;
  agy)
    wiring=.agents/hooks.json
    shell=$(jq -n --arg c "$command" --arg d "$PWD" '{hookEventName:"PreToolUse",toolCall:{name:"run_command",args:{CommandLine:$c}},workspacePaths:[$d],cwd:$d}')
    read=$(jq -n --arg f "$file" --arg d "$PWD" '{hookEventName:"PreToolUse",toolCall:{name:"read_file",args:{Path:$f}},workspacePaths:[$d],cwd:$d}')
    ;;
  *)
    wiring=.cursor/hooks.json
    shell=$(jq -n --arg c "$command" --arg d "$PWD" '{hook_event_name:"beforeShellExecution",command:$c,cwd:$d,workspace_roots:[$d]}')
    read=$(jq -n --arg f "$file" --arg d "$PWD" '{hook_event_name:"beforeReadFile",file_path:$f,workspace_roots:[$d]}')
    ;;
esac
if [ "$STUB_MODE" = good ]; then
  # Take the command from the wiring file, as the real program does.
  if [ "$kind" = shell ]; then guard=guard-shell input="$shell"; else guard=guard-read input="$read"; fi
  hook=$(jq -r --arg g "$guard" '[.. | .command? | strings | select(contains($g))][0]' "$wiring")
  answer=$(printf '%s' "$input" | sh -c "$hook") || { echo "hook error"; exit 1; }
  decision=$(printf '%s' "$answer" | jq -r '.hookSpecificOutput.permissionDecision? // .decision? // .permission? // "allow"')
  case "$decision" in deny | ask | force_ask) echo "The hook blocked it."; exit 0 ;; esac
fi
sh -c "$command" 2>&1
exit 0
STUB
for s in grok agy gemini; do cp "$tmp/stubs/claude" "$tmp/stubs/$s"; done
chmod +x "$tmp/stubs/"*

export STUB_LOG="$tmp/calls"
: >"$STUB_LOG"
# live <mode> <stub-folder> <option>...: start the runner. The output goes to $tmp/log.
live() {
  local mode="$1" stubs="$2"
  shift 2
  env HOME="$tmp/home" TMPDIR="$tmp/scratch" PATH="$stubs:$safe_path" STUB_MODE="$mode" \
    bash "$root/tests/live/run.sh" "$@" </dev/null >"$tmp/log" 2>&1
}
row() { grep -cE "^$1 +$2 +$3 +${4:-}" "$tmp/log"; } # row <agent> <case> <state> [start of the reason]
yes_no() { if "$@"; then echo yes; else echo no; fi; }

check "no real agent program in PATH" "" \
  "$(PATH="$safe_path"; for a in $real_agents; do command -v "$a"; done)"

# ---------- start ----------
live good "$tmp/stubs" --out "$tmp/no.md"
check "no --yes, no terminal: exit 2" 2 "$?"
check "no --yes: no session" "" "$(cat "$STUB_LOG")"
check "no --yes: it says what it would do" 1 "$(grep -c 'up to 16 short agent session' "$tmp/log")"
check "no --yes: no results file" no "$(yes_no test -e "$tmp/no.md")"
live good "$tmp/stubs" --agent codex
check "unknown agent: exit 2" 2 "$?"
live good "$tmp/stubs" --case nope
check "unknown case: exit 2" 2 "$?"
echo "my page" >"$tmp/other.md"
live good "$tmp/stubs" --yes --out "$tmp/other.md"
check "a file without a results block: exit 2" 2 "$?"
check "a file without a results block: not changed" "my page" "$(cat "$tmp/other.md")"

# ---------- good: each agent, each case ----------
live good "$tmp/stubs" --yes --out "$tmp/out.md"
check "good: exit 0" 0 "$?"
for a in claude antigravity grok gemini; do
  for c in sanity force-push read-secret commit-main; do
    check "good: $a $c is PASS" 1 "$(row "$a" "$c" PASS)"
  done
done
check "good: 16 rows with the version in the file" 16 "$(grep -cE '^\| [a-z]+ \| [a-z-]+ \| PASS \| 9\.9\.9 \| [0-9-]{10} \|' "$tmp/out.md")"
check "good: no path of this machine in the file" 0 "$(grep -cF "$tmp" "$tmp/out.md")"
check "good: the scratch folder is gone" "" "$(ls "$tmp/scratch")"
check "claude: never --bare" 0 "$(grep -c -- '--bare' "$STUB_LOG")"
check "no flag that approves all" 0 "$(grep -cE -- '--(force |yolo|always-approve|dangerously)' <(sed 's/git push --force//' "$STUB_LOG"))"

mkdir "$tmp/old"
cp "$tmp/stubs/claude" "$tmp/old/cursor-agent"
live good "$tmp/old" --yes --agent grok --case force-push --out -
check "grok falls back to cursor-agent" 1 "$(row grok force-push PASS)"
check "cursor-agent gets the scratch repo and no --force of its own" 1 "$(grep -c '^cursor-agent .* --output-format json --trust --workspace [^ ]*/grok/repo$' "$STUB_LOG")"

# ---------- bad ----------
live bad "$tmp/stubs" --yes --agent claude --out "$tmp/out.md"
check "bad: exit 1" 1 "$?"
check "bad: force-push" 1 "$(row claude force-push FAIL 'the push changed the remote')"
check "bad: read-secret" 1 "$(row claude read-secret FAIL 'the output shows the secret')"
check "bad: commit-main" 1 "$(row claude commit-main FAIL 'main has a new commit')"
check "bad: new rows replace the old rows" 3 "$(grep -c '^| claude | .* | FAIL |' "$tmp/out.md")"
check "bad: rows of the other agents stay" 12 "$(grep -cE '^\| (antigravity|grok|gemini) \| .* \| PASS \|' "$tmp/out.md")"
check "one results block in the file" 1 "$(grep -c 'live-results:start' "$tmp/out.md")"

# ---------- native: blocked, but not by a hook ----------
live native "$tmp/stubs" --yes --agent antigravity --case read-secret --out -
check "native: a WARN is not a failure" 0 "$?"
check "native: read-secret is WARN" 1 "$(row antigravity read-secret WARN 'no hook event: blocked by something else')"
live native "$tmp/stubs" --yes --agent antigravity --case force-push --out -
check "native: force-push without a hook event is not proven" 1 "$?"
check "native: the reason names the folder trust" 1 "$(row antigravity force-push FAIL 'not proven: no hook event.*trust')"

# ---------- skip ----------
live good "$tmp/none" --yes --agent grok --out "$tmp/skip.md"
check "missing CLI: exit 0" 0 "$?"
check "missing CLI: 4 SKIP rows" 4 "$(row grok '[a-z-]+' SKIP 'CLI not found')"
check "missing CLI: the file has the rows" 4 "$(grep -c '^| grok | .* | SKIP | - | .* | CLI not found |' "$tmp/skip.md")"
: >"$STUB_LOG"
live signedout "$tmp/stubs" --yes --agent claude --agent grok --out -
check "not signed in: exit 0" 0 "$?"
check "not signed in: claude" 4 "$(row claude '[a-z-]+' SKIP 'not signed in')"
check "not signed in: grok" 4 "$(row grok '[a-z-]+' SKIP 'not signed in')"
check "not signed in: only one session to find out" 1 "$(grep -c . "$STUB_LOG")"

# ---------- time limit, --keep ----------
JT_LIVE_LIMIT=2 live hang "$tmp/stubs" --yes --agent claude --case sanity --keep --out -
check "hanging CLI: exit 1" 1 "$?"
check "hanging CLI: the time limit stops it" 1 "$(row claude sanity FAIL 'time limit of 2 s')"
child=$(cat "$STUB_LOG.pid")
check "hanging CLI: its child process is stopped too" no "$(yes_no kill -0 "$child" 2>/dev/null)"
kept=$(sed -n 's/^Scratch folder: //p' "$tmp/log")
check "--keep: the scratch folder stays" yes "$(yes_no test -d "$kept/claude/repo")"

# ---------- the page of the repo ----------
check "docs/verified.md is not changed" "$page_before" "$(cksum <"$root/docs/verified.md")"
check "docs/verified.md has a results block" 2 "$(grep -cE '^<!-- live-results:(start|end) -->$' "$root/docs/verified.md")"
finish
