#!/usr/bin/env bash
# jt-forge hook for preCompact: save work in progress before the context is compacted.
# preCompact cannot block compaction. It can only run side effects and show a message.
# Input  (stdin JSON): {"trigger": "auto|manual", "context_usage_percent": 85, ...}
# Output (stdout JSON): {"user_message": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (preCompact)
# Idea: https://maxghenis.com/blog/my-claude-code-config/ (auto-commit WIP before compaction)
#
# Safety rules. The hook does nothing unless ALL are true:
#   - the repo has .cursor/owner.env (the repo uses jt-forge)
#   - AUTOCOMMIT_WIP is not 0 in .cursor/harness.env
#   - the branch is not main or master, and HEAD is not detached
#   - the git identity is the repo owner
#   - there are changes
# The commit is local. It runs the normal git hooks (no --no-verify). It never pushes.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

read_input
top=$(project_dir)
none() { echo '{}'; exit 0; }

git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || none
[ -f "$top/.cursor/owner.env" ] || none
[ "$(env_get "$top/.cursor/harness.env" AUTOCOMMIT_WIP 1)" = "1" ] || none
branch=$(current_branch "$top")
case "$branch" in "" | HEAD | main | master) none ;; esac
dirty "$top" || none
owner_email=$(env_get "$top/.cursor/owner.env" OWNER_EMAIL "")
[ -n "$owner_email" ] && [ "$(git -C "$top" config user.email 2>/dev/null || true)" = "$owner_email" ] || none

if git -C "$top" add -A >/dev/null 2>&1 && git -C "$top" commit -q -m "wip: auto-save before context compaction" >/dev/null 2>&1; then
  jq -n --arg b "$branch" '{user_message: ("Saved work in progress as a local commit on " + $b + ". Nothing was pushed.")}'
else
  git -C "$top" reset -q >/dev/null 2>&1 || true
  none
fi
