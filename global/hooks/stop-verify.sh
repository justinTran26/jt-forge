#!/usr/bin/env bash
# jt-forge stop hook.
# 1. Run ./scripts/verify when the agent finishes. If it fails, send the errors back to the agent.
# 2. If verify passes and work is uncommitted, ask the agent once to commit it on its branch.
#    (Never to push. The guard hook asks before every push.)
# Input  (stdin JSON): {"status": "completed|aborted|error", "loop_count": 0, ...}
# Output (stdout JSON): {"followup_message": "..."}  (empty object = no follow-up)
# Source: https://docs.grok.com/build/agents-window/hooks (stop). The loop limit is set
# per script with "loop_limit" in hooks.json.
# Policy: COMMIT_NUDGE=0 in .cursor/harness.env turns off step 2.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

read_input
status=$(jqr '.status // ""')
loop_count=$(jqr '.loop_count // 0')
[ "$status" = "completed" ] || { echo '{}'; exit 0; }

top=$(project_dir)
git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo '{}'; exit 0; }
cd "$top" || { echo '{}'; exit 0; }
dirty . || { echo '{}'; exit 0; }

if [ -x ./scripts/verify ]; then
  if ! out=$(./scripts/verify 2>&1); then
    tail_out=$(printf '%s\n' "$out" | tail -n 40)
    jq -n --arg m "scripts/verify failed. Fix the errors. Then run it again.
$tail_out" '{followup_message: $m}'
    exit 0
  fi
fi

nudge=$(env_get .cursor/harness.env COMMIT_NUDGE 1)
if [ "$nudge" = "1" ] && [ "$loop_count" = "0" ] && [ -f .cursor/owner.env ] && ! is_protected_branch .; then
  branch=$(current_branch .)
  jq -n --arg b "$branch" '{followup_message: ("Verify passed. You have uncommitted changes on branch " + $b + ". Commit them now as one logical change with a clear message. Do not push. Do not open a pull request.")}'
  exit 0
fi
echo '{}'
