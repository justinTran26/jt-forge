# shellcheck shell=bash
# shellcheck disable=SC2034 # protocol.sh and the hooks read these variables
# Gemini CLI: read the hook input and print the hook output. protocol.sh sources this file.
# Input:  .hook_event_name, .session_id, .transcript_path, .cwd, .tool_input, .prompt, .stop_hook_active.
#         Env: GEMINI_PROJECT_DIR.
# Output: JSON only. "decision" can be "allow" or "deny". There is no "ask".
# Source: https://geminicli.com/docs/hooks/reference/

AGENT_CAN_INJECT_PROMPT=1
AGENT_REPO_WIRING=".gemini/settings.json"
AGENT_HOME_WIRING=".gemini/settings.json"

agent_detect() { [ -n "${GEMINI_PROJECT_DIR:-}" ]; }
agent_runs_foreign_hooks() { return 1; }

# from_cwd <path>: make a path absolute. The tools accept paths relative to .cwd.
from_cwd() {
  case "$1" in
    "" | /*) printf '%s' "$1" ;;
    *) printf '%s/%s' "$native_cwd" "$1" ;;
  esac
}

agent_parse() {
  native_cwd=$(jqr '.cwd // empty')
  parse_event .hook_event_name .session_id null .transcript_path
  HOOK_COMMAND=$(jqr '.tool_input.command // empty')
  HOOK_CWD=$(from_cwd "$(jqr '.tool_input.dir_path // empty')")
  [ -n "$HOOK_CWD" ] || HOOK_CWD="$native_cwd"
  HOOK_FILE=$(from_cwd "$(jqr '.tool_input.file_path // empty')")
  # read_many_files: "include" is a list of paths and glob patterns, as the agent wrote them.
  HOOK_FILES=$(jqr '.tool_input.include? | if type == "array" then .[] else . end | strings')
  HOOK_PROMPT=$(jqr '.prompt // empty')
  HOOK_STATUS="completed"
  HOOK_STOP_ACTIVE=$(jqr '.stop_hook_active | if . == null then empty else . end')
  HOOK_PROJECT_HINT="${GEMINI_PROJECT_DIR:-$native_cwd}"
}

# An ask follows the policy key ASK_FALLBACK:
#   deny (default)  block, and tell the agent to give the command to the user
#   native          no answer: the confirmation of the CLI and its policy file decide
agent_decision() { # agent_decision <allow|ask|deny> <user message> <agent message>
  local user="$2" reason
  case "$1" in
    allow)
      agent_none
      return 0
      ;;
    ask)
      if [ "$(policy_get "$(project_dir)" ASK_FALLBACK deny)" = "native" ]; then
        agent_none
        return 0
      fi
      reason="$user This needs the approval of the user, and a hook cannot ask here. Do not retry in another form. Give the user the exact command. The user can run it with the ! prefix."
      user="$user To approve, run the command yourself with the ! prefix."
      ;;
    *) reason=$(join_messages "$user" "$3") ;;
  esac
  jq -cn --arg r "$reason" --arg u "$user" '{decision: "deny", reason: $r, systemMessage: $u}'
}
agent_context() {
  jq -cn --arg e "$HOOK_EVENT" --arg t "$1" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $t}}'
}
# AfterAgent: "deny" sends the reason to the agent as a new prompt.
agent_followup() { jq -cn --arg t "$1" '{decision: "deny", reason: $t}'; }
agent_notice() { jq -cn --arg t "$1" '{systemMessage: $t}'; }
agent_none() { echo '{}'; }
agent_prompt_ok() { echo '{}'; }
