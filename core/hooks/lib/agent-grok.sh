# shellcheck shell=bash
# shellcheck disable=SC2034 # protocol.sh and the hooks read these variables
# Grok Build: read the hook input and print the hook output. protocol.sh sources this file.
# Input:  .command, .cwd, .file_path, .tool_input, .prompt, .status, .loop_count, .workspace_roots,
#         .conversation_id, .model, .transcript_path.
#         Env: CURSOR_PROJECT_DIR (the workspace root), CURSOR_VERSION.
#         User hooks run with ~/.cursor as the working folder, so the hint comes from these fields.
# Output: permission, additional_context, followup_message, user_message, or continue.
# Source: https://docs.grok.com/build/agents-window/hooks

AGENT_CAN_INJECT_PROMPT=0
AGENT_REPO_WIRING=".cursor/hooks.json"
AGENT_HOME_WIRING=".cursor/hooks.json"

agent_detect() { [ -n "${CURSOR_VERSION:-}${CURSOR_PROJECT_DIR:-}" ]; }
# Grok Build also loads the Claude Code hooks from .claude/settings.json.
agent_runs_foreign_hooks() {
  [ -n "${CURSOR_VERSION:-}${CURSOR_PROJECT_DIR:-}${GROK_HOOK_EVENT:-}${GROK_SESSION_ID:-}" ]
}

# tool_file: print the file path from a preToolUse/postToolUse input for the Write tool.
# The docs show tool_input only for Shell. Other tools use "file_path" (seen in real payloads).
# Also accept "path" and "target_file". tool_input can be an object or a JSON string.
tool_file() {
  # shellcheck disable=SC2016
  jqr '(.tool_input | if type == "string" then (fromjson? // {}) else (. // {}) end) as $t
       | ($t.file_path // $t.path // $t.target_file // empty)'
}

agent_parse() {
  parse_event .hook_event_name .conversation_id .model .transcript_path
  # "?" skips a field that is not an object (tool_input can be a JSON string).
  HOOK_COMMAND=$(jqr '.command // .tool_input.command? // .toolInput.command? // empty')
  HOOK_CWD=$(jqr '.cwd // empty')
  HOOK_FILE=$(jqr '.file_path // empty')
  [ -n "$HOOK_FILE" ] || HOOK_FILE=$(tool_file)
  HOOK_PROMPT=$(jqr '.prompt // empty')
  HOOK_STATUS=$(jqr '.status // empty')
  HOOK_LOOP=$(jqr '.loop_count // 0')
  case "$HOOK_LOOP" in "" | *[!0-9]*) HOOK_LOOP=0 ;; esac
  HOOK_PROJECT_HINT="${CURSOR_PROJECT_DIR:-}"
  [ -n "$HOOK_PROJECT_HINT" ] || HOOK_PROJECT_HINT=$(jqr '.workspace_roots[0] // empty')
  [ -n "$HOOK_PROJECT_HINT" ] || HOOK_PROJECT_HINT="$HOOK_CWD"
}

agent_decision() { # agent_decision <allow|ask|deny> <user message> <agent message>
  if [ "$1" = "allow" ]; then
    echo '{"permission":"allow"}'
    return 0
  fi
  jq -cn --arg p "$1" --arg u "$2" --arg a "$3" \
    '{permission: $p, user_message: $u} + (if $a == "" then {} else {agent_message: $a} end)'
}
agent_context() { jq -cn --arg t "$1" '{additional_context: $t}'; }
agent_followup() { jq -cn --arg t "$1" '{followup_message: $t}'; }
agent_notice() { jq -cn --arg t "$1" '{user_message: $t}'; }
agent_none() { echo '{}'; }
agent_prompt_ok() { echo '{"continue":true}'; }
