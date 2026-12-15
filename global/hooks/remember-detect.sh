#!/usr/bin/env bash
# jt-forge hook for beforeSubmitPrompt: notice when the user declares a lasting rule
# ("from now on ...", "always ...", "never ...", "remember to ...", "stop using ...").
# It never blocks the prompt. beforeSubmitPrompt can only allow or block, and cannot add
# context. So the hook saves the sentence locally, and the stop hook asks the agent to run
# the remember skill at the end of the turn.
# Input  (stdin JSON): {"prompt": "<user prompt text>", "attachments": [...]}
# Output (stdout JSON): {"continue": true}  (always)
# Source: https://docs.grok.com/build/agents-window/hooks (beforeSubmitPrompt, stop)
# The saved sentence stays on this machine (in the git folder, or ~/.cursor/.jt-forge).
# Policy: REMEMBER_DETECT=0 in .cursor/harness.env turns it off.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

done_ok() { echo '{"continue":true}'; exit 0; }
trap done_ok ERR

read_input
prompt=$(jqr '.prompt // ""')
[ -n "$prompt" ] || done_ok
top=$(project_dir)
[ "$(env_get "$top/.cursor/harness.env" REMEMBER_DETECT 1)" = "1" ] || done_ok

match=$(printf '%s\n' "$prompt" | rule_sentence) || done_ok
[ -n "$match" ] || done_ok
f=$(pending_rules_file "$top")
mkdir -p "$(dirname "$f")" 2>/dev/null || done_ok
printf '%s\n' "$(printf '%s' "$match" | cut -c1-300)" >>"$f" 2>/dev/null || true
done_ok
