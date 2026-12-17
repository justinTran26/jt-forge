#!/usr/bin/env bash
# jt-forge stop hook.
# 1. Run ./scripts/verify when the agent finishes. If it fails, send the errors back to the agent.
# 2. If verify passes and work is uncommitted, ask the agent once to commit it on its branch.
#    (Never to push. The guard hook asks before every push.)
# Input  (stdin JSON): {"status": "completed|aborted|error", "loop_count": 0, ...}
# Output (stdout JSON): {"followup_message": "..."}  (empty object = no follow-up)
# Source: https://docs.grok.com/build/agents-window/hooks (stop). The loop limit is set
# per script with "loop_limit" in hooks.json.
# 2b. If remember-detect.sh saved a rule the user declared, ask for the remember skill.
# 3. If the hooks caught problems (see log_event in _lib.sh), ask once for rule proposals
#    (the compound skill). Repeats are marked. The agent only proposes. The user approves.
# Policy in .cursor/harness.env: COMMIT_NUDGE=0 turns off step 2. COMPOUND_NUDGE=0 turns off step 3.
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
is_git=0
if git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  is_git=1
fi
cd "$top" 2>/dev/null || { echo '{}'; exit 0; }

if [ "$is_git" -eq 1 ] && dirty . && [ -x ./scripts/verify ]; then
  if ! out=$(./scripts/verify 2>&1); then
    tail_out=$(printf '%s\n' "$out" | tail -n 40)
    jq -n --arg m "scripts/verify failed. Fix the errors. Then run it again.
$tail_out" '{followup_message: $m}'
    exit 0
  fi
fi

if [ "$is_git" -eq 1 ] && dirty .; then
  nudge=$(env_get .cursor/harness.env COMMIT_NUDGE 1)
  if [ "$nudge" = "1" ] && [ "$loop_count" = "0" ] && [ -f .cursor/owner.env ] && ! is_protected_branch .; then
    branch=$(current_branch .)
    jq -n --arg b "$branch" '{followup_message: ("Verify passed. You have uncommitted changes on branch " + $b + ". Commit them now as one logical change with a clear message. Do not push. Do not open a pull request.")}'
    exit 0
  fi
fi

# Remember step: the user declared a lasting rule (saved by remember-detect.sh).
pend=$(pending_rules_file "$top")
if [ -s "$pend" ]; then
  said=$(head -n 3 "$pend")
  rest=$(tail -n +4 "$pend" 2>/dev/null || true)
  if [ -n "$rest" ]; then
    printf '%s\n' "$rest" >"$pend.tmp" && mv "$pend.tmp" "$pend"
  else
    rm -f "$pend"
  fi
  jq -n --arg s "$said" '{followup_message: ("You said a lasting rule:\n" + $s + "\nUse the remember skill. Write it as one rule, pick the scope, research it, and check for conflicts. Show me the PR text before you run propose-rule.sh. Do not edit rule files in place.")}'
  exit 0
fi

# Compound step: if hooks caught problems in this session, ask once for rule proposals.
if [ "$is_git" -eq 1 ]; then
  ev=$(events_file .)
  if [ "$(env_get .cursor/harness.env COMPOUND_NUDGE 1)" = "1" ] && [ -n "$ev" ] && [ -s "$ev" ]; then
    list=$(tail -n 10 "$ev")
    rm -f "$ev"
    jq -n --arg l "$list" '{followup_message: ("The hooks caught these problems in this session:\n" + $l + "\nUse the compound skill. Ratchet: propose a change only for a line marked (repeat), or for a rule that I stated. For a first-time problem, only note it. Show them as a diff. Do not edit any rule, skill, or AGENTS.md file. Wait for the user to approve.")}'
    exit 0
  fi
fi
echo '{}'
