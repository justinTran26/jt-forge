# shellcheck shell=bash
# shellcheck disable=SC2034 # the hooks read the HOOK_* variables
# The agent-neutral hook API of jt-forge. common.sh sources this file. Do not run it.
# Specification: docs/SPEC.md section 5.
#
# A hook calls hook_begin first. Then it reads the HOOK_* variables, and answers with one emit_*
# function. Each emit_* function prints the answer in the format of the agent and exits.
# Nothing in this file names an agent. The facts about an agent are in lib/agent-<id>.sh:
#   AGENT_CAN_INJECT_PROMPT   1 when the prompt hook can add context, else 0
#   AGENT_REPO_WIRING         hook config of the agent in a repo (path relative to the repo)
#   AGENT_HOME_WIRING         hook config of the agent on the machine (path relative to $HOME)
#   agent_detect              succeed when the environment shows that this agent runs the hook
#   agent_runs_foreign_hooks  succeed when this agent runs the hook, and loads hooks of other agents
#   agent_parse               set the HOOK_* variables from hook_input
#   agent_decision, agent_context, agent_followup, agent_notice, agent_none, agent_prompt_ok
#                             print one answer (same arguments as the emit_* function)
#   agent_usage_filter        optional: print the jq program that counts the tokens of a transcript (usage.sh)
#   agent_fail_closed         optional, for an agent on which exit code 2 does not block: print a deny
#                             without jq. fail_closed calls it and then exits 0.

hook_lib=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
hook_kind="side"

# Set by agent_parse. Empty when the event has no such field.
HOOK_EVENT=""        # native event name
HOOK_COMMAND=""      # shell command
HOOK_CWD=""          # folder of the command
HOOK_FILE=""         # file path of the tool call
HOOK_FILES=""        # paths and glob patterns of a tool that reads many files, one per line
HOOK_PROMPT=""       # user prompt
HOOK_PROMPT_ID=""    # conversation of the prompt, for an agent that sends one prompt many times
HOOK_STATUS=""       # stop status: completed, or another word
HOOK_LOOP=0          # stop follow-ups so far in this turn
HOOK_STOP_ACTIVE=""  # true or false, for an agent that sends a flag and no loop count
HOOK_PROJECT_HINT="" # project folder before the git lookup
HOOK_SESSION="-"     # session ID, or "-"
HOOK_MODEL=""        # model name
HOOK_TRANSCRIPT=""   # path of the transcript of the session

# No agent may continue after this many follow-ups in one turn.
STOP_LIMIT=3

# ---------- start ----------

# hook_begin <guard|side>: read the input, load the agent, and apply the de-duplication rules.
hook_begin() {
  hook_kind="$1"
  # Load a known agent first: fail_closed needs its answer format.
  [ -z "${HARNESS_AGENT:-}" ] || load_agent
  command -v jq >/dev/null 2>&1 || cannot_run "jq is not installed. Install jq."
  read_input
  [ "$hook_kind" = "side" ] || check_input
  if [ -z "${HARNESS_AGENT:-}" ]; then
    HARNESS_AGENT=$(detect_agent)
    load_agent
  fi
  agent_parse
  [ "$hook_kind" = "side" ] || return 0
  is_primary_copy || emit_none
  # Count after the de-duplication. Else two copies of the hook count one stop twice.
  [ -z "$HOOK_STOP_ACTIVE" ] || HOOK_LOOP=$(stop_count "$HOOK_STOP_ACTIVE")
  return 0
}

# parse_event <event> <session> <model> <transcript>: set four variables for agent_parse. The arguments are
# jq paths. One jq call reads all four, because each process makes a guard slower.
parse_event() {
  local text
  text=$(jqr "[$1, $2, $3, $4] | map(strings // \"\" | split(\"\n\") | join(\" \")) | join(\"\n\")")
  {
    IFS= read -r HOOK_EVENT
    IFS= read -r HOOK_SESSION
    IFS= read -r HOOK_MODEL
    IFS= read -r HOOK_TRANSCRIPT
  } <<<"$text"
  [ -n "$HOOK_SESSION" ] || HOOK_SESSION="-"
}

# load_agent: source the file of HARNESS_AGENT.
load_agent() {
  case "$HARNESS_AGENT" in *[!a-z0-9-]*) cannot_run "bad agent name." ;; esac
  [ -f "$hook_lib/agent-$HARNESS_AGENT.sh" ] || cannot_run "unknown agent '$HARNESS_AGENT'."
  # shellcheck source=/dev/null
  . "$hook_lib/agent-$HARNESS_AGENT.sh"
}

# check_input: a guard must not say "allow" when it cannot read the question.
# After this point an unexpected exit code also blocks: agents let a call through on most other codes.
check_input() {
  # shellcheck disable=SC2154 # read_input in common.sh sets hook_input
  printf '%s' "$hook_input" | jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 ||
    cannot_run "the hook input is not a JSON object."
  trap 'case $? in 0 | 2) ;; *) exit 2 ;; esac' EXIT
}

# cannot_run <message>: a guard blocks. A side hook stays out of the way.
cannot_run() {
  [ "$hook_kind" = "side" ] || fail_closed "jt-forge guard cannot run: $1"
  exit 0
}

# detect_agent: find the agent when the hook was started without "run".
# The default is the only agent of version 0.5, so an old config keeps working.
detect_agent() {
  local f id
  for f in "$hook_lib"/agent-*.sh; do
    # shellcheck source=/dev/null
    if (. "$f" && agent_detect); then
      id="${f##*/agent-}"
      printf '%s' "${id%.sh}"
      return 0
    fi
  done
  printf 'grok'
}

# ---------- answers ----------

# emit_decision <allow|ask|deny> [user message] [agent message]
# When a refusal cannot be printed, fail closed.
emit_decision() {
  agent_decision "$1" "${2:-}" "${3:-}" || [ "$1" = "allow" ] || fail_closed "${2:-Blocked.}"
  [ "$1" = "allow" ] || usage_decision "$1" "${2:-}" # after the answer: the log must not change it
  exit 0
}
emit_context() { agent_context "$1"; exit 0; }   # add context for the agent
emit_followup() { agent_followup "$1"; exit 0; } # stop hook: send the agent back to work
emit_notice() { agent_notice "$1"; exit 0; }     # show a message to the user
emit_none() { agent_none; exit 0; }              # nothing to say
emit_prompt_ok() { agent_prompt_ok; exit 0; }    # let the user prompt through

# fail_closed <message>: block the call. The message goes to stderr.
# Exit code 2 blocks, except on an agent that has agent_fail_closed. There, a printed deny blocks.
fail_closed() {
  printf '%s\n' "$1" >&2
  if declare -F agent_fail_closed >/dev/null; then
    agent_fail_closed "$1"
    exit 0
  fi
  exit 2
}

# join_messages <user message> <agent message>: one reason text for agents that have one field.
join_messages() {
  if [ -n "$2" ]; then printf '%s %s' "$1" "$2"; else printf '%s' "$1"; fi
}

# ---------- stop counter ----------

# stop_count <true|false>: print the number of follow-ups so far in this turn.
# Some agents send only a flag: "this stop comes after a follow-up". false starts a new count.
# If the count cannot be saved, print the limit. An endless loop is worse than a missed check.
stop_count() {
  local f n
  if f=$(git -C "$(project_dir)" rev-parse --absolute-git-dir 2>/dev/null); then
    f="$f/harness-stop-$HARNESS_AGENT"
  else
    f="$(harness_home)/state/stop-$HARNESS_AGENT"
  fi
  if [ "$1" != "true" ]; then
    rm -f "$f" 2>/dev/null
    printf '0'
    return 0
  fi
  n=$(cat "$f" 2>/dev/null || true)
  case "$n" in "" | *[!0-9]*) n=0 ;; esac
  n=$((n + 1))
  { mkdir -p "$(dirname "$f")" && printf '%s\n' "$n" >"$f"; } 2>/dev/null || n=$STOP_LIMIT
  printf '%s' "$n"
}

# ---------- de-duplication (side hooks only) ----------

# is_primary_copy: succeed when no other copy of this hook does the work for the same event.
# A guard runs in each copy. It uses this only to write one usage record.
is_primary_copy() { ! repo_copy_wins && ! foreign_host_wins; }

# has_wiring <file> <agent>: succeed when a hook config calls the hooks of jt-forge for this agent.
has_wiring() { grep -qF "hooks/run $2" "$1" 2>/dev/null; }

# repo_copy_wins: an agent runs the hooks of the machine and of the repo together.
# Succeed when this is not the repo copy, and the repo has its own wiring for this agent.
# hint_dir: the agent reads its wiring there, also when the session moved into a worktree.
repo_copy_wins() {
  local top
  top=$(canon_path "$(hint_dir)")
  [ "$(canon_path "$top/.harness/hooks")" != "$(dirname "$hook_lib")" ] || return 1
  has_wiring "$top/$AGENT_REPO_WIRING" "$HARNESS_AGENT"
}

# foreign_host_wins: one agent can also load the hook config of another agent.
# Succeed when such a host runs this hook, and the host has its own wiring for jt-forge.
foreign_host_wins() {
  local top f id
  top=$(hint_dir)
  for f in "$hook_lib"/agent-*.sh; do
    id="${f##*/agent-}"
    id="${id%.sh}"
    [ "$id" != "$HARNESS_AGENT" ] || continue
    if (
      # shellcheck source=/dev/null
      . "$f"
      agent_runs_foreign_hooks || exit 1
      has_wiring "$top/$AGENT_REPO_WIRING" "$id" || has_wiring "${HOME:-}/$AGENT_HOME_WIRING" "$id"
    ); then return 0; fi
  done
  return 1
}
