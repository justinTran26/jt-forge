#!/usr/bin/env bash
# jt-forge stop hook. Runs ./scripts/verify when the agent finishes.
# Input  (stdin JSON): {"status": "completed|aborted|error", "loop_count": 0}
# Output (stdout JSON): {"followup_message": "..."}  (empty object = no follow-up)
# Source: https://docs.grok.com/build/agents-window/hooks (stop). The loop limit is
# set per script with "loop_limit" in hooks.json.
set -u
input=$(cat)
status=$(printf '%s' "$input" | jq -r '.status // ""' 2>/dev/null) || status=""

[ "$status" = "completed" ] || { echo '{}'; exit 0; }
top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo '{}'; exit 0; }
cd "$top" || { echo '{}'; exit 0; }
[ -x ./scripts/verify ] || { echo '{}'; exit 0; }
# Skip when there are no changes.
if git diff --quiet && git diff --cached --quiet && [ -z "$(git ls-files --others --exclude-standard)" ]; then
  echo '{}'
  exit 0
fi

if out=$(./scripts/verify 2>&1); then
  echo '{}'
else
  tail_out=$(printf '%s\n' "$out" | tail -n 40)
  jq -n --arg m "scripts/verify failed. Fix the errors. Then run it again.
$tail_out" '{followup_message: $m}'
fi
