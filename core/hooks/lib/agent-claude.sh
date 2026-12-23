# shellcheck shell=bash
# shellcheck disable=SC2034 # protocol.sh and the hooks read these variables
# Claude Code: read the hook input and print the hook output. protocol.sh sources this file.
# Input:  .hook_event_name, .session_id, .transcript_path, .model, .cwd, .tool_input, .prompt,
#         .stop_hook_active. Env: CLAUDE_PROJECT_DIR.
# Output: hookSpecificOutput, or decision "block" for a stop hook. No output means "no opinion".
# Source: https://code.claude.com/docs/en/hooks

AGENT_CAN_INJECT_PROMPT=1
AGENT_REPO_WIRING=".claude/settings.json"
AGENT_HOME_WIRING=".claude/settings.json"

# Other agents also set CLAUDE_PROJECT_DIR as an alias. Their own variables rule them out.
agent_detect() {
  [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -z "${GEMINI_PROJECT_DIR:-}" ] && [ -z "${CURSOR_VERSION:-}" ]
}
agent_runs_foreign_hooks() { return 1; }

agent_parse() {
  parse_event .hook_event_name .session_id .model .transcript_path
  HOOK_COMMAND=$(jqr '.tool_input.command // empty')
  HOOK_CWD=$(jqr '.cwd // empty')
  HOOK_FILE=$(jqr '.tool_input.file_path // .tool_input.notebook_path // empty')
  HOOK_PROMPT=$(jqr '.prompt // empty')
  HOOK_STATUS="completed"
  HOOK_STOP_ACTIVE=$(jqr '.stop_hook_active | if . == null then empty else . end')
  HOOK_PROJECT_HINT="${CLAUDE_PROJECT_DIR:-$HOOK_CWD}"
}

# An allow prints nothing. The answer "allow" would skip the permission prompt of the user, and a
# guard must never approve a command.
agent_decision() { # agent_decision <allow|ask|deny> <user message> <agent message>
  local reason
  case "$1" in
    allow) return 0 ;;
    ask) reason="$2" ;; # the user reads this one
    *) reason=$(join_messages "$2" "$3") ;;
  esac
  jq -cn --arg p "$1" --arg r "$reason" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $p, permissionDecisionReason: $r}}'
}
agent_context() {
  jq -cn --arg e "$HOOK_EVENT" --arg t "$1" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $t}}'
}
agent_followup() { jq -cn --arg t "$1" '{decision: "block", reason: $t}'; }
# Stdout of a PreCompact hook becomes compaction instructions. So a notice goes to stderr.
agent_notice() { printf '%s\n' "$1" >&2; }
agent_none() { :; }
agent_prompt_ok() { :; }

# agent_usage_filter: count the tokens of a transcript (see usage.sh). The format is not documented.
# Seen: lines with .type "assistant", .message.id, .message.model, and .message.usage. One message can
# have several lines with the same id. The last one counts. Only the last line of the file can be cut off.
agent_usage_filter() {
  cat <<'E'
reduce (inputs | select(contains("\"usage\"")) | (fromjson? // null)) as $r ({ids: {}, model: "", cut: false, bad: false};
  if .cut then .bad = true
  elif $r == null then .cut = true
  elif $r.type == "assistant" and ($r.message.usage | type) == "object" then
    [$r.message.usage["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"] | numbers] as $n
    | if ($r.message.id | type) == "string" and ($n | length) == 4 then
        .ids[$r.message.id] = $n
        | if ($r.message.model // "<") | startswith("<") then . else .model = $r.message.model end
      else .bad = true end
  else . end)
| if .bad or (.ids | length) == 0 then empty
  else "\([.ids[]] | transpose | map(add | floor | tostring) | join(","))\t\(.model)" end
E
}
