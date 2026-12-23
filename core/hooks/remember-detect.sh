#!/usr/bin/env bash
# jt-forge hook: notice when the user declares a lasting rule in a prompt
# ("from now on ...", "always ...", "never ...", "remember to ...", "stop using ...").
# It never blocks the prompt. When the agent accepts context from this event, the hook asks for the
# remember skill at once. When it does not (Grok Build), the hook saves the sentence locally, and the
# stop hook asks at the end of the turn.
# Events: UserPromptSubmit (Claude Code), PreInvocation (Antigravity), BeforeAgent (Gemini CLI),
#         beforeSubmitPrompt (Grok Build).
# Input:  HOOK_PROMPT.  Output: emit_context, or emit_prompt_ok.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks ,
#         https://antigravity.google/docs/hooks
# A saved sentence stays on this machine (in the git folder, or ~/.harness/state).
# Policy: REMEMBER_DETECT=0 in .harness/harness.env turns it off.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 0

hook_begin side
trap emit_prompt_ok ERR

[ -n "$HOOK_PROMPT" ] || emit_prompt_ok
top=$(project_dir)
[ "$(policy_get "$top" REMEMBER_DETECT 1)" = "1" ] || emit_prompt_ok

# An agent that runs this event before each model call sends one prompt many times. It sets
# HOOK_PROMPT_ID. Read each prompt once. Only a checksum is saved. If it cannot be saved, stay silent.
if [ -n "${HOOK_PROMPT_ID:-}" ]; then
  seen="$(dirname "$(pending_rules_file "$top")")/jt-forge-prompts"
  key=$(printf '%s\n%s' "$HOOK_PROMPT_ID" "$HOOK_PROMPT" | cksum)
  if grep -qxF -- "$key" "$seen" 2>/dev/null; then emit_prompt_ok; fi
  mkdir -p "$(dirname "$seen")" 2>/dev/null || emit_prompt_ok
  printf '%s\n' "$key" 2>/dev/null >>"$seen" || emit_prompt_ok
  cap_lines "$seen" 200
fi

match=$(printf '%s\n' "$HOOK_PROMPT" | rule_sentence) || emit_prompt_ok
[ -n "$match" ] || emit_prompt_ok
match=$(printf '%s' "$match" | cut -c1-300)

if [ "$AGENT_CAN_INJECT_PROMPT" = "1" ]; then
  emit_context "The user stated a lasting rule in this prompt:
$match
Do the request first, and follow the rule. Then record the rule. $(remember_steps)"
fi

f=$(pending_rules_file "$top")
mkdir -p "$(dirname "$f")" 2>/dev/null || emit_prompt_ok
printf '%s\n' "$match" >>"$f" 2>/dev/null || true
emit_prompt_ok
