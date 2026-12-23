#!/usr/bin/env bash
# jt-forge stop hook.
# 1. Run ./scripts/verify when the agent finishes. If it fails, send the errors back to the agent.
# 2. If verify passes and work is uncommitted, ask the agent once to commit it on its branch.
#    (Never to push. The guard hook asks before every push.)
# 2b. If remember-detect.sh saved a rule the user declared, ask for the remember skill.
# 3. If the hooks caught problems (see log_event in lib/common.sh), ask once for rule proposals
#    (the compound skill). Repeats are marked. The agent only proposes. The user approves.
# It also writes the usage records of the turn (lib/usage.sh).
# After 3 follow-ups in one turn the hook stays silent, so it cannot loop forever.
# Events: Stop (Claude Code, Antigravity), AfterAgent (Gemini CLI), stop (Grok Build).
# Input:  HOOK_STATUS, HOOK_LOOP.  Output: emit_followup, or emit_none.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks ,
#         https://antigravity.google/docs/hooks
# Policy in .harness/harness.env: COMMIT_NUDGE=0 turns off step 2. COMPOUND_NUDGE=0 turns off step 3.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 0

hook_begin side
[ "$HOOK_STATUS" != "subagent" ] || emit_none # not the end of a turn
usage_record turn "$HOOK_LOOP"
usage_record_tokens
if [ "$HOOK_STATUS" != "completed" ] || [ "$HOOK_LOOP" -ge "$STOP_LIMIT" ]; then
  usage_record verify none
  emit_none
fi

top=$(project_dir)
is_git=0
if git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  is_git=1
fi
cd "$top" 2>/dev/null || emit_none

verify=none
if [ "$is_git" -eq 1 ] && dirty . && [ -x ./scripts/verify ]; then
  verify=pass
  if ! out=$(./scripts/verify 2>&1); then
    tail_out=$(printf '%s\n' "$out" | tail -n 40)
    usage_record verify fail
    usage_record followup verify
    emit_followup "scripts/verify failed. Fix the errors. Then run it again.
$tail_out"
  fi
fi
usage_record verify "$verify"

if [ "$is_git" -eq 1 ] && dirty .; then
  nudge=$(policy_get "$top" COMMIT_NUDGE 1)
  if [ "$nudge" = "1" ] && [ "$HOOK_LOOP" -eq 0 ] && harness_file "$top" owner.env >/dev/null && ! is_protected_branch .; then
    branch=$(current_branch .)
    usage_record followup commit
    emit_followup "Verify passed. You have uncommitted changes on branch $branch. Commit them now as one logical change with a clear message. Do not push. Do not open a pull request."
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
  usage_record followup remember
  emit_followup "The user stated a lasting rule:
$said
$(remember_steps)"
fi

# Compound step: if hooks caught problems in this session, ask once for rule proposals.
if [ "$is_git" -eq 1 ]; then
  ev=$(events_file .)
  if [ "$(policy_get "$top" COMPOUND_NUDGE 1)" = "1" ] && [ -n "$ev" ] && [ -s "$ev" ]; then
    list=$(tail -n 10 "$ev")
    rm -f "$ev"
    usage_record followup compound
    emit_followup "The hooks caught these problems in this session:
$list
Use the compound skill. Ratchet: propose a change only for a line marked (repeat), or for a rule that I stated. For a first-time problem, only note it. Show them as a diff. Do not edit any rule, skill, or AGENTS.md file. Wait for the user to approve."
  fi
fi
emit_none
