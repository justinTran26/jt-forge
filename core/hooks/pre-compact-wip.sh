#!/usr/bin/env bash
# jt-forge hook: save work in progress before the context is compacted.
# It never blocks the compaction. It makes a commit and shows a message.
# Events: PreCompact (Claude Code), PreCompress (Gemini CLI), preCompact (Grok Build).
#         Antigravity has no event for this.
# Input:  the project folder.  Output: emit_notice, or emit_none.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks
# Idea: https://maxghenis.com/blog/my-claude-code-config/ (auto-commit WIP before compaction)
#
# Safety rules. The hook does nothing unless ALL are true:
#   - the repo has .harness/owner.env (the repo uses jt-forge)
#   - AUTOCOMMIT_WIP is not 0 in .harness/harness.env
#   - the branch is not main or master, and HEAD is not detached
#   - the git identity is the repo owner
#   - there are changes
# The commit is local. It runs the normal git hooks (no --no-verify). It never pushes.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 0

hook_begin side
top=$(project_dir)

git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || emit_none
harness_file "$top" owner.env >/dev/null || emit_none
[ "$(policy_get "$top" AUTOCOMMIT_WIP 1)" = "1" ] || emit_none
branch=$(current_branch "$top")
case "$branch" in "" | HEAD | main | master) emit_none ;; esac
dirty "$top" || emit_none
owner_email=$(owner_get "$top" OWNER_EMAIL)
[ -n "$owner_email" ] && [ "$(git -C "$top" config user.email 2>/dev/null || true)" = "$owner_email" ] || emit_none

if git -C "$top" add -A >/dev/null 2>&1 && git -C "$top" commit -q -m "wip: auto-save before context compaction" >/dev/null 2>&1; then
  usage_record wip commit
  emit_notice "Saved work in progress as a local commit on $branch. Nothing was pushed."
fi
git -C "$top" reset -q >/dev/null 2>&1 || true
emit_none
