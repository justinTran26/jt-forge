# shellcheck shell=bash
# shellcheck disable=SC2154 # protocol.sh sets hook_lib
# The usage log: how each session went. common.sh sources this file, for the hooks and for
# core/bin/usage-report. Do not run it. For people: docs/usage.md
#
# One line for each record, with tabs: <epoch seconds> <agent> <session> <kind> <value> [<extra>]
# The log never holds the text of a command or prompt, file content, or a path. One exception: the
# kind "transcript" holds the path of the transcript, so that the report can count the tokens later.
# Nothing here may stop a hook: each error is ignored, and nothing goes to stdout or stderr.
# An agent file can define agent_usage_filter: it prints the jq program that counts the tokens of a
# transcript. The input is raw lines (jq -Rn). The output is <input>,<output>,<cache read>,<cache write>,
# a tab, and the model. "-" is a number that the format does not have. No output: the count is not known.

USAGE_MAX_LINES=5000        # at this size, the oldest lines go
USAGE_DROP_LINES=1000
USAGE_MAX_BYTES=8388608     # a larger transcript is for the report, not for a hook
usage_tab=$'\t'
usage_state=""              # on or off, after the first look
usage_log=""

# usage_path <folder>: print the path of the log. All worktrees of a repo share one log.
usage_path() {
  local dir
  if dir=$(git_common_dir "$1"); then
    printf '%s/jt-forge-usage.tsv' "$dir"
  else
    printf '%s/state/usage.tsv' "$(harness_home)"
  fi
}

# usage_append <log> <line>: add a line. Only the user can read the file.
usage_append() (
  umask 077
  mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" >>"$1" || exit 0
  [ "$(wc -l <"$1")" -gt "$USAGE_MAX_LINES" ] || exit 0
  tail -n "+$((USAGE_DROP_LINES + 1))" "$1" >"$1.$$" && mv "$1.$$" "$1"
) >/dev/null 2>&1

# usage_on: succeed when the policy of the repo allows the log (USAGE_LOG=1).
usage_on() {
  local top
  if [ -z "$usage_state" ]; then
    top=$(project_dir)
    usage_state=off
    [ "$(policy_get "$top" USAGE_LOG 1)" != 1 ] || usage_state=on
    usage_log=$(usage_path "$top")
  fi
  [ "$usage_state" = on ]
}

# usage_record <kind> <value> [<extra>]: add one record. The caller makes sure that this copy of the
# hook is the primary one (is_primary_copy in protocol.sh). Side hooks are, after hook_begin.
usage_record() {
  local line
  usage_on || return 0
  line="$(date +%s)$usage_tab${HARNESS_AGENT:--}$usage_tab${HOOK_SESSION//[!A-Za-z0-9._-]/_}"
  line="$line$usage_tab$1$usage_tab${2//[[:cntrl:]]/ }"
  [ -z "${3:-}" ] || line="$line$usage_tab${3//[!A-Za-z0-9._:\/-]/_}"
  usage_append "$usage_log" "$line"
  return 0
} >/dev/null 2>&1

# usage_decision <ask|deny> <user message>: record an answer of a guard. Both copies of a guard run,
# so only the primary copy records.
usage_decision() {
  usage_on && is_primary_copy || return 0
  usage_record "$1" "$(usage_rule "$2")"
} >/dev/null 2>&1

# usage_rule <user message>: print a short key for the rule. A message can contain a name, so the text
# itself never goes into the log.
usage_rule() {
  case "$1" in
    "Blocked: --no-verify."*) echo no-verify ;;
    "Blocked: custom commit author."*) echo commit-author ;;
    "Blocked: git identity"*) echo commit-identity ;;
    "Blocked: git config override."*) echo git-config ;;
    "Blocked: reading a secret file."* | "Blocked: the agent tried to read a secret file"*) echo secret-read ;;
    "Blocked: adding a secret file"*) echo secret-add ;;
    "Blocked: force push"*) echo force-push ;;
    "Blocked: push to main."*) echo push-to-main ;;
    "Blocked: commit on main."*) echo commit-on-main ;;
    "Blocked: merge."*) echo merge ;;
    "Blocked: repo delete."*) echo repo-delete ;;
    "Blocked: cannot check the target repo."*) echo unknown-repo ;;
    "Blocked: recursive rm."*) echo recursive-rm ;;
    "Blocked: use "*) echo package-manager ;;
    "TDD guard:"*) echo test-first ;;
    "Agent wants to push"*) echo push ;;
    "Agent wants to open a rule PR"*) echo rule-pr ;;
    "Agent wants to change GitHub"*) echo github-api ;;
    "Agent wants to delete a file with rm."*) echo rm ;;
    "Agent wants to delete files with find"*) echo find-delete ;;
    "Destructive command."*) echo destructive ;;
    "This prints every environment variable."*) echo print-env ;;
    "This command is too long"*) echo too-long ;;
    "This command is too deeply nested"*) echo too-deep ;;
    *) echo other ;;
  esac
}

# usage_tokens <agent> <transcript> <seconds>: print the totals of the session as agent_usage_filter does.
# Return 124 when the time is over, and 1 when the count is not known.
usage_tokens() {
  local filter out text rc
  filter=$(
    unset -f agent_usage_filter
    # shellcheck source=/dev/null
    . "$hook_lib/agent-$1.sh" && declare -F agent_usage_filter >/dev/null && agent_usage_filter
  ) || return 1
  out=$(mktemp) || return 1
  run_timeout "$3" "$out" jq -Rrn "$filter" "$2"
  rc=$?
  text=$(cat "$out")
  rm -f "$out"
  [ "$rc" -eq 0 ] || return "$rc"
  [[ "$text" =~ ^[0-9]+,[0-9]+,[0-9]+,([0-9]+|-)"$usage_tab"[^[:cntrl:]]*$ ]] || return 1
  printf '%s' "$text"
} 2>/dev/null

# usage_record_tokens: record the tokens of the session so far. For a transcript that takes too long,
# record its path. An agent without agent_usage_filter gets no record.
usage_record_tokens() {
  local size totals model
  declare -F agent_usage_filter && [ -n "$HOOK_TRANSCRIPT" ] && [ -f "$HOOK_TRANSCRIPT" ] && [ -r "$HOOK_TRANSCRIPT" ] || return 0
  usage_on || return 0
  size=$(wc -c <"$HOOK_TRANSCRIPT")
  if [ "$size" -le "$USAGE_MAX_BYTES" ]; then
    totals=$(usage_tokens "$HARNESS_AGENT" "$HOOK_TRANSCRIPT" 2)
    case $? in
      0)
        model="${totals#*"$usage_tab"}"
        usage_record tokens "${totals%%"$usage_tab"*}" "${model:-${HOOK_MODEL:--}}"
        return 0
        ;;
      124) ;;
      *) return 0 ;;
    esac
  fi
  usage_record transcript "$HOOK_TRANSCRIPT"
} >/dev/null 2>&1
