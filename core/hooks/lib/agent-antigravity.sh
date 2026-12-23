# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154 # shared with protocol.sh, common.sh, and the hooks
# Google Antigravity: read the hook input and print the hook output. protocol.sh sources this file.
# Input:  camelCase JSON: .hookEventName, .cwd, .workspacePaths, .conversationId, .rootConversationId,
#         .transcriptPath, .modelName, .toolCall.{name,args}, .result, .error, .lastUserInput, .executionNum, .continuationActive.
#         No environment variable is documented for hooks of a repo or of the machine.
# Output: JSON only, with exit code 0. A non-zero exit code does NOT block: the app logs it and goes on.
#         So a guard that cannot run must print a deny (agent_fail_closed below). core/hooks/run covers a guard that crashes.
# Source: https://antigravity.google/docs/hooks , https://antigravity.google/changelog

AGENT_CAN_INJECT_PROMPT=1
AGENT_REPO_WIRING=".agents/hooks.json"
AGENT_HOME_WIRING=".gemini/config/hooks.json"

# No documented variable shows this agent. Its wiring always uses "run", which sets HARNESS_AGENT.
agent_detect() { return 1; }
agent_runs_foreign_hooks() { return 1; }

# from_cwd <path>: make a path absolute.
from_cwd() {
  case "$1" in
    "" | /*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$HOOK_CWD" "$1" ;;
  esac
}

agent_parse() {
  local tool conversation root_conversation
  parse_event .hookEventName .conversationId .modelName .transcriptPath
  HOOK_CWD=$(jqr '.cwd // empty')
  HOOK_PROJECT_HINT=$(jqr '.workspacePaths[0]? // empty')
  [ -n "$HOOK_PROJECT_HINT" ] || HOOK_PROJECT_HINT="$HOOK_CWD"
  tool=$(jqr '.toolCall.name // empty')
  case "$tool" in
    run_command) HOOK_COMMAND=$(jqr '.toolCall.args.CommandLine | strings') ;;
    # Text for a running task. The task can be a shell, so the guard reads it as a command.
    manage_task) HOOK_COMMAND=$(jqr '.toolCall.args.Input | strings') ;;
  esac
  HOOK_FILE=$(from_cwd "$(jqr '.toolCall.args.Path? | strings')")
  if [ "$hook_kind" = "guard" ]; then check_guard_input "$tool"; fi

  conversation=$(jqr '.conversationId // empty')
  root_conversation=$(jqr '.rootConversationId // empty')
  if [ -n "$root_conversation" ] && [ "$root_conversation" != "$conversation" ]; then
    HOOK_STATUS="subagent" # its prompt is not from the user, and its stop is not the end of the turn
    return 0
  fi
  case "$HOOK_EVENT" in
    PreInvocation)
      # This event runs before each model call. The ID lets remember-detect read each prompt once.
      HOOK_PROMPT=$(jqr '.lastUserInput // empty')
      HOOK_PROMPT_ID="$conversation"
      ;;
    Stop) parse_stop ;;
  esac
  return 0
}

# check_guard_input <tool>: a guard that cannot read the command or the path must block.
check_guard_input() {
  case "$1" in
    "") ;;
    run_command) [ -z "$HOOK_COMMAND" ] || return 0 ;;
    read_file) [ -z "$HOOK_FILE" ] || return 0 ;;
    *) return 0 ;;
  esac
  cannot_run "it cannot read the hook input."
}

# parse_stop: set the stop status and the number of follow-ups so far in this turn.
#   continuationActive false  a new turn: 0
#   continuationActive true   the larger of executionNum and the counter file of protocol.sh
#   no flag (an old version)  executionNum. Without it: the limit, so the hook stays silent.
parse_stop() {
  local n active
  case "$(jqr '.terminationReason // empty')" in
    "" | NO_TOOL_CALL) HOOK_STATUS="completed" ;;
    *) HOOK_STATUS="stopped" ;; # an error, a limit, or a cancel by the user
  esac
  n=$(jqr '.executionNum // empty')
  case "$n" in *[!0-9]*) n="" ;; esac
  active=$(jqr '.continuationActive | booleans')
  if [ "$active" = "false" ]; then
    HOOK_STOP_ACTIVE="false"
  elif [ "$active" = "true" ] && [ "${n:-0}" -lt "$STOP_LIMIT" ]; then
    HOOK_STOP_ACTIVE="true"
  else
    HOOK_LOOP="${n:-$STOP_LIMIT}"
  fi
}

# allow:     "delegating to remaining hooks and normal permission checks". It does not approve.
#            Before version 2.41.1 the app denied the call when the answer had no decision.
# force_ask: "Always prompts you for approval, ignoring cached permissions". The answer "ask" respects
#            "Always Allow", so one click would turn off the question before each push.
agent_decision() { # agent_decision <allow|ask|deny> <user message> <agent message>
  local decision="$1" reason
  case "$1" in
    allow)
      echo '{"decision":"allow"}'
      return 0
      ;;
    ask)
      decision="force_ask"
      reason="$2" # the user reads this one
      ;;
    *) reason=$(join_messages "$2" "$3") ;;
  esac
  jq -cn --arg d "$decision" --arg r "$reason" '{decision: $d, reason: $r}'
}

# agent_fail_closed <message>: print a deny without jq. Exit code 2 does not block on this agent.
agent_fail_closed() {
  local text="${1//[\\\"]/}"
  text="${text//[[:cntrl:]]/ }"
  printf '{"decision":"deny","reason":"%s"}\n' "$text"
}

# PostToolUse cannot add context. It can only replace the tool output, so add the text to the output.
# An output of a failed call stays as it is.
agent_context() {
  if [ "$HOOK_EVENT" = "PostToolUse" ]; then
    printf '%s' "$hook_input" | jq -c --arg t "$1" '
      if (.error // "") != "" then {}
      else {overwriteResult: ([.result // "", $t] | map(select(. != "")) | join("\n\n"))} end'
  else
    jq -cn --arg t "$1" '{injectSteps: [{systemMessage: {systemMessage: $t}}]}'
  fi
}
agent_followup() { jq -cn --arg t "$1" '{decision: "continue", reason: $t}'; }
agent_notice() {
  printf '%s\n' "$1" >&2 # no event has a field for a message to the user only
  agent_none
}
# PreToolUse: see "allow" above. Stop: "decision" is required, and only "continue" has an effect.
agent_none() {
  case "$HOOK_EVENT" in
    PreToolUse | Stop) echo '{"decision":"allow"}' ;;
    *) echo '{}' ;;
  esac
}
agent_prompt_ok() { echo '{}'; }

# agent_usage_filter: count the tokens of a transcript (see usage.sh). The format is not documented.
# Seen: some lines have .input_tokens, .output_tokens, .cache_read_tokens, and .model. There is no
# number for cache write. Only the last line of the file can be cut off.
agent_usage_filter() {
  cat <<'E'
reduce (inputs | select(contains("_tokens\"")) | (fromjson? // null)) as $r ({sum: [0, 0, 0], count: 0, model: "", cut: false, bad: false};
  if .cut then .bad = true
  elif $r == null then .cut = true
  elif ($r | type) == "object" and ($r | has("input_tokens") or has("output_tokens") or has("cache_read_tokens")) then
    [$r["input_tokens", "output_tokens", "cache_read_tokens"] | numbers] as $n
    | if ($n | length) == 3 then
        .sum = ([.sum, $n] | transpose | map(add)) | .count += 1 | .model = ($r.model // .model)
      else .bad = true end
  else . end)
| if .bad or .count == 0 then empty
  else "\(.sum | map(floor | tostring) | join(",")),-\t\(.model)" end
E
}
